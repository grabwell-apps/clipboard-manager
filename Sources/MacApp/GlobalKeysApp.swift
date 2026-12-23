import AppKit
import ClipCore
import SwiftUI

// MARK: Global keys and triggers (M10)

/// The keys on the Shortcuts page other than the open and snippets ones (those stay with AppController): one
/// HotKey per row. All of them, those two included, are switched off while an app from "Turn off in" is in front
/// (row 2.22), so that app gets the keys.
final class GlobalKeys {
    let model: AppModel
    var perform: (GlobalCommand) -> Void = { _ in }
    var suspendMain: () -> Void = {}
    var resumeMain: () -> Void = {}
    private var keys: [HotKey] = []
    /// Keys another app or macOS already holds; they never reach us.
    private(set) var taken: Set<Shortcut> = []
    private(set) var suspended = false
    private(set) var registered: [GlobalCommand] = []
    private var observer: Any?

    init(model: AppModel) { self.model = model }

    func start() {
        register()
        guard !System.selfTest else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.frontAppChanged(app?.bundleIdentifier)
        }
    }

    func register() {
        keys.forEach { $0.dispose() }
        keys = []; taken = []; registered = []
        guard !suspended else { return }
        var seen: Set<Shortcut> = Set([model.settings.openShortcut, model.settings.snippetsShortcut].compactMap { $0 })
        for b in model.settings.keyBindings {
            guard let k = b.shortcut, let cmd = GlobalCommand(id: b.command), seen.insert(k).inserted else { continue }
            registered.append(cmd)
            if System.selfTest { continue }   // the self-test never takes the user's keys
            let hk = HotKey { [weak self] in self?.perform(cmd) }
            if hk.register(k) != nil { taken.insert(k) }
            keys.append(hk)
        }
    }

    /// Row 2.22: off while a listed app is in front, back on when another one is.
    func frontAppChanged(_ bundleID: String?) {
        let off = bundleID.map { model.settings.shortcutsOffIn.contains($0) } ?? false
        guard off != suspended else { return }
        suspended = off
        if off { suspendMain() } else { resumeMain() }
        register()
        if System.selfTest { System.record(off ? "global keys off" : "global keys on") }
    }
}

// MARK: A small hint near the pointer (Quick Copy, saved, paused …)

enum Hint {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?
    static var hideFromCaptures = false

    static func show(_ text: String, lines: Int = 2) {
        if System.selfTest { return System.record("hint \(text)") }
        let p = panel ?? make()
        panel = p
        let host = NSHostingView(rootView: HintView(text: text, lines: lines))
        p.contentView = host
        let size = host.fittingSize
        let mouse = NSEvent.mouseLocation
        var origin = NSPoint(x: mouse.x + 14, y: mouse.y - size.height - 14)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            let f = screen.visibleFrame
            origin.x = min(max(origin.x, f.minX + 4), f.maxX - size.width - 4)
            origin.y = min(max(origin.y, f.minY + 4), f.maxY - size.height - 4)
        }
        p.sharingType = hideFromCaptures ? .none : .readOnly
        p.setFrame(NSRect(origin: origin, size: size), display: true)
        p.orderFrontRegardless()
        hideWork?.cancel()
        let w = DispatchWorkItem { p.orderOut(nil) }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: w)
    }

    private static func make() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return p
    }
}

struct HintView: View {
    let text: String
    let lines: Int
    static let maxWidth: CGFloat = 340

