import AppKit
import ClipCore
import SwiftUI

/// Builds the app's parts and connects them: model, menu bar icon, popup, global shortcut and windows.
final class AppController: NSObject, NSWindowDelegate {
    let model: AppModel
    let storeURL: URL?
    let popup: PopupController
    let status: StatusItemController
    let hotKey: HotKey
    /// Opens the popup on its Snippets tab (M9).
    let snippetsHotKey: HotKey
    private var lastDock: DockIcon?
    var windows: [String: NSWindow] = [:]
    /// The app that was in front before our history window, which "use" returns to.
    private var previousApp: NSRunningApplication?
    lazy var historyState: HistoryWindowState = {
        let s = HistoryWindowState(model: model)
        s.use = { [weak self] item, action in self?.use(item, action) }
        s.pasteAll = { [weak self] items, plain in self?.backToPreviousApp { self?.popup.multi.pasteAll(items, plain: plain, remove: false) } }
        s.oneByOne = { [weak self] items in self?.backToPreviousApp { self?.popup.multi.start(items) } }
        s.addToQueue = { [weak self] items in self?.popup.multi.add(items) }
        return s
    }()

    init(model: AppModel, storeURL: URL?) {
        self.model = model
        self.storeURL = storeURL
        popup = PopupController(model: model)
        status = StatusItemController(model: model)
        var openPopup: () -> Void = {}
        hotKey = HotKey { openPopup() }
        var openSnippetsTab: () -> Void = {}
        snippetsHotKey = HotKey { openSnippetsTab() }
        super.init()
        openSnippetsTab = { [weak self] in self?.popup.openSnippetsTab() }
        openPopup = { [weak self] in self?.popup.shortcutPressed() }
        popup.statusItemFrame = { [weak self] in self?.status.buttonFrame }
        popup.openSettings = { [weak self] in self?.showSettings() }
        popup.openAbout = { [weak self] in self?.showAbout() }
        popup.openEditor = { [weak self] in self?.showEditor($0) }
        popup.openHistory = { [weak self] in self?.showHistory() }
        popup.tryIt = { [weak self] in self?.tryIt() }
        status.onOpen = { [weak self] in self?.popup.toggle() }
        status.openSettings = { [weak self] in self?.showSettings() }
        status.openAbout = { [weak self] in self?.showAbout() }
        status.openHistory = { [weak self] in self?.showHistory() }
        status.openHelp = { [weak self] in self?.showHelp() }
        status.openGuide = { [weak self] in self?.showWelcome() }
        model.onShortcutsChange = { [weak self] in self?.registerShortcut(warn: false) }
        model.openTools = { [weak self] item, tab in self?.showTools(item, tab: tab) }
        model.openAsk = { [weak self] in self?.showAsk() }
        status.openAsk = { [weak self] in self?.showAsk() }
        status.openLog = { [weak self] in self?.showLog() }
        setUpSnippets()
        setUpGlobalKeys()
        setUpSafetyNets()
        setUpQueue()
        setUpRules()
        setUpFormats()
        setUpAutomation()
        setUpItemTools()
        setUpLocks()
        setUpCapture()
        setUpLook()
        model.listeners.append { [weak self] in
            guard let self, self.lastDock != self.model.settings.dockIcon else { return }
            self.lastDock = self.model.settings.dockIcon
            self.updateDock()
        }
    }

