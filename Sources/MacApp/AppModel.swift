import AppKit
import ClipCore
import Observation

/// The running app's state: settings, the history, the clipboard watcher, pause, and what a pick does.
/// Everything here runs on the main thread.
@Observable
final class AppModel {
    var settings: Settings { didSet { settingsChanged(from: oldValue) } }
    /// The history in display order; refreshed after every change.
    private(set) var items: [ClipItem] = []
    /// When a timed pause ends (nil: paused until resumed, or not paused).
    private(set) var pausedUntil: Date?
    /// The last problem worth showing in the popup's status line (e.g. "Every pin letter is in use").
    var notice: String?
    /// Copies refused (too large, low disk, copying in a loop), newest first; shown in the history window.
    private(set) var refusals: [(at: Date, reason: String)] = []
    private(set) var collections: [ClipCollection] = []
    /// Secrets not kept (history set to never store them), by app and kind; this session only, no content.
    private(set) var secretRefusals: [String: Int] = [:]
    /// Copies other apps marked private and that were skipped, by app; this session only.
    private(set) var privacySkips: [String: Int] = [:]
    /// Kinds the user let through with "Keep ones like this", until the app quits.
    var allowedSecretKinds: Set<String> = []
    /// Secrets shown in full after Touch ID, and until when.
    private(set) var revealed: [Int64: Date] = [:]
    /// True while the screen seems to be shared or recorded and the setting hides content.
    private(set) var contentHidden = false
    /// Set when the Keychain refused the key: the history lives in memory for this session.
    var memoryOnlyReason: String?
    /// M21: what happened, for the diagnostics report (no clip contents) (rows 13.17, 15.37).
    @ObservationIgnored var diagnostics = DiagnosticsLog()
    /// Pasting was allowed before and isn't any more (row 15.36).
    var permissionLost = false
    /// The old history couldn't be opened and was put aside under this name (row 13.25).
    var damagedFile: String?