    /// As wide as the longest line needs, up to `maxWidth`; the text then wraps and the box grows to fit it.
    var width: CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widest = text.split(separator: "\n").map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return min(ceil(widest) + 2, HintView.maxWidth)
    }

    var body: some View {
        Text(text)
            .lineLimit(lines)
            .truncationMode(.tail)
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: Typing an item in (rows 3.18, 15.19)

extension System {
    /// The app a paste would go to now (nil when it's us or nothing). Row 2.25.
    static func frontAppName() -> String? {
        if selfTest { return "TextEdit" }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return app.localizedName
    }

    /// Runs `body` once no modifier key is held any more (so a global key's own ⌃⌥ doesn't reach the app with
    /// the paste or the typing), or after `timeout` seconds.
    static func whenKeysReleased(timeout: TimeInterval = 2, _ body: @escaping () -> Void) {
        if selfTest { return body() }
        let start = Date()
        func check() {
            let held = NSEvent.modifierFlags.intersection([.command, .option, .control, .shift])
            if held.isEmpty || Date().timeIntervalSince(start) > timeout { body() }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: check) }
        }
        check()
    }

    /// Types one character (Return and Tab as keys, so forms move on as with a real keyboard).
    static func typeCharacter(_ c: Character) {
        let src = CGEventSource(stateID: .hidSystemState)
        if c == "\n" || c == "\r\n" || c == "\r" { return postKey(36, src) }
        if c == "\t" { return postKey(48, src) }
        var units = Array(String(c).utf16)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
            e?.flags = []
            e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            e?.post(tap: .cgSessionEventTap)
        }
    }

    private static func postKey(_ code: CGKeyCode, _ src: CGEventSource?) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = []
            e?.post(tap: .cgSessionEventTap)
        }
    }
}

/// Types text as keystrokes, one character at a time, for fields that refuse a paste (password confirmations,
/// remote desktops). Esc stops it.
final class Typer {
    let model: AppModel
    private(set) var running = false
    private var stopRequested = false
    private var monitor: Any?

    init(model: AppModel) { self.model = model }

    func type(_ text: String) {
        guard !text.isEmpty else { return Hint.show(L("No text to type.")) }
        if System.selfTest { return System.record("type in \(text) at \(model.settings.typeInDelay)") }
        guard System.accessibilityGranted else {
            return Hint.show(String(format: L("Typing needs the %@ permission."), PastePermission.name))
        }
        stop()
        System.whenKeysReleased { [weak self] in self?.start(Array(text)) }
    }

    private func start(_ chars: [Character]) {
        running = true
        stopRequested = false
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53 { self?.stopRequested = true }
        }
        let gap = min(0.2, max(0.003, model.settings.typeInDelay))
        var i = 0
        func next() {
            guard !stopRequested, i < chars.count else { return stop() }
            System.typeCharacter(chars[i])
            i += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + gap, execute: next)
        }
        next()
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        running = false
    }
}

// MARK: Mouse triggers (rows 2.21, 15.21)

/// Opens the popup when a chosen mouse button is held, or when the pointer rests in a chosen screen corner.
final class MouseTriggers {
    let model: AppModel
    var fire: () -> Void = {}
    private var monitors: [Any] = []
    private var holdWork: DispatchWorkItem?
    private var cornerWork: DispatchWorkItem?
    private var inCorner = false

    init(model: AppModel) { self.model = model }

    func update() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        holdWork?.cancel(); cornerWork?.cancel(); inCorner = false
        guard !System.selfTest else { return }
        let s = model.settings
        if s.mouseHoldButton > 0, let m = NSEvent.addGlobalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp], handler: { [weak self] e in
            self?.button(e.buttonNumber, down: e.type == .otherMouseDown)
        }) { monitors.append(m) }
        if s.hotCorner != .off, let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            self?.moved(NSEvent.mouseLocation)
        }) { monitors.append(m) }
    }

    /// A button went down or up; held for the delay, it opens the popup.
    func button(_ number: Int, down: Bool) {
        guard number == model.settings.mouseHoldButton, number > 0 else { return }
        holdWork?.cancel(); holdWork = nil
        guard down else { return }
        holdWork = schedule(model.settings.mouseHoldDelay, "hold")
    }

    /// The pointer moved; resting in the chosen corner for the delay opens the popup (once per visit).
    func moved(_ p: NSPoint, screens: [NSRect] = NSScreen.screens.map(\.frame)) {
        let corner = ScreenCorner.at(p.x, p.y, screens: screens.map { ($0.minX, $0.minY, $0.width, $0.height) })
        let now = corner != .off && corner == model.settings.hotCorner
        guard now != inCorner else { return }
        inCorner = now
        cornerWork?.cancel(); cornerWork = nil
        if now { cornerWork = schedule(model.settings.hotCornerDelay, "corner") }
    }

    private func schedule(_ delay: Double, _ what: String) -> DispatchWorkItem? {
        if System.selfTest { System.record("mouse \(what) after \(delay)"); fire(); return nil }
        let w = DispatchWorkItem { [weak self] in self?.fire() }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
        return w
    }
}