    lazy var secretService = SecretService(model: model)
    lazy var snippetStore = SnippetStore(model: model, homeFolder: SnippetPaths.home)
    lazy var snippetPaster = SnippetPaster(model: model, store: snippetStore)
    lazy var expander = Expander(model: model, store: snippetStore, paster: snippetPaster)
    lazy var snippetsState = SnippetsWindowState(store: snippetStore, paster: snippetPaster)
    /// Answers the self-test gives the {ask …} form (nil: each label's first choice, or the label itself).
    var snippetTestAnswers: [String: String]?
    // M10: global keys, Type In, Quick Copy, mouse triggers.
    lazy var globalKeys = GlobalKeys(model: model)
    lazy var typer = Typer(model: model)
    lazy var mouseTriggers = MouseTriggers(model: model)
    var quickCursor = QuickCopyCursor()
    var quickPastePending = false
    var lastCollectionKey: (id: Int64, at: Date)?
    let settingsNav = SettingsNav()
    // M11: timed clear and the Clean Up window.
    var wipeTimer: Timer?
    lazy var cleanUpState = CleanUpState(model: model)
    // M12: paste sequence, ⌘C twice, the bezel.
    var sequence = PasteSequence()
    var doubleCopy = RepeatPress(window: 0.4)
    var copyMonitor: Any?
    lazy var bezel = BezelController(model: model)
    let cli = CLIServer(url: CLIService.socketURL(support: AppPaths.supportDirectory))
    // M13: the next rule expiry.
    var expiryTimer: Timer?
    var sharedFilesTimer: Timer?
    lazy var formatsState = FormatsState(model: model)
    lazy var itemTools = ItemToolsHub(model: model)
    lazy var outsideEdits = OutsideEdits(model: model)
    var relockTimer: Timer?
    var folderTimer: Timer?
    lazy var screenshots = ScreenshotWatcher(model: model)
    lazy var copyPreview = CopyPreviewPanel(model: model)
    lazy var quickPreview = QuickCopyPreview(model: model)
    lazy var windowLook = WindowLook(model: model)
    // M21: permission re-check and tips.
    var housekeepingTimer: Timer?
    var tipTick = 0
    lazy var storageState = StorageState(model: model)
    lazy var rulesState = RulesWindowState(model: model)

    func start() {
        if !System.selfTest {
            NSApp.servicesProvider = secretService
            NSUpdateDynamicServices()
        }
        if let reason = model.memoryOnlyReason { System.tell(L("History in memory only"), info: reason) }
        applyCaptureProtection()
        model.listeners.append { [weak self] in self?.applyCaptureProtection() }
        model.listeners.append { [weak self] in self?.syncSpotlight() }
        model.listeners.append { [weak self] in self?.updateWatchers() }
        updateWatchers()
        shellState.updateWatch()
        syncSpotlight()
        model.refreshRates()
        DoubleTap.shared.onDoubleTap = { [weak self] in self?.popup.shortcutPressed() }
        DoubleTap.shared.modifier = model.settings.doubleTapModifier
        model.listeners.append { [weak self] in DoubleTap.shared.modifier = self?.model.settings.doubleTapModifier ?? "" }
        Appearance.apply(model.settings.theme)
        updateDock()
        registerShortcut(warn: true)
        model.startWatching()
        startSnippets()
        startGlobalKeys()
        updateWipeTimer()
        updateCopyMonitor()
        model.fire(.started)
        if !model.settings.welcomeDone { showWelcome() }
        updates.start()
        setUpHousekeeping()
    }

    // MARK: Shortcut

    func registerShortcut(warn: Bool) {
        let problem = hotKey.register(model.settings.openShortcut)
        if warn, problem != nil, let s = model.settings.openShortcut {
            System.tell(String(format: L("The shortcut %@ is used by another app."), KeyLabel.refreshed(s)?.display ?? ""),
                        info: L("Choose another one in Settings › General. The menu bar icon still opens the history."))
        }
    }

    /// The warning the recorder shows for a newly typed shortcut.
    func shortcutWarning(_ s: Shortcut) -> String? {
        hotKey.unregister()
        defer { hotKey.register(model.settings.openShortcut) }
        if s.keyCode == 9 && s.modifiers == Shortcut.command | Shortcut.shift {
            return L("⇧⌘V is Paste and Match Style in many apps; it will stop working there.")
        }
        return HotKey.isTaken(s) ? L("Another app or macOS already uses this shortcut; it may not work.") : nil
    }

    // MARK: Windows

    func window(_ key: String, title: String, content: some View, style: NSWindow.StyleMask = [.titled, .closable, .resizable]) -> NSWindow {
        if let w = windows[key] { return w }
        let host = NSHostingController(rootView: content)
        let w = NSWindow(contentViewController: host)
        w.title = title
        w.styleMask = style
        w.isReleasedWhenClosed = false
        w.setFrameAutosaveName("GrabwellClipboard.\(key)")
        w.sharingType = model.settings.hideFromCaptures ? .none : .readOnly
        windows[key] = w
        return w
    }

