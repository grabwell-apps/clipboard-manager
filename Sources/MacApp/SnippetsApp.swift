import AppKit
import Carbon.HIToolbox
import ClipCore
import Observation
import SwiftUI

// MARK: The snippets file (rows 17.1, 17.4, 17.6, 15.26)

/// The snippet library, kept in one plain JSON file. The file can be moved to a shared folder (Dropbox, iCloud
/// Drive …); while "watch" is on, edits made elsewhere are picked up. Dated backups are made every few days.
@Observable
final class SnippetStore {
    private(set) var library = SnippetLibrary()
    /// The last thing worth saying in the Snippets window (reloaded, imported, restored …).
    var notice: String?
    /// The app that switched on secure input (typing hidden from other apps), while it is on.
    var secureInputApp: String?
    /// Moves on with every change, so lists refresh.
    private(set) var version = 0

    @ObservationIgnored private let model: AppModel
    /// The app's own folder (Application Support, or a scratch folder in the self-test).
    @ObservationIgnored let homeFolder: URL
    @ObservationIgnored private var undoStack: [SnippetLibrary] = []
    @ObservationIgnored private var lastWritten: Data?
    @ObservationIgnored private var watchTimer: Timer?
    @ObservationIgnored private var cachedItems: (version: Int, items: [ClipItem], ids: [Int64: UUID])?
    /// Called after every change (the expander reloads its keywords, the popup its tabs).
    @ObservationIgnored var onChange: [() -> Void] = []

    init(model: AppModel, homeFolder: URL) {
        self.model = model
        self.homeFolder = homeFolder
    }

    var folderURL: URL {
        let custom = model.settings.snippetsFolder
        return custom.isEmpty ? homeFolder : URL(fileURLWithPath: custom, isDirectory: true)
    }
    var fileURL: URL {
        folderURL.appendingPathComponent(model.settings.snippetsFolder.isEmpty ? "Snippets.json" : "Grabwell Snippets.json")
    }
    var backupsURL: URL { homeFolder.appendingPathComponent("Snippet Backups", isDirectory: true) }