// MARK: What each command does

extension GlobalCommand {
    func title(_ model: AppModel) -> String {
        switch self {
        case .open: return L("Open the popup")
        case .openSaved: return L("Open on Saved")
        case .openSnippets: return L("Open on Snippets")
        case .historyWindow: return L("Open the history window")
        case .settings: return L("Open Settings")
        case .cheatSheet: return L("Show the keyboard shortcuts")
        case .saveClipboard: return L("Save what's on the clipboard")
        case .togglePause: return L("Pause or resume recording")
        case .ignoreNext: return L("Don't keep the next copy")
        case .pastePlain: return L("Paste the clipboard as plain text")
        case .typeClipboard: return L("Type the clipboard in")
        case .quickPrevious: return L("Quick Copy: one older")
        case .quickNext: return L("Quick Copy: one newer")
        case .pasteNth(let n): return String(format: L("Paste item %d"), n)
        case .collection(let c): return String(format: L("Open “%@”"), model.collectionName(c) ?? "?")
        case .item(let i): return String(format: L("Paste “%@”"), model.history.item(i).map { RowText.make($0.displayTitle, specialSymbols: false, limit: 40) } ?? "?")
        case .pasteSequence: return L("Paste Sequentially")
        case .resetSequence: return L("Start the sequence over")
        case .collect: return L("Collect into the queue")
        case .showQueue: return L("Show the paste queue")
        case .pasteMenu: return L("Paste menu at the pointer")
        case .bezel: return L("Show items one at a time")
        case .slotCopy(let n): return String(format: L("Copy to clipboard %d"), n)
        case .slotPaste(let n): return String(format: L("Paste clipboard %d"), n)
        case .runRules: return L("Run the rules on the clipboard")
        case .runRulesPaste: return L("Run the rules and paste")
        case .keepClipboard: return L("Keep the clipboard now, even when paused")
        case .keepSelection: return L("Keep the selected text")
        case .action(let a): return String(format: L("Run “%@” on the selection"), model.action(a)?.name ?? "?")
        case .filter(let f): return String(format: L("Filter the selection with “%@”"), model.filter(f)?.name ?? "?")
        }
    }
}

extension AppController {
    func setUpGlobalKeys() {
        globalKeys.perform = { [weak self] in self?.perform($0) }
        globalKeys.suspendMain = { [weak self] in self?.hotKey.unregister(); self?.snippetsHotKey.unregister() }
        globalKeys.resumeMain = { [weak self] in
            guard let self else { return }
            self.registerShortcut(warn: false)
            self.snippetsHotKey.register(self.model.settings.snippetsShortcut)
        }
        mouseTriggers.fire = { [weak self] in
            guard let self, !self.popup.isOpen else { return }
            self.popup.open(byShortcut: false)
        }
        status.perform = { [weak self] in self?.perform($0) }
        popup.openCheatSheet = { [weak self] in self?.showCheatSheet() }
        status.openCheatSheet = { [weak self] in self?.showCheatSheet() }
        status.takeScreenshot = { [weak self] in self?.takeScreenshot(delay: $0) }
        status.openStats = { [weak self] in self?.showStatistics() }
        status.openWhatsNew = { [weak self] in self?.showWhatsNew(since: "0") }
        model.typeIn = { [weak self] text in self?.typer.type(text) }
        model.addItemKey = { [weak self] item in self?.addItemKey(item) }
        model.onSettingsChange.append { [weak self] old, new in
            guard let self else { return }
            if old.keyBindings != new.keyBindings || old.openShortcut != new.openShortcut
                || old.snippetsShortcut != new.snippetsShortcut || old.shortcutsOffIn != new.shortcutsOffIn {
                self.globalKeys.register()
            }
            if old.mouseHoldButton != new.mouseHoldButton || old.hotCorner != new.hotCorner { self.mouseTriggers.update() }
            Hint.hideFromCaptures = new.hideFromCaptures
        }
    }

