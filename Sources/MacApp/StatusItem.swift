import AppKit
import ClipCore

/// The menu bar icon: what a click, ⌥-click and right-click do is chosen in Settings › Shortcuts (by default:
/// popup, pause or resume, menu); ⌥⇧-click ignores the next copy; ⌃-click always shows the menu. The icon dims while nothing is being recorded.
final class StatusItemController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private var item: NSStatusItem?
    var onOpen: () -> Void = {}
    var openSettings: () -> Void = {}
    var openAbout: () -> Void = {}
    var openHistory: () -> Void = {}
    var openHelp: () -> Void = {}
    var openGuide: () -> Void = {}
    var openAsk: () -> Void = {}
    var openLog: () -> Void = {}
    var openSnippets: () -> Void = {}
    var openCheatSheet: () -> Void = {}
    /// M21: Statistics and What's New.
    var openStats: () -> Void = {}
    var openWhatsNew: () -> Void = {}
    /// Takes a screenshot to the clipboard after `delay` seconds (0: choose an area or window) (row 15.35).
    var takeScreenshot: (Int) -> Void = { _ in }
    /// Runs a click's chosen action (row 2.26).
    var perform: (IconAction) -> Void = { _ in }
    /// Runs a global command from the menu (M12: queue items).
    var command: (GlobalCommand) -> Void = { _ in }
    /// Whether the paste queue is running (the menu then offers to show it).
    var popupQueueOpen: () -> Bool = { false }

    init(model: AppModel) {
        self.model = model
        super.init()
        model.listeners.append { [weak self] in self?.update() }
        update()
    }

    /// Row 12.14: a short blink of the icon when a copy is kept (Settings › Appearance › Menu bar).
    func blink() {
        guard model.settings.animateMenuIcon, model.settings.showMenuIcon else { return }
        if System.selfTest { return System.record("menu icon blink") }
        guard let button = item?.button else { return }
        let done = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: L("Copied"))
        done?.isTemplate = true
        button.image = done
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.update() }
    }

    var buttonFrame: NSRect? {
        guard let b = item?.button, let w = b.window else { return nil }
        return w.convertToScreen(b.convert(b.bounds, to: nil))
    }

    static func symbol(_ icon: MenuIcon) -> String {
        switch icon {
        case .clipboard: return "list.clipboard"
        case .scissors: return "scissors"
        case .paperclip: return "paperclip"
        case .stack: return "square.stack"
        }
    }

    func update() {
        let s = model.settings
        guard s.showMenuIcon, !System.selfTest else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        if item == nil {
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            // ⌘-dragging the icon off the menu bar turns the icon off (Settings › Appearance turns it back on).
            it.behavior = .removalAllowed
            it.autosaveName = "GrabwellClipboardStatusItem"
            it.button?.target = self
            it.button?.action = #selector(clicked)
            it.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            item = it
            visibilityObservation = it.observe(\.isVisible, options: [.new]) { [weak self] it, _ in
                guard let self, !it.isVisible, self.model.settings.showMenuIcon else { return }
                DispatchQueue.main.async { self.model.settings.showMenuIcon = false }
            }
        }
        guard let button = item?.button else { return }
        let image = NSImage(systemSymbolName: Self.symbol(s.menuIcon), accessibilityDescription: L("Grabwell Clipboard"))
        image?.isTemplate = true
        button.image = image
        button.appearsDisabled = !model.isRecording
        if s.showRecentCopyInMenuBar, let recent = model.history.unpinned.first {
            let text = RowText.make(recent.displayTitle, specialSymbols: false, limit: max(1, s.recentCopyLength))
            button.title = " " + (recent.kind == .image ? L("Image") : text)
            button.imagePosition = .imageLeading
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
        }
        button.toolTip = model.isRecording ? L("Grabwell Clipboard") : L("Grabwell Clipboard (paused)")
        button.setAccessibilityLabel(model.isRecording ? L("Grabwell Clipboard") : L("Grabwell Clipboard, recording paused"))
    }

    private var visibilityObservation: NSKeyValueObservation?

    @objc private func clicked() {
        guard let event = NSApp.currentEvent else { onOpen(); return }
        let m = UInt(event.modifierFlags.rawValue) & Shortcut.mask
        let s = model.settings
        if m == Shortcut.control { showMenu(); return }   // always reachable, whatever the clicks are set to
        if event.type == .rightMouseUp { perform(s.iconRightClick); return }
        if m == Shortcut.option | Shortcut.shift { model.ignoreNextCopy(); return }
        if m == Shortcut.option { perform(s.iconOptionClick); return }
        perform(s.iconClick)
    }

    func showMenu() {
        guard let item else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: L("Open Clipboard History"), action: #selector(openPopup), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Open History Window"), action: #selector(history), keyEquivalent: "o").target = self
        menu.addItem(withTitle: L("Ask Your Clips…"), action: #selector(ask), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Snippets…"), action: #selector(snippets), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Clipboard Log…"), action: #selector(log), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Keyboard Shortcuts…"), action: #selector(cheatSheet), keyEquivalent: "").target = self
        // Row 10.13 and 10.15: take back the last delete; delete what was just copied.
        if model.canUndo { menu.addItem(withTitle: L("Undo"), action: #selector(undo), keyEquivalent: "").target = self }
        let recent = NSMenu()
        for m in AppModel.recentChoices {
            let mi = NSMenuItem(title: AppModel.recentTitle(m), action: #selector(deleteRecent(_:)), keyEquivalent: "")
            mi.target = self; mi.tag = m
            recent.addItem(mi)
        }
        let recentItem = NSMenuItem(title: L("Delete Recent"), action: nil, keyEquivalent: "")
        recentItem.submenu = recent
        menu.addItem(recentItem)
        menu.addItem(.separator())
        // M12: the paste queue and the extra clipboards.
        if popupQueueOpen() {
            menu.addItem(withTitle: L("Show Paste Queue"), action: #selector(showQueue), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: L("Collect into Queue"), action: #selector(collect), keyEquivalent: "").target = self
        }
        let slots = NSMenu()
        for n in 1...ExtraClipboards.count {
            let it = model.extraClipboard(n)
            let title = String(format: L("%d: %@"), n, it.map { $0.isSecret ? L("Secret") : RowText.make($0.displayTitle, specialSymbols: false, limit: 40) } ?? L("Empty"))
            let mi = NSMenuItem(title: title, action: it == nil ? nil : #selector(copySlot(_:)), keyEquivalent: "")
            mi.target = self; mi.tag = n
            slots.addItem(mi)
        }
        // M13: rules.
        let rules = NSMenu()
        let on = NSMenuItem(title: L("Rules On"), action: #selector(toggleRules), keyEquivalent: "")
        on.target = self; on.state = model.settings.rulesOn ? .on : .off
        rules.addItem(on)
        let run = NSMenuItem(title: L("Run Rules on the Clipboard"), action: model.settings.copyRules.isEmpty ? nil : #selector(runRules), keyEquivalent: "")
        run.target = self
        rules.addItem(run)
        rules.addItem(withTitle: L("Rules and Actions…"), action: #selector(editRules), keyEquivalent: "").target = self
        let rulesItem = NSMenuItem(title: L("Rules"), action: nil, keyEquivalent: "")
        rulesItem.submenu = rules
        menu.addItem(rulesItem)
        let slotsItem = NSMenuItem(title: L("Extra Clipboards"), action: nil, keyEquivalent: "")
        slotsItem.submenu = slots
        menu.addItem(slotsItem)
        // Row 10.20: profiles, once there is more than one.
        if !model.settings.profiles.isEmpty {
            let profiles = NSMenu()
            for p in [""] + model.settings.profiles {
                let mi = ClosureMenuItem(title: p.isEmpty ? L("Default") : p) { [weak self] in self?.model.switchProfile(to: p) }
                mi.state = p == model.settings.activeProfile ? .on : .off
                profiles.addItem(mi)
            }
            let pi = NSMenuItem(title: String(format: L("Profile: %@"), model.profileName), action: nil, keyEquivalent: "")
            pi.submenu = profiles
            menu.addItem(pi)
        }
        // M18: Lock Now, or Unlock while locked (rows 9.21, 6.15).
        if model.usesLocks {
            if model.historyLocked || (model.hasLockedCollections && !model.collectionsUnlocked) {
                menu.addItem(ClosureMenuItem(title: L("Unlock…")) { [weak self] in self?.model.unlock() })
            }
            if !model.historyLocked || model.collectionsUnlocked {
                menu.addItem(ClosureMenuItem(title: L("Lock Now")) { [weak self] in self?.model.lockNow() })
            }
        }
        menu.addItem(.separator())
        let hidden = model.hiddenIDs
        let recents = model.historyLocked ? [] : model.history.unpinned.filter { !hidden.contains($0.id) }
        for recent in recents.prefix(max(0, model.settings.menuRecentCount)) {
            let length = model.settings.rowTitleLength > 0 ? min(50, model.settings.rowTitleLength) : 50
            let title = recent.kind == .image ? L("Image") : RowText.make(RowTitle.limit(recent.displayTitle, to: length), specialSymbols: false, limit: 52)
            let mi = NSMenuItem(title: title, action: #selector(copyRecent(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = recent.id
            menu.addItem(mi)
        }
        if !recents.isEmpty, model.settings.menuRecentCount > 0 { menu.addItem(.separator()) }
        if model.settings.paused {
            menu.addItem(withTitle: L("Resume Recording"), action: #selector(resume), keyEquivalent: "").target = self
        } else {
            let pause = NSMenuItem(title: L("Pause Recording"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (title, seconds) in [(L("Until I Resume"), 0), (L("For 15 Minutes"), 900), (L("For 1 Hour"), 3600)] {
                let mi = NSMenuItem(title: title, action: #selector(pauseFor(_:)), keyEquivalent: "")
                mi.target = self; mi.tag = seconds
                sub.addItem(mi)
            }
            pause.submenu = sub
            menu.addItem(pause)
            menu.addItem(withTitle: L("Ignore Next Copy"), action: #selector(ignoreNext), keyEquivalent: "").target = self
            menu.addItem(withTitle: L("Conceal Clipboard Now"), action: #selector(concealNow), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        // M19: screenshots to the clipboard (row 15.35) and the Character Viewer (row 2.27).
        let shot = NSMenuItem(title: L("Take Screenshot"), action: nil, keyEquivalent: "")
        let shots = NSMenu()
        for (title, delay) in [(L("Area or Window…"), 0), (L("Whole Screen in 5 Seconds"), 5), (L("Whole Screen in 10 Seconds"), 10)] {
            shots.addItem(ClosureMenuItem(title: title) { [weak self] in self?.takeScreenshot(delay) })
        }
        shot.submenu = shots
        menu.addItem(shot)
        menu.addItem(ClosureMenuItem(title: L("Emoji & Symbols…")) { [weak self] in self?.model.showEmojiPalette() })
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Settings…"), action: #selector(settings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: L("Grabwell Clipboard Help"), action: #selector(help), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Welcome Guide…"), action: #selector(guide), keyEquivalent: "").target = self
        menu.addItem(ClosureMenuItem(title: L("What's New…")) { [weak self] in self?.openWhatsNew() })
        menu.addItem(ClosureMenuItem(title: L("Statistics…")) { [weak self] in self?.openStats() })
        menu.addItem(withTitle: L("About Grabwell Clipboard"), action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Quit Grabwell Clipboard"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func openPopup() { onOpen() }
    @objc private func resume() { model.resume(); model.brief(L("Recording resumed")) }
    @objc private func pauseFor(_ sender: NSMenuItem) {
        model.pause(for: sender.tag == 0 ? nil : TimeInterval(sender.tag))
        model.brief(L("Recording paused"))
    }
    @objc private func ignoreNext() { model.ignoreNextCopy(); model.brief(L("The next copy won't be kept")) }
    @objc private func concealNow() { model.concealClipboardNow(); model.brief(L("Clipboard concealed")) }
    @objc private func settings() { openSettings() }
    @objc private func about() { openAbout() }
    @objc private func history() { openHistory() }
    @objc private func ask() { openAsk() }
    @objc private func log() { openLog() }
    @objc private func snippets() { openSnippets() }
    @objc private func cheatSheet() { openCheatSheet() }
    @objc private func undo() { model.undo() }
    @objc private func deleteRecent(_ sender: NSMenuItem) { model.deleteRecent(minutes: sender.tag) }
    @objc private func help() { openHelp() }
    @objc private func guide() { openGuide() }
    @objc private func showQueue() { command(.showQueue) }
    @objc private func toggleRules() { model.settings.rulesOn.toggle() }
    @objc private func runRules() { command(.runRules) }
    @objc private func editRules() { model.openRules() }
    @objc private func collect() { command(.collect) }
    @objc private func copySlot(_ sender: NSMenuItem) {
        guard let it = model.extraClipboard(sender.tag) else { return }
        if model.pick(it, action: .copy) { model.brief(L("Copied")) }
    }
    @objc private func copyRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Int64, let it = model.history.item(id) else { return }
        if model.pick(it, action: .copy) { model.brief(L("Copied")) }
    }
}