    // MARK: Load and save

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { library = SnippetLibrary(); changed(save: false); return }
        if let lib = try? SnippetLibrary.decode(data) {
            library = lib
            lastWritten = data
        } else {
            notice = L("The snippets file couldn't be read; it was left as it is.")
        }
        changed(save: false)
    }

    private func save() {
        let data = library.encoded()
        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            lastWritten = data
        } catch {
            notice = String(format: L("The snippets couldn't be saved: %@"), error.localizedDescription)
        }
    }

    private func changed(save: Bool) {
        version += 1
        if save { self.save() }
        for f in onChange { f() }
    }

    /// Changes the library and saves it. Undoable changes can be taken back with Undo (⌘Z).
    func edit(undoable: Bool = false, _ body: (inout SnippetLibrary) -> Void) {
        var lib = library
        body(&lib)
        guard lib != library else { return }
        if undoable { undoStack.append(library); if undoStack.count > 20 { undoStack.removeFirst() } }
        library = lib
        changed(save: true)
    }

    var canUndo: Bool { !undoStack.isEmpty }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        library = last
        changed(save: true)
        notice = L("Undone.")
    }

    // MARK: Moving the file and watching it (row 17.6)

    /// Points the library at another folder. When that folder already has a snippets file, `useExisting`
    /// decides whether it's used (the current snippets are backed up first) or replaced by the current ones.
    func move(to folder: URL, useExisting: Bool) {
        backupNow(reason: "move")
        let old = library
        model.settings.snippetsFolder = folder.path
        if useExisting, FileManager.default.fileExists(atPath: fileURL.path) {
            load()
        } else {
            library = old
            changed(save: true)
        }
    }

    func useAppFolder() {
        let old = library
        model.settings.snippetsFolder = ""
        if FileManager.default.fileExists(atPath: fileURL.path) { load() } else { library = old; changed(save: true) }
    }

    /// Every 3 s while watching: a file changed by someone else is read again.
    func updateWatch() {
        let want = model.settings.watchSnippetsFile && !System.selfTest
        if want, watchTimer == nil {
            let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.checkFile() }
            RunLoop.main.add(t, forMode: .common)
            watchTimer = t
        } else if !want {
            watchTimer?.invalidate(); watchTimer = nil
        }
    }

    /// Reads the file again when its contents differ from what we last wrote or read.
    func checkFile() {
        guard let data = try? Data(contentsOf: fileURL), data != lastWritten,
              let lib = try? SnippetLibrary.decode(data) else { return }
        lastWritten = data
        guard lib != library else { return }
        undoStack.append(library)
        library = lib
        changed(save: false)
        notice = L("The snippets were updated from the file.")
        System.notify(title: L("Snippets updated"), body: L("The snippets file was changed outside Grabwell Clipboard; the new version is in use."))
    }

    // MARK: Backups (rows 17.6, 15.26)

    struct Backup: Identifiable { let url: URL; let date: Date; var id: URL { url } }

    func backups() -> [Backup] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: backupsURL, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.filter { $0.pathExtension == "json" }.map { u in
            Backup(url: u, date: (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }.sorted { $0.date > $1.date }
    }

    /// A dated copy of the library, keeping the newest N.
    @discardableResult
    func backupNow(reason: String = "", now: Date = Date()) -> URL? {
        guard !library.snippets.isEmpty || !library.folders.isEmpty else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
        let url = backupsURL.appendingPathComponent("Snippets \(f.string(from: now)).json")
        do {
            try FileManager.default.createDirectory(at: backupsURL, withIntermediateDirectories: true)
            try library.encoded().write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        } catch { return nil }
        let keep = max(1, model.settings.snippetBackupsKept)
        for old in backups().dropFirst(keep) { try? FileManager.default.removeItem(at: old.url) }
        return url
    }

    /// At launch and once a day: a backup when the newest one is older than the chosen number of days.
    func backupIfDue(now: Date = Date()) {
        let days = model.settings.snippetBackupDays
        guard days > 0 else { return }
        if let newest = backups().first, now.timeIntervalSince(newest.date) < Double(days) * 86400 { return }
        backupNow(now: now)
    }

    /// Puts a backup back; the current snippets are backed up first.
    func restore(_ b: Backup) {
        guard let data = try? Data(contentsOf: b.url), let lib = try? SnippetLibrary.decode(data) else {
            notice = L("That backup couldn't be read."); return
        }
        backupNow(reason: "restore")
        edit(undoable: true) { $0 = lib }
        notice = String(format: L("Restored the snippets from %@."), DateFormatter.localizedString(from: b.date, dateStyle: .medium, timeStyle: .short))
    }

    // MARK: Import (row 17.5)

    /// Reads a file of snippets from another app (or our own export) and adds what's new.
    func importFile(_ url: URL) {
        let result: SnippetImport
        do {
            if url.pathExtension.lowercased() == "alfredsnippets" {
                result = try alfred(url)
            } else {
                result = try SnippetImport.read(Data(contentsOf: url), fileName: url.lastPathComponent)
            }
        } catch {
            notice = String(format: L("%@ couldn't be read as snippets."), url.lastPathComponent); return
        }
        var r: (added: Int, skipped: Int, keywordsDropped: Int) = (0, 0, 0)
        edit(undoable: true) { r = $0.add(result) }
        if r.added == 0 { notice = L("No new snippets to import."); return }
        var parts = [String(format: L("Imported %d snippets."), r.added)]
        if r.skipped > 0 { parts.append(String(format: L("%d already here were skipped."), r.skipped)) }
        if r.keywordsDropped > 0 { parts.append(String(format: L("%d came in without their keyword, which is already in use."), r.keywordsDropped)) }
        notice = parts.joined(separator: " ")
    }

    /// An Alfred collection file is a zip archive; it's unpacked into a scratch folder with macOS's own ditto.
    private func alfred(_ url: URL) throws -> SnippetImport {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-alfred-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", url.path, tmp.path]
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw SnippetImport.Failure.unreadable }
        var files: [(String, Data)] = []
        if let e = FileManager.default.enumerator(at: tmp, includingPropertiesForKeys: nil) {
            for case let u as URL in e where !u.hasDirectoryPath {
                if let d = try? Data(contentsOf: u) { files.append((u.lastPathComponent, d)) }
            }
        }
        let r = SnippetImport.fromAlfredFolder(files, collection: url.deletingPathExtension().lastPathComponent)
        if r.count == 0 { throw SnippetImport.Failure.unreadable }
        return r
    }

    // MARK: As popup rows

    /// The snippets in use, as list rows (negative ids) for the popup's Snippets tab and search.
    var items: [ClipItem] { cache().items }

    func snippet(forItem id: Int64) -> Snippet? {
        guard id < 0, let uuid = cache().ids[id] else { return nil }
        return library.snippets.first { $0.id == uuid }
    }

    private func cache() -> (items: [ClipItem], ids: [Int64: UUID]) {
        if let c = cachedItems, c.version == version { return (c.items, c.ids) }
        var items: [ClipItem] = []
        var ids: [Int64: UUID] = [:]
        let app = Bundle.main.bundleIdentifier
        for (i, s) in library.list(in: nil, sort: .name).filter(library.isActive).enumerated() {
            let id = Int64(-(i + 1))
            let kw = library.fullKeyword(s)
            var item = ClipItem(id: id, contents: [ClipContent(type: ClipType.plainText, data: Data(s.text.utf8))],
                                customTitle: kw.isEmpty ? s.title : "\(s.title)  ·  \(kw)", application: app,
                                firstCopiedAt: s.created)
            item.category = .text
            items.append(item)
            ids[id] = s.id
        }
        cachedItems = (version, items, ids)
        return (items, ids)
    }
}

