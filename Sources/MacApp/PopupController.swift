import AppKit
import ClipCore
import SwiftUI

/// A panel that takes the keyboard without making our app active, so the app the user was in stays in front
/// and receives the paste.
final class PopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Opens, places and closes the popup, and turns keys into actions.
final class PopupController: NSObject, NSWindowDelegate {
    let model: AppModel
    let state: PopupState
    let panel: PopupPanel
    private(set) var preview: PreviewController!
    private var keyMonitor: Any?
    /// Opened by the global shortcut with its modifiers still held: pressing the key again moves down
    /// (hold-and-cycle) and releasing the modifiers picks.
    private var openedByShortcut = false
    private var cycling = false
    private var previewTimer: Timer?
    /// Where the status item is, for "Under the menu bar icon".
    var statusItemFrame: () -> NSRect? = { nil }
    var openSettings: () -> Void = {}
    var openAbout: () -> Void = {}
    var openEditor: (ClipItem) -> Void = { _ in }
    /// Pastes (or copies) a snippet picked from the Snippets tab; set by the controller (M9).
    var useSnippet: (_ snippet: Snippet, _ paste: Bool, _ pressPaste: @escaping () -> Void) -> Void = { _, _, _ in }
    /// Opens the Snippets window on a snippet; set by the controller.
    var openSnippets: (UUID?) -> Void = { _ in }
    var openCheatSheet: () -> Void = {}
    var openHistory: () -> Void = {}
    var tryIt: () -> Void = {}
    /// Sends ⌘V (replaced by a recorder in the self-test).
    var paste: () -> Void = { System.pressPaste() } { didSet { multi.paste = paste } }
    /// Paste All and Paste One by One.
    let multi: MultiPaste

    init(model: AppModel) {
        self.model = model
        state = PopupState(model: model)
        multi = MultiPaste(model: model)
        panel = PopupPanel(contentRect: NSRect(x: 0, y: 0, width: model.settings.popupWidth, height: model.settings.popupHeight),
                           styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
                           backing: .buffered, defer: true)
        super.init()
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isMovableByWindowBackground = true
        panel.level = .popUpMenu
        // Shows over full-screen apps and on every Space, without switching Space.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.minSize = NSSize(width: 300, height: 220)
        panel.delegate = self
        panel.setAccessibilityLabel(L("Clipboard history"))
        panel.contentView = NSHostingView(rootView: PopupView(state: state, controller: self))
        preview = PreviewController(popup: self)
        model.listeners.append { [weak self] in
            guard let self, self.isOpen else { return }
            self.state.refreshResults()
        }
    }

    /// Open or not (tracked here, since the self-test opens it without putting it on screen).
    private(set) var isOpen = false

    // MARK: Opening and closing

    /// Row 15.18: the pause before ⌘V, from Settings › Advanced.
    var pasteDelay: TimeInterval { Double(PasteTiming.clamp(model.settings.pasteDelayMs, to: PasteTiming.pasteDelayChoices)) / 1000 }

    /// When the popup was last opened by the shortcut (row 15.22).
    private var openedAt: Date?
    /// Runs a double press's choice (set by the app controller).
    var onDoublePress: (DoublePress) -> Void = { _ in }

    /// The global shortcut: opens; when already open, moves down (modifiers still held) or closes. Pressed again
    /// quickly after letting go, it does the double-press choice (row 15.22).
    func shortcutPressed() {
        if isOpen {
            if openedByShortcut, let s = model.settings.openShortcut, Self.held(s.modifiers) {
                cycling = true
                state.cycle()
            } else if openedByShortcut, model.settings.doublePress != .close, let t = openedAt,
                      model.clock().timeIntervalSince(t) <= DoublePress.window {
                let choice = model.settings.doublePress
                if choice == .snippets, state.tabs.contains(.snippets) {
                    state.tab = .snippets
                } else {
                    close()
                    onDoublePress(choice)
                }
            } else {
                close()
            }
            return
        }
        open(byShortcut: true)
        openedAt = model.clock()
    }

    func toggle() { isOpen ? close() : open(byShortcut: false) }