    @ObservationIgnored let history: History
    @ObservationIgnored let clipboard: Clipboard
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var watcher: Timer?
    @ObservationIgnored private var pauseTimer: Timer?
    @ObservationIgnored private var lastCapturedID: Int64?
    @ObservationIgnored private let guardian = CaptureGuard()
    /// The time used by the copy-loop check (the self-test moves it on by itself).
    @ObservationIgnored var clock: () -> Date = { Date() }
    @ObservationIgnored private var autoClear: (timer: Timer, change: Int)?
    @ObservationIgnored private var shareTimer: Timer?
    @ObservationIgnored private var ageTimer: Timer?
    /// The script keys' last seen values, so only a change made from outside acts.
    @ObservationIgnored private var scriptPause = false
    /// Called when the history, the pause state or a visible setting changes (menu bar icon, popup list).
    @ObservationIgnored var listeners: [() -> Void] = []
    /// Told about each copy recorded from the clipboard (not our own writes): the queue collects it, a paste
    /// sequence starts over (M12).
    @ObservationIgnored var onNewCopy: [(ClipItem) -> Void] = []
    /// Called after an item is pasted from the app (M15: Suggestions and hooks).
    @ObservationIgnored var onPasted: [(ClipItem) -> Void] = []
    /// Items that fit the app in front, worked out when the popup opens (rows 5.20, 15.34).
    var suggested: [ClipItem] = []
    @ObservationIgnored var suggestionApp: String?
    /// Values an organisation forced (row 13.24), and the keys they cover.
    @ObservationIgnored var managedForced: [String: Any] = [:]
    var managedKeys: Set<String> = []
    /// What rules and actions did (row 18.4), newest first; kept until quit.
    var actionLog = ActionLog()
    /// A copy refused for its size, waiting for "Save Anyway" (row 1.25).
    @ObservationIgnored var oversize: (contents: [ClipContent], app: String?, bytes: Int)?
    /// Shows the "Save Anyway?" notice; set by the controller.
    @ObservationIgnored var onOversize: (Int) -> Void = { _ in }
    /// Runs the effects of matching rules that need the app (pinning, notices, actions); set by the controller.
    @ObservationIgnored var ruleEffects: (RuleOutcome, ClipItem) -> Void = { _, _ in }
    /// An item's menu › Run Rules / Actions (set by the controller).
    @ObservationIgnored var runRulesOn: (ClipItem) -> Void = { _ in }
    @ObservationIgnored var runActionOn: (CustomAction, ClipItem) -> Void = { _, _ in }
    /// Runs a filter on an item; the result becomes a new item (row 8.13).
    @ObservationIgnored var runFilterOn: (TextFilter, ClipItem) -> Void = { _, _ in }
    // M14 (rows 3.24, 3.25, 7.18, 16.10), set by the controller.
    @ObservationIgnored var pasteFormat: (ClipItem, String, Bool) -> Void = { _, _, _ in }
    @ObservationIgnored var fileAction: (ClipItem, Bool) -> Void = { _, _ in }
    @ObservationIgnored var openFormats: (ClipItem) -> Void = { _ in }
    @ObservationIgnored var openStorage: () -> Void = {}
    /// M17: item tools (Quick Look, Share, Compare …), run by the app controller.
    @ObservationIgnored var itemTool: (ItemTool, [ClipItem]) -> Void = { _, _ in }
    // M18: locks (rows 9.21, 6.15, 15.25) and editing in another app (rows 6.24, 15.29)
    /// The whole history is locked (Settings › Privacy › Lock the history).
    var historyLocked = false
    /// Locked collections are open until they lock again.
    var collectionsUnlocked = false
    /// When the app was last used (popup or a window); nil while in use. Locks follow from it.
    @ObservationIgnored var lastUsed: Date?
    /// Items open in another app, with that app's name; saving there updates the item.
    var outsideEditing: [Int64: String] = [:]
    @ObservationIgnored var outsideEdit: (ClipItem, Bool) -> Void = { _, _ in }
    @ObservationIgnored var openRules: () -> Void = {}
    /// Called when the open shortcut changes.
    @ObservationIgnored var onShortcutsChange: (() -> Void)?
    /// Opens the Tools window (Transform, Pick Words, Translate) on an item; set by the controller.
    @ObservationIgnored var openTools: (ClipItem, ToolsTab) -> Void = { _, _ in }
    /// Opens the Ask window; set by the controller.
    @ObservationIgnored var openAsk: () -> Void = {}
    /// The snippet library (M9); set by the controller.
    @ObservationIgnored var snippetStore: SnippetStore?
    /// Called after every settings change with the old and new settings (snippets, expansion, shortcuts).
    @ObservationIgnored var onSettingsChange: [(Settings, Settings) -> Void] = []
    /// Makes snippets from history items and opens them in the Snippets window; set by the controller.
    @ObservationIgnored var newSnippet: ([ClipItem]) -> Void = { _ in }
    /// Types text in as keystrokes (row 3.18) and adds a global key for an item (row 3.22).
    @ObservationIgnored var typeIn: (String) -> Void = { _ in }
    /// Undo steps (row 10.13) and a counter that changes with them, so menus can follow.
    @ObservationIgnored var undoSteps: [UndoStep] = []
    var undoVersion = 0
    @ObservationIgnored var addItemKey: (ClipItem) -> Void = { _ in }
    /// The clipboard log (M7): newest first, at most 5,000 rows, saved in the history file.
    @ObservationIgnored let logBook: ClipLogBook
    /// Moves on with every log change, so log views refresh.
    private(set) var logVersion = 0
    /// When the user last pressed ⌘C or ⌘X (with key tracking on).
    @ObservationIgnored var lastCopyKeyAt: Date?
    /// Rates the self-test uses instead of fetched ones.
    @ObservationIgnored var ratesOverride: Solver.Rates?

    static let settingsKey = "settings"
    /// Written as the source of our own clipboard writes (row 9.23).
    static let ownBundleID = Bundle.main.bundleIdentifier ?? "app.grabwell.clipboard"
    /// Keys scripts can set with `defaults write app.grabwell.clipboard …` (the same names Maccy uses, so
    /// existing scripts carry over): pause/resume, and ignore only the next copy.
    static let scriptPauseKey = "ignoreEvents", scriptIgnoreNextKey = "ignoreOnlyNextEvent"