// MARK: Pasting a snippet (rows 17.2, 3.19, 15.20)

/// Fills in a snippet's placeholders (asking for values first when it has {ask …}), puts it on the clipboard,
/// pastes it, places the cursor, and puts back what the clipboard held before.
final class SnippetPaster {
    private unowned let model: AppModel
    private unowned let store: SnippetStore
    /// Shows the small form for {ask …} values; nil answers mean Cancel. The self-test replaces it.
    var ask: (_ title: String, _ asks: [Placeholders.Ask], _ done: @escaping ([String: String]?) -> Void) -> Void = { _, _, done in done(nil) }
    /// True while we send keys ourselves, so the expander ignores them.
    private(set) var injecting = false

    init(model: AppModel, store: SnippetStore) { self.model = model; self.store = store }

    /// Gaps between the steps of an expansion, by the "speed" setting.
    var gap: TimeInterval { System.selfTest ? 0 : [0.02, 0.06, 0.18][min(2, max(0, model.settings.expansionSpeed))] }

    func context(answers: [String: String]) -> Placeholders.Context {
        let items = model.items
        let pb = model.clipboard
        return Placeholders.Context(
            clipboard: { n in n == 1 ? (pb.pasteboard.string(forType: .string) ?? items.first?.plainText) : (n - 1 < items.count ? items[n - 1].plainText : nil) },
            snippet: { [store] in store.library.snippet(named: $0) },
            selection: { System.selectedText() },
            answers: answers)
    }

    /// The text a snippet gives right now (for the editor's Test button and for pasting).
    func fill(_ s: Snippet, answers: [String: String] = [:]) -> Placeholders.Result {
        s.ignorePlaceholders ? .init(text: s.text, cursorFromEnd: nil) : Placeholders.expand(s.text, context(answers: answers))
    }