    func startGlobalKeys() {
        pruneKeyBindings()
        Hint.hideFromCaptures = model.settings.hideFromCaptures
        globalKeys.start()
        mouseTriggers.update()
    }

    /// Item and collection keys whose item or collection is gone are dropped.
    func pruneKeyBindings() {
        let ids = Set(model.items.map(\.id)), cols = Set(model.history.collections.map(\.id))
        let kept = KeyBindings.pruned(model.settings.keyBindings, items: ids, collections: cols, actions: Set(model.settings.customActions.map(\.id)), filters: Set(model.settings.textFilters.map(\.id)))
        if kept != model.settings.keyBindings { model.settings.keyBindings = kept }
    }

    func perform(_ c: GlobalCommand) {
        switch c {
        case .open: popup.shortcutPressed()
        case .openSaved: popup.openTab(.saved)
        case .openSnippets: popup.openSnippetsTab()
        case .historyWindow: showHistory()
        case .settings: showSettings()
        case .cheatSheet: showCheatSheet()
        case .saveClipboard: saveClipboardNow()
        case .togglePause:
            model.togglePause()
            Hint.show(model.settings.paused ? L("Recording paused") : L("Recording again"))
        case .ignoreNext:
            model.ignoreNextCopy()
            Hint.show(L("The next copy won't be kept"))
        case .pastePlain: pastePlainNow()
        case .typeClipboard: typer.type(ClipItem(contents: model.clipboard.read()).plainText ?? "")
        case .quickPrevious: quickCopy(older: true)
        case .quickNext: quickCopy(older: false)
        case .pasteNth(let n): pasteNth(n)
        case .collection(let id): collectionKey(id)
        case .item(let id):
            guard let item = model.history.item(id) else { return Hint.show(L("That item is no longer in the history.")) }
            pickGlobally(item, paste: true)
        case .pasteSequence: pasteSequentially()
        case .resetSequence:
            sequence.reset()
            Hint.show(L("The sequence starts from the newest again"))
        case .collect: collectIntoQueue()
        case .showQueue: popup.multi.showQueue()
        case .pasteMenu: showPasteMenu()
        case .bezel: bezel.shortcutPressed()
        case .slotCopy(let n): copyToSlot(n)
        case .slotPaste(let n): pasteSlot(n)
        case .runRules: runRulesNow(paste: false)
        case .runRulesPaste: runRulesNow(paste: true)
        case .keepClipboard: keepClipboardNow()
        case .keepSelection: keepSelectionNow()
        case .action(let a): actionOnSelection(a)
        case .filter(let f): filterOnSelection(f)
        }
    }

    func perform(_ a: IconAction) {
        switch a {
        case .popup: popup.toggle()
        case .menu: status.showMenu()
        case .historyWindow: showHistory()
        case .saved: popup.openTab(.saved)
        case .snippets: popup.openSnippetsTab()
        case .togglePause: model.togglePause()
        case .ignoreNext: model.ignoreNextCopy()
        case .settings: showSettings()
        case .nothing: break
        }
    }

    /// The newest items in the popup's order (Recent tab, no search).
    var recentItems: [ClipItem] { Browse.results(model, place: .all, query: "", searchAll: false).map(\.item) }

    /// Rows 3.21, 3.22: pastes (or only copies) an item without opening anything.
    func pickGlobally(_ item: ClipItem, paste: Bool) {
        let plain = model.settings.pasteWithoutFormatting
        let action: PickAction = paste ? (plain ? .pastePlain : .paste) : (plain ? .copyPlain : .copy)
        System.whenKeysReleased { [weak self] in
            guard let self else { return }
            let ok = self.model.pick(item, action: action)
            if let n = self.model.notice { Hint.show(n); self.model.notice = nil }
            else if ok, !paste { Hint.show(L("Copied")) }
        }
    }

    func pasteNth(_ n: Int) {
        let list = recentItems
        guard n >= 1, n <= list.count else { return Hint.show(String(format: L("There is no item %d."), n)) }
        pickGlobally(list[n - 1], paste: model.settings.nthKeysPaste)
    }