    init(store: Store, clipboard: Clipboard, defaults: UserDefaults) throws {
        self.defaults = defaults
        var s = Settings.decode(defaults.data(forKey: AppModel.settingsKey))
        // A pause never outlives the app: after a relaunch, recording is on (unless a script asks otherwise).
        scriptPause = defaults.bool(forKey: AppModel.scriptPauseKey)
        s.paused = scriptPause
        s.ignoreNextCopy = false
        let forced = System.managedValues(defaults)
        let (m, keys) = s.applyingManaged(forced)
        s = m
        settings = s
        managedForced = forced
        managedKeys = keys
        self.clipboard = clipboard
        clipboard.sourceMarker = s.markOwnWrites ? AppModel.ownBundleID : nil
        history = try History(store: store, settings: s)
        logBook = ClipLogBook(entries: (try? store.loadLog()) ?? [])
        history.onChange = { [weak self] in self?.refresh() }
        try? history.dropKindsNotKeptAcrossRestart()
        try? history.dropMemoryOnlyItems()
        try? history.trim()
        refresh()
    }

    // MARK: Lists

    func refresh() {
        items = history.ordered
        collections = history.collections
        notify()
    }

    func notify() { listeners.forEach { $0() } }

    /// Exchange rates for Solve, when the user turned them on (fetched once a day).
    var rates: Solver.Rates? { settings.currencyRates ? (ratesOverride ?? CurrencyRates.cached(defaults)) : nil }
    func refreshRates() { if settings.currencyRates { CurrencyRates.refreshIfOld(defaults) } }

    var isRecording: Bool { !settings.paused && settings.keepHistory && (settings.saveText || settings.saveImages || settings.saveFiles) }

    // MARK: Watching the clipboard