    /// Uses a snippet: asks for values if needed, then copies it (and pastes it when `paste`). `erase` keys are
    /// deleted first (a typed keyword), and `delimiter` is typed after it (the space that ended the keyword).
    func use(_ s: Snippet, paste: Bool, erase: Int = 0, delimiter: String? = nil, pressPaste: @escaping () -> Void = { System.pressPaste() }) {
        let asks = s.ignorePlaceholders ? [] : Placeholders.asks(s.text)
        guard !asks.isEmpty else { run(s, answers: [:], paste: paste, erase: erase, delimiter: delimiter, pressPaste: pressPaste); return }
        let front = NSWorkspace.shared.frontmostApplication
        ask(s.title, asks) { [weak self] answers in
            guard let self, let answers else { return }
            if !System.selfTest, let front, front != NSRunningApplication.current { front.activate() }
            let go = { self.run(s, answers: answers, paste: paste, erase: erase, delimiter: delimiter, pressPaste: pressPaste) }
            if System.selfTest { go() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: go) }
        }
    }

    private func run(_ s: Snippet, answers: [String: String], paste: Bool, erase: Int, delimiter: String?, pressPaste: @escaping () -> Void) {
        let result = fill(s, answers: answers)
        let snapshot = paste && model.settings.restoreAfterSnippet ? model.clipboard.read() : nil
        let steps: [() -> Void] = [
            { [self] in injecting = true; if erase > 0 { System.pressKey(51, times: erase) } },
            { [model] in model.clipboard.write(text: result.text) },
            { [model] in
                if paste {
                    if System.accessibilityGranted { pressPaste() } else {
                        model.notice = String(format: L("Copied. Allow %@ in System Settings › Privacy & Security to paste automatically, or press ⌘V."), PastePermission.name)
                    }
                }
            },
            { if paste, let d = delimiter {
                switch d { case "\r", "\n": System.pressKey(36, times: 1); case "\t": System.pressKey(48, times: 1); default: System.type(d) }
            } },
            { if paste, let back = result.cursorFromEnd, back > 0 { System.pressKey(123, times: back + (delimiter?.count ?? 0)) } },
            { [self] in
                injecting = false
                if paste, model.settings.soundOnPaste { System.play("Pop") }
                if let snapshot { model.restoreClipboard(snapshot, after: min(0.9, max(0.1, model.settings.restoreDelay))) }
            },
        ]
        if System.selfTest { steps.forEach { $0() }; return }
        for (i, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * max(gap, 0.03) + (i >= 2 ? 0.05 : 0), execute: step)
        }
    }
}

extension AppModel {
    /// Puts back what the clipboard held before a paste, unless something else was copied meanwhile (rows 3.19,
    /// 15.20). Writing it doesn't add a history item.
    func restoreClipboard(_ contents: [ClipContent], after delay: TimeInterval) {
        let mark = clipboard.pasteboard.changeCount
        let put = { [weak self] in
            guard let self, self.clipboard.pasteboard.changeCount == mark else { return }
            if contents.isEmpty { self.clipboard.clear() }
            else { self.clipboard.write(ClipItem(contents: contents), withoutFormatting: false, concealed: false) }
        }
        if System.selfTest { put(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: put)
    }
}

// MARK: Typing a keyword (rows 17.3, 15.32)

/// Watches typing in other apps (with Accessibility) and replaces a snippet's keyword by the snippet.
final class Expander {
    private unowned let model: AppModel
    private unowned let store: SnippetStore
    private unowned let paster: SnippetPaster
    private(set) var matcher = ExpansionMatcher()
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var secureTimer: Timer?
    private var lastApp: String?

    init(model: AppModel, store: SnippetStore, paster: SnippetPaster) {
        self.model = model; self.store = store; self.paster = paster
    }

    var wanted: Bool { model.settings.expansionEnabled && System.accessibilityGranted }

    /// Starts or stops watching to match the settings, and reloads the keywords.
    func update() {
        let s = model.settings
        matcher.mode = s.expansionMode; matcher.keepDelimiter = s.keepDelimiter; matcher.insideWords = s.expandInsideWords
        matcher.load(store.library)
        let on = wanted && !System.selfTest
        if on, keyMonitor == nil {
            keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) }
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.matcher.reset() }
            let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.checkSecureInput() }
            RunLoop.main.add(t, forMode: .common)
            secureTimer = t
            checkSecureInput()
        } else if !on, let k = keyMonitor {
            NSEvent.removeMonitor(k); keyMonitor = nil
            if let m = mouseMonitor { NSEvent.removeMonitor(m) }; mouseMonitor = nil
            secureTimer?.invalidate(); secureTimer = nil
            store.secureInputApp = nil
        }
    }

    private func key(_ e: NSEvent) {
        guard !paster.injecting else { return }
        let app = AppModel.frontmostBundleID()
        if app != lastApp { matcher.reset(); lastApp = app }
        if let app, model.settings.expansionExcludedApps.contains(app) { return }
        let mods = e.modifierFlags.intersection([.command, .control])
        let navigation: Set<UInt16> = [123, 124, 125, 126, 53, 115, 116, 119, 121, 117]
        if !mods.isEmpty || navigation.contains(e.keyCode) { matcher.reset(); return }
        if e.keyCode == 51 { matcher.backspace(); return }
        guard let chars = e.characters, !chars.isEmpty else { return }
        typed(chars)
    }

    /// Feeds typed text (the self-test calls this directly).
    func typed(_ chars: String) {
        guard let m = matcher.type(chars), let s = store.library.snippets.first(where: { $0.id == m.snippetID }) else { return }
        if model.settings.expansionSound { System.play("Tink") }
        paster.use(s, paste: true, erase: m.deleteCount, delimiter: m.delimiter)
    }

    /// Secure input (password fields, some terminals) hides typing from every other app, so keywords can't be
    /// seen; the Snippets settings name the app that turned it on.
    func checkSecureInput() {
        guard IsSecureEventInputEnabled() else { store.secureInputApp = nil; return }
        guard store.secureInputApp == nil else { return }
        store.secureInputApp = Self.secureInputOwner() ?? L("Another app")
    }

    /// The app holding secure input, from the I/O registry's console-user record.
    static func secureInputOwner() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        p.arguments = ["-l", "-w", "0", "-d", "1"]
        let out = Pipe()
        p.standardOutput = out
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard let r = text.range(of: #"kCGSSessionSecureInputPID"=(\d+)"#, options: .regularExpression),
              let pid = Int32(text[r].split(separator: "=").last ?? "") else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.localizedName
    }
}