    func open(byShortcut: Bool) {
        // Row 15.34: suggestions are worked out again for the app in front each time.
        let front = AppModel.frontmostBundleID()
        state.model.refreshSuggestions(for: front)
        openedByShortcut = byShortcut
        cycling = false
        state.query = ""
        state.tab = .all
        // Row 6.22: an app named by a collection opens the popup on that collection.
        if let c = state.model.collection(forApp: front) { state.tab = .collection(c.id) }
        state.flashing = nil
        state.marked = []
        state.keptOpen = false
        state.showPreview = false
        state.heldModifiers = UInt(NSEvent.modifierFlags.rawValue) & Shortcut.mask
        state.target = System.frontAppName()
        state.refreshResults(keepSelection: false)
        state.applyOpenSelection()
        state.focusRequest += 1
        panel.setFrame(frameForOpening(), display: false)
        model.updateSharing()
        isOpen = true
        model.noteUsed(inUse: true)
        if System.selfTest { return }
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: L("Clipboard history"), .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func close() {
        guard isOpen else { return }
        if model.settings.openSelection == .lastHighlighted, state.query.isEmpty, state.tab == .all, let id = state.selectedItem?.id {
            state.rememberedRow = id
        }
        previewTimer?.invalidate()
        preview.hide()
        removeKeyMonitor()
        if model.settings.popupPosition == .lastPosition, model.settings.popupLayout == .list {
            model.settings.lastPopupOrigin = [panel.frame.origin.x, panel.frame.origin.y]
        }
        panel.orderOut(nil)
        isOpen = false
        cycling = false
        if !NSApp.isActive { model.noteUsed(inUse: false) }
        openedByShortcut = false
    }

    func windowDidResignKey(_ notification: Notification) {
        // Clicking anywhere else closes the popup (but not while a dialog of ours is in front of it).
        if NSApp.modalWindow == nil, !System.selfTest, !state.keptOpen { close() }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard model.settings.popupLayout == .list else { return }
        model.settings.popupWidth = panel.frame.width
        model.settings.popupHeight = panel.frame.height
    }

    /// The list at its saved size and place; the cards as a strip along the bottom of the screen in use.
    func frameForOpening() -> NSRect {
        if model.settings.popupLayout == .cards {
            let m = NSEvent.mouseLocation
            let v = (NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) } ?? NSScreen.main)?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            return NSRect(x: v.minX + 20, y: v.minY + 12, width: v.width - 40, height: 300)
        }
        let size = NSSize(width: model.settings.popupWidth, height: model.settings.popupHeight)
        return NSRect(origin: origin(for: size), size: size)
    }

    /// Where the popup goes, kept fully on a screen.
    func origin(for size: NSSize) -> NSPoint {
        let s = model.settings
        let screens = NSScreen.screens
        let chosen = s.popupScreen > 0 && s.popupScreen <= screens.count ? screens[s.popupScreen - 1] : (NSScreen.main ?? screens.first)
        var point: NSPoint
        var screen = chosen
        switch s.popupPosition {
        case .cursor:
            let m = NSEvent.mouseLocation
            screen = screens.first { NSMouseInRect(m, $0.frame, false) } ?? chosen
            point = NSPoint(x: m.x, y: m.y - size.height)
        case .menuIcon:
            if let f = statusItemFrame() {
                screen = screens.first { NSMouseInRect(NSPoint(x: f.midX, y: f.midY), $0.frame, false) } ?? chosen
                point = NSPoint(x: f.minX, y: f.minY - size.height - 4)
            } else {
                let v = (chosen ?? screens[0]).visibleFrame
                point = NSPoint(x: v.maxX - size.width - 8, y: v.maxY - size.height)
            }
        case .windowCenter:
            if let f = Self.frontWindowFrame() {
                point = NSPoint(x: f.midX - size.width / 2, y: f.midY - size.height / 2)
                screen = screens.first { NSMouseInRect(NSPoint(x: f.midX, y: f.midY), $0.frame, false) } ?? chosen
            } else {
                let v = (chosen ?? screens[0]).visibleFrame
                point = NSPoint(x: v.midX - size.width / 2, y: v.midY - size.height / 2)
            }
        case .screenCenter:
            let v = (chosen ?? screens[0]).visibleFrame
            point = NSPoint(x: v.midX - size.width / 2, y: v.midY - size.height / 2)
        case .lastPosition:
            if let o = s.lastPopupOrigin, o.count == 2 { point = NSPoint(x: o[0], y: o[1]) } else {
                let v = (chosen ?? screens[0]).visibleFrame
                point = NSPoint(x: v.midX - size.width / 2, y: v.midY - size.height / 2)
            }
            screen = screens.first { $0.frame.intersects(NSRect(origin: point, size: size)) } ?? chosen
        }
        let v = (screen ?? screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        point.x = min(max(point.x, v.minX), v.maxX - size.width)
        point.y = min(max(point.y, v.minY), v.maxY - size.height)
        return point
    }

    /// The front window of the app in front, from the window list (needs no permission for bounds).
    static func frontWindowFrame() -> NSRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let info = list.first(where: { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }),
              let b = info[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSRect(x: b["X"] ?? 0, y: top - (b["Y"] ?? 0) - (b["Height"] ?? 0), width: b["Width"] ?? 0, height: b["Height"] ?? 0)
    }

    static func held(_ modifiers: UInt) -> Bool {
        let now = UInt(NSEvent.modifierFlags.rawValue) & Shortcut.mask
        return modifiers != 0 && now & modifiers == modifiers
    }

    // MARK: Keys

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, event.window === self.panel || event.window === self.preview.panel else { return event }
            if event.type == .flagsChanged { self.flagsChanged(UInt(event.modifierFlags.rawValue)); return event }
            return self.handleKey(keyCode: event.keyCode, modifiers: UInt(event.modifierFlags.rawValue),
                                  characters: event.charactersIgnoringModifiers ?? "") ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    func flagsChanged(_ raw: UInt) {
        state.heldModifiers = raw & Shortcut.mask
        if cycling, let s = model.settings.openShortcut, raw & s.modifiers == 0 {
            // Released: pick the highlighted row the usual way.
            cycling = false
            if let item = state.selectedItem, let action = PickAction.forModifiers(0, settings: model.settings) { pick(item, action) }
        }
    }

    static func matches(_ s: Shortcut?, _ keyCode: UInt16, _ m: UInt) -> Bool {
        guard let s else { return false }
        return s.keyCode == keyCode && s.modifiers == m
    }

    /// One key press in the popup. Returns true when the key was used (otherwise it goes to the search field).
    @discardableResult
    func handleKey(keyCode: UInt16, modifiers raw: UInt, characters: String) -> Bool {
        let m = raw & Shortcut.mask
        let s = model.settings
        let ctrl = Shortcut.control, opt = Shortcut.option, cmd = Shortcut.command, shift = Shortcut.shift
        let lower = characters.lowercased()

        // The user's own shortcuts first.
        if Self.matches(s.pinShortcut, keyCode, m) { togglePinSelected(); return true }
        if Self.matches(s.deleteShortcut, keyCode, m) { deleteSelected(); return true }
        if Self.matches(s.previewShortcut, keyCode, m) { togglePreview(); return true }

        let cards = s.popupLayout == .cards
        switch (keyCode, m) {
        case (49, ctrl | cmd):                                                     // ⌃⌘Space: Emoji & Symbols
            runFooter(.emoji)
            return true
        case (53, 0):                                                              // Esc: drop the marks first
            if !state.marked.isEmpty { state.marked = [] } else { close() }
            return true
        case (126, shift), (125, shift):                                           // ⇧↑ ⇧↓ mark rows
            if let it = state.selectedItem { state.mark(it.id) }
            state.move(by: keyCode == 126 ? -1 : 1)
            if let it = state.selectedItem { state.mark(it.id) }
            return true
        case (123, 0) where cards: state.move(by: -1); return true                // ← → in the card strip
        case (124, 0) where cards: state.move(by: 1); return true
        case (35, cmd | opt): state.keptOpen.toggle(); return true                // ⌥⌘P keep open
        case (126, 0): state.move(by: -1); schedulePreview(); return true                // ↑
        case (125, 0): state.move(by: 1); schedulePreview(); return true                 // ↓
        case (126, cmd), (126, opt), (115, _): state.moveToStart(); schedulePreview(); return true   // ⌘↑ ⌥↑ Home
        case (125, cmd), (125, opt), (119, _): state.moveToEnd(); schedulePreview(); return true     // ⌘↓ ⌥↓ End
        case (116, _): state.move(by: -10); schedulePreview(); return true          // Page Up
        case (121, _): state.move(by: 10); schedulePreview(); return true           // Page Down
        case (51, cmd | opt): model.clear(includingPinned: false); close(); return true          // ⌥⌘⌫
        case (51, cmd | opt | shift): model.clear(includingPinned: true); close(); return true   // ⇧⌥⌘⌫
        default: break
        }
        if m == ctrl {
            switch lower {
            case "p", "k": state.move(by: -1); schedulePreview(); return true
            case "n", "j": state.move(by: 1); schedulePreview(); return true
            case "u": state.query = ""; return true
            case "h": if !state.query.isEmpty { state.query.removeLast() }; return true
            case "w": state.query = Self.deletingLastWord(state.query); return true
            default: break
            }
        }
        // Tabs: Tab / ⇧Tab and ⌘] / ⌘[.
        if keyCode == 48 && (m == 0 || m == shift) { state.switchTab(by: m == shift ? -1 : 1); return true }
        if m == cmd && (characters == "]" || characters == "[") { state.switchTab(by: characters == "]" ? 1 : -1); return true }
        if m == cmd {
            switch lower {
            case ",": close(); openSettings(); return true
            case "/": close(); openCheatSheet(); return true
            case "z": if !model.undo() { System.beep() }; return true                         // ⌘Z undo a delete or edit
            case "l": if let last = model.settings.recentSearches.first { state.query = last }; return true   // ⌘L last search
            case "o": close(); openHistory(); return true
            case "q": NSApp.terminate(nil); return true
            default: break
            }
        }
        // Return / Enter, with the pick modifiers.
        if keyCode == 36 || keyCode == 76, !state.marked.isEmpty {
            // With marked items: Return pastes them all (⌥ as plain text, ⇧ then removes them); ⌘Return pastes
            // them one by one.
            switch m {
            case 0: pasteAll(plain: s.pasteWithoutFormatting, remove: false)
            case opt: pasteAll(plain: true, remove: false)
            case shift: pasteAll(plain: s.pasteWithoutFormatting, remove: true)
            case cmd: pasteOneByOne()
            default: break
            }
            return true
        }
        if keyCode == 36 || keyCode == 76 {
            // ⇧Return pastes and then removes the item; ⌃Return removes it without pasting.
            if m == shift, let item = state.selectedItem {
                pick(item, PickAction.forModifiers(0, settings: s).map { $0.plain ? .pastePlain : .paste } ?? .paste, removeAfter: true)
                return true
            }
            if m == ctrl { deleteSelected(); return true }
            guard let action = PickAction.forModifiers(m, settings: s) else { return true }
            if let item = state.selectedItem { pick(item, action) }
            else if let f = state.selectedFooter { runFooter(f) }
            else if state.results.isEmpty, !state.query.isEmpty {
                _ = model.saveSearchText(state.query)
                close()
                if action.pastes, System.accessibilityGranted { paste() }
            }
            return true
        }
        // ⌘1–⌘9 and pin letters, with the pick modifiers (plain letters and digits go to the search).
        if m != 0, let action = PickAction.forModifiers(m, settings: s) {
            if let n = Int(lower), (1...9).contains(n) {
                if let item = state.numbered(n) { pick(item, action) }
                return true
            }
            if lower.count == 1, let item = state.pinned(letter: lower) { pick(item, action); return true }
        }
        return false
    }

    static func deletingLastWord(_ s: String) -> String {
        var t = s
        while let c = t.last, c == " " { t.removeLast() }
        while let c = t.last, c != " " { t.removeLast() }
        return t
    }

    // MARK: Actions

    func pick(_ item: ClipItem, _ action: PickAction, removeAfter: Bool = false) {
        // The picked row flashes briefly before the popup closes.
        if !System.selfTest, isOpen, state.flashing == nil {
            state.flashing = item.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.state.flashing = nil
                self?.finishPick(item, action, removeAfter: removeAfter)
            }
            return
        }
        finishPick(item, action, removeAfter: removeAfter)
    }

    private func finishPick(_ item: ClipItem, _ action: PickAction, removeAfter: Bool) {
        if !state.query.isEmpty { model.rememberSearch(state.query) }
        // Row 2.24: next time, the row that was under this one is highlighted, so Return pastes a list in order.
        if model.settings.openSelection == .afterLastPasted, state.query.isEmpty, state.tab == .all,
           let i = state.results.firstIndex(where: { $0.item.id == item.id }) {
            state.rememberedRow = i + 1 < state.results.count ? state.results[i + 1].item.id : nil
        }
        stepAside()
        if item.id < 0 {
            // A snippet row: its placeholders are filled in, then it's pasted like an item.
            if let s = model.snippetStore?.snippet(forItem: item.id) {
                useSnippet(s, action.pastes) { [paste] in
                    if System.selfTest { paste() } else { DispatchQueue.main.asyncAfter(deadline: .now() + self.pasteDelay) { paste() } }
                }
            }
            return
        }
        // A short wait lets the app in front take the keyboard back before ⌘V arrives.
        let ok = model.pick(item, action: action) { [paste] in
            if System.selfTest { paste() } else { DispatchQueue.main.asyncAfter(deadline: .now() + self.pasteDelay) { paste() } }
        }
        // ⇧Return: the item leaves the history once it is on the clipboard (the paste still has it).
        if ok, removeAfter { model.delete(item) }
        if ok {
            let what = action.pastes ? L("Pasted") : L("Copied")
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: what, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        } else if let n = model.notice {
            System.tell(n)
            model.notice = nil
        }
    }

    /// Closes the popup, or, when it is kept open, steps out of the keyboard's way so the paste reaches the
    /// app in front, then comes back.
    func stepAside() {
        guard state.keptOpen, !System.selfTest else { close(); return }
        panel.orderOut(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.isOpen else { return }
            self.panel.orderFront(nil)
        }
    }

    func pasteAll(plain: Bool, remove: Bool) {
        let items = state.markedItems
        state.marked = []
        stepAside()
        if System.selfTest { multi.pasteAll(items, plain: plain, remove: remove); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [multi] in multi.pasteAll(items, plain: plain, remove: remove) }
    }

    func pasteOneByOne() {
        let items = state.markedItems
        state.marked = []
        close()
        multi.start(items)
    }

    /// Copy as one: the marked texts joined, one per line, as a new item on the clipboard.
    func copyAsOne() {
        guard let text = Joining.joined(state.markedItems) else { return }
        state.marked = []
        _ = model.saveSearchText(text)
        close()
    }

    func runFooter(_ f: FooterRow) {
        switch f {
        case .clear:
            close()
            model.clear(includingPinned: state.heldModifiers & Shortcut.shift != 0)
        case .window: close(); openHistory()
        case .emoji: close(); model.showEmojiPalette()
        case .settings: close(); openSettings()
        case .about: close(); openAbout()
        case .quit: NSApp.terminate(nil)
        }
    }

    func togglePinSelected() {
        guard let item = state.selectedItem, item.id >= 0 else { return }
        model.togglePin(item)
        if let n = model.notice { model.notice = nil; System.tell(n) }
    }

    func deleteSelected() {
        guard let item = state.selectedItem, item.id >= 0 else { return }
        model.delete(item)
        if state.results.isEmpty { preview.hide() }
    }

    func edit(_ item: ClipItem) {
        close()
        if item.id < 0 { openSnippets(model.snippetStore?.snippet(forItem: item.id)?.id) } else { openEditor(item) }
    }

    /// Row 5.15: leaves the search but keeps the item selected, among what was copied around it.
    func showInContext(_ item: ClipItem) {
        state.tab = .all
        state.query = ""
        if let i = state.results.firstIndex(where: { $0.item.id == item.id }) { state.selected = i; state.scrollRequest += 1 }
    }

    /// Opens the popup on one tab (Saved, a collection …), or closes it when that tab is already showing.
    func openTab(_ place: Place) {
        if isOpen, state.tab == place { close(); return }
        if !isOpen { open(byShortcut: false) }
        state.tab = place
    }

    /// The snippets shortcut: opens the popup on its Snippets tab (or closes it when that tab is already open).
    func openSnippetsTab() {
        if isOpen, state.tab == .snippets { close(); return }
        if !isOpen { open(byShortcut: false) }
        if state.tabs.contains(.snippets) { state.tab = .snippets } else { state.tab = .all }
    }

    // MARK: Preview

    func togglePreview() {
        state.showPreview.toggle()
        state.showPreview ? showPreviewNow() : preview.hide()
    }

    /// After the highlight settles, the preview opens by itself (when that setting is on).
    func schedulePreview() {
        previewTimer?.invalidate()
        if state.showPreview { showPreviewNow(); return }
        guard model.settings.previewAutomatically, !System.selfTest else { return }
        previewTimer = Timer.scheduledTimer(withTimeInterval: Double(model.settings.previewDelayMs) / 1000, repeats: false) { [weak self] _ in
            guard let self, self.isOpen else { return }
            self.state.showPreview = true
            self.showPreviewNow()
        }
    }

    func showPreviewNow() {
        guard let item = state.selectedItem else { preview.hide(); return }
        preview.show(model.history.complete(item), beside: panel.frame)
    }

    func hoverChanged() { schedulePreview() }
}