    func startWatching() {
        watcher?.invalidate()
        let t = Timer(timeInterval: max(0.05, settings.checkInterval), repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        watcher = t
        // Age limits ("delete after", each kind's "keep for") are applied every ten minutes.
        ageTimer?.invalidate()
        let a = Timer(timeInterval: 600, repeats: true) { [weak self] _ in try? self?.history.trim(); self?.refresh() }
        a.tolerance = 60
        RunLoop.main.add(a, forMode: .common)
        ageTimer = a
    }

    func stopWatching() { watcher?.invalidate(); watcher = nil }

    func tick() {
        readScriptKeys()
        let changes = clipboard.changesSinceLastCheck()
        guard changes > 0 else { return }
        let contents = clipboard.read()
        logChange(contents, frontmost: Self.frontmostBundleID(), missed: changes - 1)
        let item = capture(contents, application: Self.frontmostBundleID())
        if diagnostics.isRecording(now: clock()) {
            let bytes = contents.reduce(0) { $0 + $1.data.count }
            diagnostics.add(item.map { "copy kept: \($0.category.rawValue), \(bytes) bytes, \(contents.count) formats, from \(AppIcons.name($0.application) ?? "unknown app")" }
                            ?? "copy not kept: \(contents.count) formats, \(bytes) bytes", at: clock())
        }
        if let item { onNewCopy.forEach { $0(item) } }
    }

    func bumpLog() { logVersion &+= 1 }

    /// Copies from Universal Clipboard are shown as coming from "iCloud".
    static let iCloudSource = "com.apple.iCloud"

    static func frontmostBundleID() -> String? {
        if System.selfTest { return "app.grabwell.selftest" }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    /// One new copy: applies the capture rules, then adds (or updates) the item.
    /// `forced` (row 1.23: kept on purpose): pausing, the ignore lists and the size limit don't apply.
    @discardableResult
    func capture(_ contents: [ClipContent], application: String?, forced: Bool = false) -> ClipItem? {
        let types = Set(contents.map(\.type))
        var app = application
        if types.contains(ClipType.universalClipboard) { app = AppModel.iCloudSource }
        if let d = contents.first(where: { $0.type == ClipType.source })?.data,
           let named = String(data: d, encoding: .utf8), !named.isEmpty { app = named }
        guard settings.keepHistory else { return nil }
        var rulesFor = settings
        if forced {
            rulesFor.paused = false; rulesFor.ignoreNextCopy = false; rulesFor.ignoredApps = []
            rulesFor.ignoreAllExceptListed = false; rulesFor.ignoredPatterns = []
        }
        switch CaptureRules.decide(contents, application: app, settings: rulesFor) {
        case .skip(.ignoreNextCopy):
            settings.ignoreNextCopy = false
            return nil
        case .skip(.markedPrivate):
            privacySkips[AppIcons.name(app) ?? L("Unknown app"), default: 0] += 1
            return nil
        case .skip:
            return nil
        case .keep(let kept):
            let bytes = kept.reduce(0) { $0 + $1.data.count }
            let free = (try? history.store.url?.deletingLastPathComponent()
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? nil
            guardian.maxBytes = max(1, settings.maxCopyMB) * 1_048_576
            if !forced, let refusal = guardian.check(bytes: bytes, freeDisk: free, application: app, now: clock()) {
                refuse(refusal, app: app)
                if case .tooLarge(let b) = refusal {
                    oversize = (kept, app, b)
                    onOversize(b)
                }
                return nil
            }
            var item = ClipItem(contents: kept, application: app)
            // Row 1.22: the page address and the window the copy came from.
            if settings.keepSourceDetails {
                item.sourceURL = SourceDetails.url(from: contents)
                if app == Self.frontmostBundleID() { item.windowTitle = System.frontWindowTitle() }
            }
            if let kind = SecretDetector.classify(item, application: app, settings: settings, allowed: allowedSecretKinds) {
                handleSecretOnClipboard(kind)
                guard settings.keepSecretsMasked else {
                    secretRefusals[(app ?? "") + "\u{1}" + kind.id, default: 0] += 1
                    return nil
                }
                item.secret = kind.id
            }
            if let img = item.imageData { item.thumbnail = Thumbnail.make(img) }
            // Row 1.24: copies of the copied files, kept inside the item.
            if settings.keepFileContents, !item.isSecret, item.kind == .file { keepFileCopies(&item) }
            // Rules on new copies (rows 18.1, 18.2); secrets never go through them.
            var outcome = RuleOutcome()
            if settings.rulesOn, !item.isSecret, !types.contains(ClipType.modified),
               settings.copyRules.contains(where: { $0.enabled && $0.trigger == .everyCopy }) {
                var input = RuleInput(item)
                if input.windowTitle == nil, settings.copyRules.contains(where: { !$0.windowTitle.isEmpty }), app == Self.frontmostBundleID() {
                    input.windowTitle = System.frontWindowTitle()
                }
                outcome = Rules.run(settings.copyRules, on: input, trigger: .everyCopy)
                if outcome.skip {
                    logRule(outcome, L("Not kept"))
                    return nil
                }
                outcome.apply(to: &item, now: clock())
            }
            do {
                // An app that marks the copy as a changed version of its last one replaces that entry.
                if types.contains(ClipType.modified), let id = lastCapturedID, var old = history.item(id), !old.isPinned {
                    old = history.complete(old)
                    old.contents = item.contents
                    old.title = item.title
                    old.thumbnail = item.thumbnail
                    old.lastCopiedAt = item.lastCopiedAt
                    old.savedFingerprint = item.computedFingerprint
                    try history.update(old, contents: true)
                    return old
                }
                let added = try history.add(item)
                lastCapturedID = added.id
                if !outcome.isEmpty { ruleEffects(outcome, added) }
                enrich(added)
                summarizeIfLong(added)
                if settings.soundOnCopy { System.play("Tink") }
                if settings.notifyOnCopy { System.notify(title: L("Copied"), body: added.displayTitle) }
                return added
            } catch {
                report(error)
                return nil
            }
        }
    }

    /// A secret was just copied: mark it concealed on the clipboard, start the auto-clear, and say so.
    private func handleSecretOnClipboard(_ kind: SecretKind) {
        if settings.concealDetected { clipboard.mark(CaptureRules.privateMarkers[0]) }
        if settings.autoClearSecretsSeconds > 0 { scheduleAutoClear() }
        if settings.notifyOnConceal { System.notify(title: L("Secret concealed"), body: L(kind.name)) }
    }

    /// Empties the clipboard after the chosen time, but only if nothing was copied since.
    func scheduleAutoClear() {
        autoClear?.timer.invalidate()
        let change = clipboard.pasteboard.changeCount
        let t = Timer(timeInterval: TimeInterval(settings.autoClearSecretsSeconds), repeats: false) { [weak self] _ in self?.runAutoClear() }
        RunLoop.main.add(t, forMode: .common)
        autoClear = (t, change)
    }

    /// (Also called by the self-test, instead of waiting.)
    func runAutoClear() {
        guard let a = autoClear else { return }
        autoClear = nil
        a.timer.invalidate()
        if clipboard.pasteboard.changeCount == a.change {
            clipboard.clear()
            logChange([], frontmost: Bundle.main.bundleIdentifier, missed: 0)
        }
    }

    var autoClearPending: Bool { autoClear != nil }

    /// Conceal clipboard now: marks what is on the clipboard concealed and masks its history entry.
    func concealClipboardNow() {
        let current = ClipItem(contents: clipboard.read())
        clipboard.mark(CaptureRules.privateMarkers[0])
        if let it = history.items.first(where: { $0.fingerprint == current.computedFingerprint }) {
            change(it.id) { if $0.secret == nil { $0.secret = SecretDetector.byUser.id } }
        }
        if settings.autoClearSecretsSeconds > 0 { scheduleAutoClear() }
    }

    /// Copy as Secret (Services menu): keeps the text masked in the history and puts it on the clipboard concealed.
    func copyAsSecret(_ text: String) {
        var item = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(text.utf8))], application: Self.frontmostBundleID())
        item.secret = SecretDetector.detect(text, options: settings.secretOptions)?.id ?? SecretDetector.byUser.id
        if settings.keepSecretsMasked { _ = try? history.add(item) }
        clipboard.write(secretText: text)
        if settings.autoClearSecretsSeconds > 0 { scheduleAutoClear() }
    }