    func present(_ w: NSWindow) {
        if System.selfTest { System.record("show \(w.title)"); return }
        NSApp.activate(ignoringOtherApps: true)
        if !w.isVisible { w.center() }
        w.makeKeyAndOrderFront(nil)
        // Never leave a window off screen (e.g. after a display was unplugged).
        if let screen = w.screen ?? NSScreen.main, !screen.visibleFrame.intersects(w.frame) { w.center() }
    }

    lazy var historyWindow: NSWindow = {
        let w = window("history", title: L("Clipboard History"), content: HistoryWindowView(state: historyState, app: self),
                       style: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView])
        w.contentMinSize = NSSize(width: 820, height: 440)
        w.setContentSize(NSSize(width: 1000, height: 640))
        w.delegate = self
        windowLook.watch(w, isHistory: true)
        return w
    }()

    lazy var toolsState: ToolsState = {
        let s = ToolsState(model: model)
        s.paste = { [weak self] text in
            self?.windows["tools"]?.orderOut(nil)
            self?.backToPreviousApp { _ = self?.model.saveSearchText(text); System.pressPaste() }
        }
        return s
    }()

    /// The Tools window on one item (a secret asks for Touch ID first).
    func showTools(_ item: ClipItem, tab: ToolsTab) {
        model.afterAuth(for: [item], L("work with a secret from your clipboard history")) { [weak self] in
            guard let self else { return }
            if let front = NSWorkspace.shared.frontmostApplication, front != NSRunningApplication.current { self.previousApp = front }
            self.toolsState.show(item, tab: tab)
            let w = self.window("tools", title: L("Tools"), content: ToolsView(state: self.toolsState))
            w.contentMinSize = NSSize(width: 680, height: 440)
            self.present(w)
        }
    }

    let spotlight = SpotlightIndex()
    private var lastRatesSetting = false

    func syncSpotlight() {
        spotlight.sync(model.items, on: model.settings.spotlight)
        if model.settings.currencyRates != lastRatesSetting { lastRatesSetting = model.settings.currencyRates; model.refreshRates() }
    }

    /// A clip picked in Spotlight: the history window opens on it.
    func openFromSpotlight(_ id: Int64) {
        showHistory()
        historyState.place = .all
        historyState.query = ""
        historyState.selection = [id]
    }

    lazy var askState = AskState(model: model)
    lazy var updates = Updates(model: model)
    lazy var keyWatch = KeyWatch(model: model)
    lazy var serviceLog = ServiceLogWatcher(model: model)
    /// The home folder whose shell files are read (the self-test points it at a scratch folder).
    var shellHome = System.selfTest
        ? FileManager.default.temporaryDirectory.appendingPathComponent("grabwell-clipboard-shell-\(ProcessInfo.processInfo.processIdentifier)")
        : FileManager.default.homeDirectoryForCurrentUser
    lazy var shellState = ShellState(model: model, home: shellHome)
    lazy var logState = LogState(model: model, shell: shellState)
    private var lastShellWatch: Bool?

    func updateWatchers() {
        keyWatch.update()
        serviceLog.update()
        if lastShellWatch != model.settings.shellWatch { lastShellWatch = model.settings.shellWatch; shellState.updateWatch() }
    }

    func showLog(_ tab: LogTab? = nil) {
        if let tab { logState.tab = tab }
        let w = window("log", title: L("Clipboard Log"), content: LogWindowView(state: logState))
        w.contentMinSize = NSSize(width: 640, height: 420)
        present(w)
    }

    func showAsk() {
        if let front = NSWorkspace.shared.frontmostApplication, front != NSRunningApplication.current { previousApp = front }
        let w = window("ask", title: L("Ask Your Clips"), content: AskView(state: askState))
        w.contentMinSize = NSSize(width: 520, height: 360)
        present(w)
    }

    func showHistory() {
        model.watchSharing(true)
        if let front = NSWorkspace.shared.frontmostApplication, front != NSRunningApplication.current { previousApp = front }
        present(historyWindow)
        updateDock()
    }

    func showHelp() {
        present(window("help", title: L("Grabwell Clipboard Help"), content: HelpView(model: model) { [weak self] in self?.tryIt() }))
    }

    /// From the history window: put the item on the clipboard, go back to the app that was in front, and paste
    /// there when the action pastes and Accessibility allows (otherwise the user presses ⌘V).
    func use(_ item: ClipItem, _ action: PickAction) {
        let ok = model.pick(item, action: action) { [weak self] in
            if System.selfTest { System.pressPaste(); return }
            NSApp.hide(nil)
            self?.previousApp?.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { System.pressPaste() }
        }
        if !ok, let n = model.notice { model.notice = nil; System.tell(n) }
        else if !action.pastes, !System.selfTest {
            NSApp.hide(nil)
            previousApp?.activate()
        }
    }

    /// Keeps our windows out of screenshots, recordings and shared screens (setting on by default).
    func applyCaptureProtection() {
        let type: NSWindow.SharingType = model.settings.hideFromCaptures ? .none : .readOnly
        for w in [popup.panel, popup.preview.panel, popup.multi.hud].compactMap({ $0 }) + Array(windows.values) where w.sharingType != type { w.sharingType = type }
    }

    /// Hides our app so the previous one is in front again, then runs `then` once it has the keyboard.
    func backToPreviousApp(then: @escaping () -> Void) {
        if System.selfTest { then(); return }
        NSApp.hide(nil)
        previousApp?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: then)
    }

    /// Dock icon: never, only while the history window is open, or always.
    func updateDock() {
        if System.selfTest { return }
        let open = windows["history"]?.isVisible == true
        let show = model.settings.dockIcon == .always || (model.settings.dockIcon == .whileWindowOpen && open)
        NSApp.setActivationPolicy(show ? .regular : .accessory)
        if show { NSApp.activate(ignoringOtherApps: true) }
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === windows["history"] else { return }
        model.watchSharing(false)
        DispatchQueue.main.async { self.updateDock() }
    }

    func windowDidMiniaturize(_ notification: Notification) {}

    lazy var settingsWindow: NSWindow = {
        let w = window("settings", title: L("Grabwell Clipboard Settings"), content: SettingsView(model: model, app: self, nav: settingsNav))
        w.contentMinSize = NSSize(width: SettingsView.minWidth, height: 360)
        return w
    }()

    func showSettings() { present(settingsWindow) }

    func showSettings(tab: SettingsTab) {
        settingsNav.tab = tab
        present(settingsWindow)
    }

    /// Every global key and the popup's own keys in one list (row 12.11).
    func showCheatSheet() {
        present(window("cheatsheet", title: L("Keyboard Shortcuts"), content: CheatSheetView(model: model)))
    }

    func showAbout() {
        present(window("about", title: L("About Grabwell Clipboard"), content: AboutView(updates: updates, model: model), style: [.titled, .closable]))
    }

    func showWelcome() {
        let w = window("welcome", title: L("Welcome"), content: WelcomeView(model: model, app: self) { [weak self] in
            self?.model.settings.welcomeDone = true
            self?.windows["welcome"]?.close()
        })
        present(w)
    }

    func showEditor(_ item: ClipItem) {
        windows["edit"]?.close()
        windows["edit"] = nil
        let w = window("edit", title: L("Edit Item"), content: EditItemView(item: item, model: model) { [weak self] in
            self?.windows["edit"]?.close()
        })
        w.contentMinSize = item.kind == .text ? EditItemView.minSize : NSSize(width: EditItemView.minSize.width, height: 200)
        present(w)
    }

    /// Row 16.12: Rename…: a small window with the item's name.
    func showRename(_ item: ClipItem) {
        windows["rename"]?.close(); windows["rename"] = nil
        let w = window("rename", title: L("Rename"), content: RenameView(item: item, model: model) { [weak self] in
            self?.windows["rename"]?.close()
        }, style: [.titled, .closable])
        present(w)
    }

    // MARK: Storage

    func revealStore() {
        guard let storeURL else { return }
        if System.selfTest { return System.record("reveal store") }
        NSWorkspace.shared.activateFileViewerSelecting([storeURL])
    }

    /// Imports Maccy's history. Looks in Maccy's usual places first; when it isn't there (or can't be read),
    /// lets the user pick the file.
    func importFromMaccy() {
        model.settings.maccyImportOffered = true
        var url = MaccyImport.findStore()
        if url == nil {
            if System.selfTest { return System.record("choose Maccy file") }
            let panel = NSOpenPanel()
            panel.message = L("Choose Maccy's history file (Storage.sqlite).")
            panel.allowsOtherFileTypes = true
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK else { return }
            url = panel.url
        }
        guard let url else { return }
        switch model.importFromMaccy(url) {
        case .success(let n):
            System.tell(n == 0 ? L("Nothing new to import from Maccy.") : String(format: L("Imported %d items from Maccy."), n))
        case .failure(let e):
            System.tell(L("Maccy's history couldn't be imported."),
                        info: String(describing: e) + "\n\n" + L("If macOS asked whether Grabwell Clipboard may access data from other apps, choose Allow and try again."))
        }
    }
}