    /// Row 3.17: what's on the clipboard now goes in as plain text; the clipboard keeps its formatting.
    func pastePlainNow() {
        let contents = model.clipboard.read()
        guard let text = ClipItem(contents: contents).plainText, !text.isEmpty else { return Hint.show(L("No text on the clipboard.")) }
        guard System.accessibilityGranted else {
            return Hint.show(String(format: L("Pasting needs the %@ permission."), PastePermission.name))
        }
        let concealed = contents.contains { CaptureRules.privateMarkers.contains($0.type) }
        System.whenKeysReleased { [weak self] in
            guard let self else { return }
            if concealed { self.model.clipboard.write(secretText: text) } else { self.model.clipboard.write(text: text); self.model.clipboard.markTransient() }
            System.pressPaste()
            self.model.restoreClipboard(contents, after: 0.4)
        }
    }

    /// Row 2.18: keeps what's on the clipboard in Saved.
    func saveClipboardNow() {
        model.tick()   // records the copy if it's new
        let contents = model.clipboard.read()
        let newest = model.items.max { $0.lastCopiedAt < $1.lastCopiedAt }
        guard !contents.isEmpty, let item = newest, item.plainText == ClipItem(contents: contents).plainText else {
            return Hint.show(L("Nothing on the clipboard to save."))
        }
        if !item.saved { model.toggleSaved(item) }
        Hint.show(L("Saved"))
    }

    /// Row 3.23: steps the clipboard through the history; with "paste when released", pastes once the keys are let go.
    func quickCopy(older: Bool) {
        let list = recentItems
        guard let i = quickCursor.step(older: older, count: list.count) else {
            if model.settings.quickCopyPreview, quickPastePending { return }   // the card stays on the last item
            return Hint.show(older ? L("No older item") : L("This is the newest item"))
        }
        let item = list[i]
        if item.isSecret, model.settings.requireAuthForSecrets {
            quickPreview.hide()
            return Hint.show(String(format: L("%d · a secret: pick it in the popup"), i + 1))
        }
        let full = model.history.complete(item)
        guard full.isComplete, !full.contents.isEmpty else { return Hint.show(L("Nothing to paste for this item. Copy it again from its source.")) }
        model.clipboard.write(full)
        if model.settings.quickCopyPreview {
            quickPreview.show(item, index: i, count: list.count, pastesOnRelease: model.settings.quickCopyPastes)
        } else {
            let lines = QuickCopyLines.clamp(model.settings.quickCopyLines)
            let title = model.contentHidden ? L(item.category.title)
                : item.kind == .image ? L("Image")
                : item.isSecret ? CopyPreview.line(for: item)
                : QuickCopyLines.excerpt(item.plainText ?? item.displayTitle, lines: lines)
            Hint.show("\(i + 1) · \(title)", lines: lines)
        }
        if model.settings.quickCopyPastes, !quickPastePending {
            quickPastePending = true
            System.whenKeysReleased(timeout: 10) { [weak self] in
                self?.quickPastePending = false
                self?.quickPreview.hide()
                guard System.accessibilityGranted else { return }
                System.pressPaste()
            }
        }
    }

    /// Row 2.19: opens the popup on the collection; pressed twice quickly, copies the selection into it.
    func collectionKey(_ id: Int64, now: Date = Date()) {
        if let last = lastCollectionKey, last.id == id, now.timeIntervalSince(last.at) < 0.4 {
            lastCollectionKey = nil
            popup.close()
            guard let text = System.selectedText(), !text.isEmpty else { return Hint.show(L("Nothing is selected.")) }
            _ = model.newItem(text: text, name: nil, saved: false, collection: id)
            Hint.show(String(format: L("Added to “%@”"), model.collectionName(id) ?? ""))
            return
        }
        lastCollectionKey = (id, now)
        popup.openTab(.collection(id))
    }

    /// Tools › Global Shortcut…: adds a row for the item on the Shortcuts page and opens it.
    func addItemKey(_ item: ClipItem) {
        let cmd = GlobalCommand.item(item.id).id
        if !model.settings.keyBindings.contains(where: { $0.command == cmd }) {
            model.settings.keyBindings.append(KeyBinding(command: cmd, shortcut: nil))
        }
        showSettings(tab: .shortcuts)
    }
}