    /// Shows a secret in full after Touch ID, for 30 seconds.
    func reveal(_ item: ClipItem, done: @escaping () -> Void = {}) {
        Auth.run(L("show a secret from your clipboard history")) { [weak self] ok in
            guard ok, let self else { return }
            self.revealed[item.id] = Date().addingTimeInterval(Auth.grace)
            done()
            // Masked again after 30 seconds.
            if !System.selfTest {
                DispatchQueue.main.asyncAfter(deadline: .now() + Auth.grace + 0.1) { [weak self] in
                    if let self, let t = self.revealed[item.id], t <= Date() { self.revealed[item.id] = nil }
                }
            }
        }
    }

    func hide(_ item: ClipItem) { revealed[item.id] = nil }

    func isRevealed(_ item: ClipItem) -> Bool {
        guard let until = revealed[item.id] else { return false }
        return until > Date()
    }

    /// The secrets refused this session, as (app name, kind id, kind name, count).
    var secretRefusalList: [(app: String?, kind: String, name: String, count: Int)] {
        secretRefusals.map { key, n in
            let parts = key.components(separatedBy: "\u{1}")
            let app = parts[0].isEmpty ? nil : parts[0]
            return (app, parts[1], SecretDetector.allKindNames[parts[1]] ?? parts[1], n)
        }.sorted { $0.count > $1.count }
    }

    /// "Keep ones like this": lets this kind through, from every app, until the app quits.
    func allowKind(_ id: String) {
        allowedSecretKinds.insert(id)
        secretRefusals = secretRefusals.filter { !$0.key.hasSuffix("\u{1}" + id) }
    }

    /// "Never capture from this app".
    func neverCapture(from app: String) {
        if !settings.ignoredApps.contains(app) { settings.ignoredApps.append(app) }
        secretRefusals = secretRefusals.filter { !$0.key.hasPrefix(app + "\u{1}") }
    }