/// Where the history and settings live. The self-test script points both at a scratch place.
enum AppPaths {
    static var supportDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment["GRABWELL_CLIPBOARD_SUPPORT_DIR"] { return URL(fileURLWithPath: custom) }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Grabwell Clipboard", isDirectory: true)
    }

    /// The history file of the profile in use (row 10.20; the default one is History.sqlite).
    static var storeURL: URL {
        let s = ClipCore.Settings.decode(defaults.data(forKey: AppModel.settingsKey))
        let profile = s.profiles.contains(s.activeProfile) ? s.activeProfile : ""
        return supportDirectory.appendingPathComponent(Profiles.fileName(for: profile))
    }

    static var defaults: UserDefaults {
        if let suite = ProcessInfo.processInfo.environment["GRABWELL_CLIPBOARD_DEFAULTS_SUITE"], let d = UserDefaults(suiteName: suite) { return d }
        return .standard
    }

    /// Opens the history, offering a fresh start (keeping the damaged file aside) when it can't be read,
    /// instead of quitting without a word.
    static func openModel() -> AppModel? {
        let url = storeURL
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        // Row 10.19: chosen in Settings › Storage; nothing is written to disk.
        if ClipCore.Settings.decode(defaults.data(forKey: AppModel.settingsKey)).memoryOnlyHistory {
            return try? AppModel(store: Store(url: nil), clipboard: Clipboard(), defaults: defaults)
        }
        // The history is encrypted with a key from the login Keychain. If the Keychain refuses, the history is
        // kept in memory for this session only (nothing is written unencrypted).
        guard let key = KeyStore.historyKey() else {
            let m = try? AppModel(store: Store(url: nil), clipboard: Clipboard(), defaults: defaults)
            m?.memoryOnlyReason = L("The Keychain didn't give Grabwell Clipboard its key, so this session's history is kept in memory only and is gone when the app quits.")
            return m
        }
        do {
            return try AppModel(store: Store(url: url, key: key), clipboard: Clipboard(), defaults: defaults)
        } catch {
            let r = System.ask(L("The clipboard history can't be opened."),
                               info: String(describing: error) + "\n\n" + L("You can start a new history; the old file is kept beside it, renamed."),
                               buttons: [L("Start a New History"), L("Quit")])
            guard r == 0 else { return nil }
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            for suffix in ["", "-wal", "-shm"] {
                let from = URL(fileURLWithPath: url.path + suffix)
                let to = supportDirectory.appendingPathComponent("History-damaged-\(stamp).sqlite\(suffix)")
                try? FileManager.default.moveItem(at: from, to: to)
            }
            // Row 13.25: the history window then offers Restore from Backup and shows where the old file is.
            let m = try? AppModel(store: Store(url: url, key: key), clipboard: Clipboard(), defaults: defaults)
            m?.damagedFile = "History-damaged-\(stamp).sqlite"
            m?.diagnostics.add("history could not be opened: \(error)", at: Date(), always: true)
            return m
        }
    }
}