extension System {
    /// Presses one key (by key code) a number of times in the app in front.
    static func pressKey(_ code: CGKeyCode, times: Int) {
        if selfTest { return record("key \(code) ×\(times)") }
        let src = CGEventSource(stateID: .combinedSessionState)
        for _ in 0..<times {
            CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)?.post(tap: .cgSessionEventTap)
            CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)?.post(tap: .cgSessionEventTap)
        }
    }

    /// Types text as keystrokes in the app in front.
    static func type(_ text: String) {
        if selfTest { return record("type \(text)") }
        let src = CGEventSource(stateID: .combinedSessionState)
        for unit in text.utf16 {
            var u = unit
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &u)
                e?.post(tap: .cgSessionEventTap)
            }
        }
    }

    /// The selected text in the app in front, read through Accessibility (nil when there is none or no access).
    static func selectedText() -> String? {
        if selfTest { return "selected words" }
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let el = focused else { return nil }
        var sel: AnyObject?
        guard AXUIElementCopyAttributeValue(el as! AXUIElement, kAXSelectedTextAttribute as CFString, &sel) == .success else { return nil }
        return sel as? String
    }
}

// MARK: The form for {ask …} values

struct AskFormView: View {
    let title: String
    let asks: [Placeholders.Ask]
    let done: ([String: String]?) -> Void
    @State private var values: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Form {
                ForEach(asks, id: \.self) { a in
                    if a.choices.isEmpty {
                        TextField(a.label, text: binding(a.label))
                    } else {
                        Picker(a.label, selection: binding(a.label)) {
                            ForEach(a.choices, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { done(nil) }.keyboardShortcut(.cancelAction)
                Button(L("Paste")) { done(values) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 360, idealWidth: 380)
        .onAppear { for a in asks where !a.choices.isEmpty { values[a.label] = a.choices[0] } }
    }

    func binding(_ k: String) -> Binding<String> { Binding(get: { values[k] ?? "" }, set: { values[k] = $0 }) }
}

// MARK: The paste permission (macOS 27.3 moves it)

/// Pasting into other apps is allowed under Accessibility up to macOS 27.2; from 27.3 macOS lists it under
/// "System & App Protection Override" instead (Privacy & Security). Every message names the right one.
/// Not yet tested on 27.3 (this Mac runs 27.2).
enum PastePermission {
    static func paneName(major: Int, minor: Int) -> String {
        (major, minor) >= (27, 3) ? L("System & App Protection Override") : L("Accessibility")
    }

    static var name: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return paneName(major: v.majorVersion, minor: v.minorVersion)
    }

    static var isNewPane: Bool { name != L("Accessibility") }

    /// Asks macOS for the permission and opens the place to switch it on.
    static func ask() {
        System.requestAccessibility()
        if isNewPane { System.open(.privacy) } else { System.open(.accessibility) }
    }
}