    /// Checks for screen sharing now and every 3 seconds while `watching` is true.
    func watchSharing(_ watching: Bool) {
        shareTimer?.invalidate(); shareTimer = nil
        updateSharing()
        guard watching, !System.selfTest else { return }
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.updateSharing() }
        RunLoop.main.add(t, forMode: .common)
        shareTimer = t
    }

    func updateSharing() {
        let hidden = settings.hideWhenSharing && ScreenShare.isActive
        if hidden != contentHidden { contentHidden = hidden }
    }

    private func refuse(_ r: CaptureGuard.Refusal, app: String?) {
        let reason: String
        switch r {
        case .tooLarge(let b):
            reason = String(format: L("Not saved: the copy is %@, over the %d MB limit."), ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file), settings.maxCopyMB)
        case .lowDisk: reason = L("Not saved: less than 2 GB is free on the disk.")
        case .copyLoop(let a): reason = String(format: L("Not saved: %@ is copying over and over."), AppIcons.name(a) ?? a)
        }
        diagnostics.add("refused: " + reason, at: clock(), always: true)
        if refusals.first?.reason == reason, let t = refusals.first?.at, Date().timeIntervalSince(t) < 2 { return }
        refusals.insert((Date(), reason), at: 0)
        if refusals.count > 50 { refusals.removeLast() }
    }

    /// Reads text from a new picture, and the page title of a new link when link previews are on.
    func enrich(_ item: ClipItem) {
        if System.selfTest { return }
        if settings.recognizeText, item.category == .image, item.imageText == nil, let data = history.complete(item).imageData {
            Enrich.recognizeText(data) { [weak self] text in
                guard let self, let text, var it = self.history.item(item.id) else { return }
                it.imageText = text
                try? self.history.update(it)
            }
        }
        if settings.linkPreviews, item.category == .link, item.linkTitle == nil, let s = item.plainText?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: s.hasPrefix("www.") ? "https://" + s : s) {
            Enrich.pageTitle(url) { [weak self] title in
                guard let self, let title, var it = self.history.item(item.id) else { return }
                it.linkTitle = title
                try? self.history.update(it)
            }
        }
    }

    private func readScriptKeys() {
        let p = defaults.bool(forKey: AppModel.scriptPauseKey)
        if p != scriptPause {
            scriptPause = p
            p ? pause(for: nil) : resume()
        }
        if defaults.bool(forKey: AppModel.scriptIgnoreNextKey) {
            defaults.set(false, forKey: AppModel.scriptIgnoreNextKey)
            settings.ignoreNextCopy = true
        }
    }

    // MARK: Pause

    /// Pauses recording until resumed (nil) or for a number of seconds.
    func pause(for seconds: TimeInterval?) {
        pauseTimer?.invalidate(); pauseTimer = nil
        settings.paused = true
        if let seconds {
            pausedUntil = Date().addingTimeInterval(seconds)
            let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.resume() }
            RunLoop.main.add(t, forMode: .common)
            pauseTimer = t
        } else {
            pausedUntil = nil
        }
        notify()
    }

    func resume() {
        pauseTimer?.invalidate(); pauseTimer = nil
        pausedUntil = nil
        settings.paused = false
        notify()
    }

    func togglePause() { settings.paused ? resume() : pause(for: nil) }

    func ignoreNextCopy() { settings.ignoreNextCopy = true }

    // MARK: Picking

    /// Puts an item on the clipboard; pastes it into the app in front when the action says so and Accessibility
    /// allows. Counts as a copy (the item moves up with "Time of last copy").
    /// Returns false when the item can't be used (its content is gone).
    @discardableResult
    func pick(_ item: ClipItem, action: PickAction, paste: @escaping () -> Void = { System.pressPaste() }) -> Bool {
        // M18: a locked history or collection opens first (pin keys, item keys and extra clipboards reach here too).
        if item.id >= 0, historyLocked || hiddenIDs.contains(item.id) {
            unlock { [weak self] in _ = self?.pick(item, action: action, paste: paste) }
            return true
        }
        // A secret needs Touch ID (or the password) first; it pastes still marked concealed.
        if item.isSecret, settings.requireAuthForSecrets {
            Auth.run(L("paste a secret from your clipboard history")) { [weak self] ok in
                if ok { self?.pickNow(item, action: action, paste: paste) }
            }
            return true
        }
        return pickNow(item, action: action, paste: paste)
    }

    @discardableResult
    private func pickNow(_ item: ClipItem, action: PickAction, paste: () -> Void) -> Bool {
        var full = history.complete(item)
        diagnostics.add("pick: \(action), \(item.category.rawValue)", at: clock())
        guard full.isComplete, !full.contents.isEmpty else {
            notice = L("Nothing to paste for this item. Copy it again from its source.")
            return false
        }
        let stored = full
        // Row 7.17: files that were moved or deleted come back from the kept copies, if there are any.
        if full.kind == .file, filesGone(full) {
            guard let restored = restoreKeptFiles(full) else {
                notice = L("The files of this item were moved or deleted.")
                return false
            }
            full = restored
        }
        // Row 3.19: with "put back" on, what the clipboard held before comes back after the paste.
        let snapshot = action.pastes && settings.restoreAfterPick && !full.isSecret ? clipboard.read() : nil
        clipboard.write(full, withoutFormatting: action.plain)
        if snapshot != nil { clipboard.markTransient() }
        if full.isSecret, settings.autoClearSecretsSeconds > 0 { scheduleAutoClear() }
        var bumped = stored
        bumped.lastCopiedAt = Date()
        bumped.numberOfCopies += 1
        if action.pastes, System.accessibilityGranted { bumped.pastedAt = clock() }
        try? history.update(bumped)
        if action.pastes {
            if System.accessibilityGranted {
                paste()
                onPasted.forEach { $0(bumped) }
                if settings.soundOnPaste { System.play("Pop") }
                if let snapshot { restoreClipboard(snapshot, after: 0.15 + min(0.9, max(0.1, settings.restoreDelay))) }
            } else {
                notice = String(format: L("Copied. Allow %@ in System Settings › Privacy & Security to paste automatically, or press ⌘V."), PastePermission.name)
            }
        }
        return true
    }

    /// Return with no search results: the typed text becomes a new item (if the capture rules allow it) and goes
    /// on the clipboard.
    func saveSearchText(_ text: String) -> ClipItem? {
        let contents = [ClipContent(type: ClipType.plainText, data: Data(text.utf8))]
        let item = capture(contents, application: Bundle.main.bundleIdentifier)
        clipboard.write(text: text)
        return item
    }

    // MARK: Changing items

    func change(_ id: Int64, _ body: (inout ClipItem) -> Void) {
        guard var it = history.item(id) else { return }
        body(&it)
        do { try history.update(it) } catch { report(error) }
    }

    func toggleSaved(_ item: ClipItem) { change(item.id) { $0.saved.toggle() } }

    func setCollection(_ item: ClipItem, _ collection: Int64, member: Bool) {
        change(item.id) { if member { $0.collections.insert(collection) } else { $0.collections.remove(collection) } }
        // Row 6.16: a collection with a limit keeps only its newest members.
        if member, (history.collection(collection)?.limit ?? 0) > 0 { try? history.enforceCollectionLimits(); refresh() }
    }

    /// A new item typed by the user (history window › New Item), optionally saved and in a collection.
    @discardableResult
    func newItem(text: String, name: String?, saved: Bool, collection: Int64?) -> ClipItem? {
        var item = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(text.utf8))], application: Bundle.main.bundleIdentifier)
        item.customTitle = name?.isEmpty == false ? name : nil
        item.saved = saved
        if let collection { item.collections = [collection] }
        do { return try history.add(item) } catch { report(error); return nil }
    }

    func saveCollection(_ c: ClipCollection) -> ClipCollection? {
        do { return try history.saveCollection(c) } catch { report(error); return nil }
    }

    func deleteCollection(_ c: ClipCollection) {
        do { try history.deleteCollection(c.id) } catch { report(error) }
    }

    func appName(_ id: String?) -> String? { AppIcons.name(id) }
    func collectionName(_ id: Int64) -> String? { history.collections.first { $0.id == id }?.name }

    func togglePin(_ item: ClipItem) {
        do { try history.togglePin(item.id) } catch { report(error) }
    }

    func delete(_ item: ClipItem) { delete([item.id]) }

    func delete(_ ids: [Int64]) {
        guard !ids.isEmpty else { return }
        rememberDeleting(ids)
        do { try history.delete(ids) } catch { report(error) }
        fire(.deleted, count: ids.count)
    }

    func movePin(_ item: ClipItem, to index: Int) {
        do { try history.movePin(item.id, to: index) } catch { report(error) }
    }

    /// Saves the Edit item sheet: title, pin letter (nil = not pinned) and plain-text content (nil = unchanged).
    func edit(_ item: ClipItem, title: String, pin: String?, text: String?) {
        guard var it = history.item(item.id) else { return }
        rememberEditing(item.id)
        it = history.complete(it)
        it.customTitle = title.isEmpty || title == it.title ? nil : title
        if pin != it.pin {
            if let pin, let other = history.items.first(where: { $0.pin == pin && $0.id != it.id }) {
                var o = other; o.pin = nil
                try? history.update(o)
            }
            if it.pin == nil, pin != nil { it.pinOrder = (history.pinned.map(\.pinOrder).max() ?? 0) + 1 }
            it.pin = pin
        }
        var contentsChanged = false
        if let text, text != it.plainText {
            // Editing keeps plain text only (formatting is dropped), as the sheet says.
            it.contents = [ClipContent(type: ClipType.plainText, data: Data(text.utf8))]
            it.title = text
            it.savedFingerprint = it.computedFingerprint
            contentsChanged = true
        }
        do { try history.update(it, contents: contentsChanged) } catch { report(error) }
    }

    /// Clears the history. Asks first when the setting says so (the self-test answers "Clear").
    func clear(includingPinned: Bool, confirm: Bool = true) {
        if confirm && settings.askBeforeClear {
            let msg = includingPinned ? L("Clear the whole history, including pinned items?")
                                      : L("Clear the history? Pinned and saved items are kept.")
            var dontAsk = false
            let r = System.ask(msg, info: L("Undo (⌘Z) in the popup or the history window brings it back."), buttons: [L("Clear"), L("Cancel")],
                               suppression: L("Don't ask again")) { dontAsk = $0 }
            guard r == 0 else { return }
            if dontAsk { settings.askBeforeClear = false }
        }
        let gone = history.items.filter { includingPinned || !$0.isKept }.map(\.id)
        rememberDeleting(gone)
        do { try history.clear(includingPinned: includingPinned) } catch { report(error) }
        fire(.cleared, count: gone.count)
        if settings.clearSystemClipboardToo { clipboard.clear() }
    }

    /// Runs when the app quits.
    func willQuit() {
        fire(.quitting)
        if settings.clearOnQuit {
            try? history.clear(includingPinned: false)
            if settings.clearSystemClipboardToo { clipboard.clear() }
        }
    }

    // MARK: Maccy import

    func importFromMaccy(_ url: URL) -> Result<Int, Error> {
        do {
            let items = try MaccyImport.read(url)
            return .success(try MaccyImport.merge(items, into: history))
        } catch {
            return .failure(error)
        }
    }

    // MARK: Settings

    private func settingsChanged(from old: Settings) {
        // An organisation's values always win (row 13.24).
        if !managedForced.isEmpty, settings.applyingManaged(managedForced).0 != settings { applyManaged(); return }
        defaults.set(settings.encoded(), forKey: AppModel.settingsKey)
        history.settings = settings
        if settings.checkInterval != old.checkInterval, watcher != nil { startWatching() }
        if settings.theme != old.theme { Appearance.apply(settings.theme) }
        if settings.sortBy != old.sortBy || settings.pinPosition != old.pinPosition
            || settings.historyLimit != old.historyLimit || settings.sizeLimitMB != old.sizeLimitMB
            || settings.deleteAfterDays != old.deleteAfterDays || settings.kindRules != old.kindRules {
            // A lowered limit applies at once (and never touches pins).
            do { try history.trim() } catch { report(error) }
            refresh()
        }
        if settings.openShortcut != old.openShortcut { onShortcutsChange?() }
        if settings.markOwnWrites != old.markOwnWrites { clipboard.sourceMarker = settings.markOwnWrites ? AppModel.ownBundleID : nil }
        if settings.paused != old.paused || settings.showMenuIcon != old.showMenuIcon || settings.menuIcon != old.menuIcon
            || settings.showRecentCopyInMenuBar != old.showRecentCopyInMenuBar || settings.recentCopyLength != old.recentCopyLength
            || settings.keepHistory != old.keepHistory || settings.saveText != old.saveText
            || settings.saveImages != old.saveImages || settings.saveFiles != old.saveFiles || settings.dockIcon != old.dockIcon {
            notify()
        }
        for f in onSettingsChange { f(old, settings) }
    }

    func report(_ error: Error) {
        diagnostics.add("error: " + String(describing: error), at: clock(), always: true)
        notice = String(describing: error)
        NSLog("Grabwell Clipboard: %@", String(describing: error))
    }
}
