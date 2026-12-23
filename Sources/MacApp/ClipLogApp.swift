import AppKit
import ClipCore

// MARK: Recording the log

extension AppModel {
    /// Logs one clipboard change: who wrote it, what kind, and the chips (no content unless previews are on).
    func logChange(_ contents: [ClipContent], frontmost: String?, missed: Int) {
        guard settings.logEnabled else { return }
        let types = Set(contents.map(\.type))
        var flags = Set<LogEntry.Flag>()
        var app = frontmost
        if types.contains(ClipType.universalClipboard) { flags.insert(.remote); app = AppModel.iCloudSource }
        if let d = contents.first(where: { $0.type == ClipType.source })?.data, let named = String(data: d, encoding: .utf8), !named.isEmpty {
            if named != frontmost { flags.insert(.background) }
            app = named
        }
        let markers = CaptureRules.privateMarkers
        if types.contains(markers[0]) { flags.insert(.concealed) }
        if types.contains(markers[1]) { flags.insert(.transient) }
        if types.contains(markers[2]) { flags.insert(.auto) }
        if settings.trackKeys, !contents.isEmpty {
            flags.insert(lastCopyKeyAt.map { clock().timeIntervalSince($0) < 1.5 } == true ? .you : .programmatic)
        }
        let item = ClipItem(contents: contents, application: app)
        var secretKind: String?
        if !contents.isEmpty, let k = SecretDetector.classify(item, application: app, settings: settings, allowed: []) {
            flags.insert(.secret); secretKind = k.name
        }
        let text = item.plainText
        let hidden = flags.contains(.secret) || !flags.isDisjoint(with: [.concealed, .transient, .auto])
        let preview = settings.logPreviews && !hidden ? text.map { String($0.prefix(120)) } : nil
        let entry = LogEntry(at: clock(), app: app, kind: contents.isEmpty ? "empty" : item.category.rawValue,
                             length: text?.count ?? item.byteCount, hash: ClipLogBook.hash(contents), preview: preview,
                             flags: flags, missed: missed, secretKind: secretKind)
        save(logBook.record(entry))
    }

    /// Logs a ⌘V press (with key tracking on).
    func logPaste(app: String?) {
        guard settings.logEnabled, settings.trackKeys else { return }
        let contents = clipboard.read()
        let item = ClipItem(contents: contents)
        save(logBook.record(LogEntry(at: clock(), app: app, kind: contents.isEmpty ? "empty" : item.category.rawValue,
                                     length: item.plainText?.count ?? item.byteCount, hash: ClipLogBook.hash(contents), flags: [.paste])))
    }

    /// An app opened the clipboard: it's listed under the newest change if that was moments ago.
    func noteReader(_ app: String) {
        guard settings.logEnabled, let e = logBook.noteReader(app, at: clock()) else { return }
        save(e)
    }

    private func save(_ e: LogEntry) {
        try? history.store.insertLog(e)
        if e.id % 200 == 0 { try? history.store.trimLog() }
        bumpLog()
    }

    func clearLog() {
        logBook.clear()
        try? history.store.clearLog()
        bumpLog()
    }
}

// MARK: ⌘C / ⌘X / ⌘V (row 11.3)

/// Watches for ⌘C, ⌘X and ⌘V in other apps while "Track ⌘C, ⌘X and ⌘V" is on (needs Accessibility).
final class KeyWatch {
    private var monitor: Any?
    private unowned let model: AppModel
    init(model: AppModel) { self.model = model }

    func update() {
        let want = model.settings.trackKeys && System.accessibilityGranted && !System.selfTest
        if want, monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) }
        } else if !want, let m = monitor {
            NSEvent.removeMonitor(m); monitor = nil
        }
    }

    func key(_ e: NSEvent) {
        guard e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "c", "x": model.lastCopyKeyAt = model.clock()
        case "v": model.logPaste(app: AppModel.frontmostBundleID())
        default: break
        }
    }
}

// MARK: The pasteboard service's log (row 11.6)

/// Reads the system log of the pasteboard service while switched on, and lists the apps that open the clipboard
/// right after a change (they may have read it). macOS logs connections, not reads, so this is a best guess.
final class ServiceLogWatcher {
    private var process: Process?
    private unowned let model: AppModel
    private var buffer = Data()
    init(model: AppModel) { self.model = model }

    func update() {
        let want = model.settings.watchServiceLog && model.settings.logEnabled && !System.selfTest
        if want, process == nil { start() } else if !want { stop() }
    }

    private func start() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["stream", "--style", "compact", "--predicate", #"process == "pboard" AND eventMessage CONTAINS "activating connection""#]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            DispatchQueue.main.async { self?.read(d) }
        }
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.process = nil } }
        do { try p.run(); process = p } catch { process = nil }
    }

    func stop() {
        process?.terminate()
        process = nil
    }

    private func read(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[..<nl], as: UTF8.self)
            buffer.removeSubrange(...nl)
            if let pid = Self.peerPID(line), let app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
               app != Bundle.main.bundleIdentifier {
                model.noteReader(app)
            }
        }
    }

    /// The process id in "…name=com.apple.pasteboard.1.peer[12345]…".
    static func peerPID(_ line: String) -> pid_t? {
        guard let r = line.range(of: #"peer\[(\d+)\]"#, options: .regularExpression) else { return nil }
        return pid_t(line[r].dropFirst(5).dropLast())
    }
}

// MARK: Shell history files (rows 11.4, 11.5)

/// Reads, scrubs and hooks shell history in a home folder (the user's, or a scratch one in the self-test).
final class ShellFiles {
    let home: URL
    private let fm = FileManager.default
    init(home: URL) { self.home = home }

    struct FileReport: Identifiable {
        var id: String { path }
        let path: String
        let findings: [ShellHistory.Finding]
    }

    var existing: [String] { ShellHistory.knownFiles.filter { fm.fileExists(atPath: home.appendingPathComponent($0).path) } }

    func read(_ rel: String) -> String? {
        let url = home.appendingPathComponent(rel)
        guard let d = try? Data(contentsOf: url) else { return nil }
        // zsh writes some bytes "metafied"; reading as Latin-1 keeps every line intact when it isn't UTF-8.
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1)
    }

    func scan(options: SecretDetector.Options) -> [FileReport] {
        existing.map { rel in FileReport(path: rel, findings: read(rel).map { ShellHistory.scan($0, options: options) } ?? []) }
    }

    /// Removes secret-looking lines, keeping a backup next to each changed file. Returns how many lines went.
    @discardableResult
    func scrub(_ rels: [String], options: SecretDetector.Options, now: Date = Date()) -> Int {
        var total = 0
        let stamp = now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "-")
        for rel in rels {
            guard let text = read(rel) else { continue }
            let (clean, n) = ShellHistory.scrub(text, options: options)
            guard n > 0 else { continue }
            let url = home.appendingPathComponent(rel)
            let backup = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".grabwell-backup-" + stamp)
            do {
                try fm.copyItem(at: url, to: backup)
                try Data(clean.utf8).write(to: url, options: .atomic)
                total += n
            } catch { continue }
        }
        return total
    }

    func modificationDates() -> [String: Date] {
        Dictionary(uniqueKeysWithValues: existing.compactMap { rel in
            (try? fm.attributesOfItem(atPath: home.appendingPathComponent(rel).path)[.modificationDate] as? Date).map { (rel, $0) }
        })
    }

    // Hooks

    func isInstalled(_ shell: ShellHistory.Shell) -> Bool {
        ShellHistory.isInstalled(in: (try? String(contentsOf: home.appendingPathComponent(shell.rcFile), encoding: .utf8)) ?? "")
    }

    func install(_ shell: ShellHistory.Shell) throws {
        let hook = home.appendingPathComponent(shell.hookFile)
        try fm.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(ShellHistory.hook(shell).utf8).write(to: hook, options: .atomic)
        let rc = home.appendingPathComponent(shell.rcFile)
        try fm.createDirectory(at: rc.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = (try? String(contentsOf: rc, encoding: .utf8)) ?? ""
        try Data(ShellHistory.installing(shell, into: old, hookPath: hook.path).utf8).write(to: rc, options: .atomic)
    }

    func uninstall(_ shell: ShellHistory.Shell) throws {
        let rc = home.appendingPathComponent(shell.rcFile)
        if let old = try? String(contentsOf: rc, encoding: .utf8), ShellHistory.isInstalled(in: old) {
            try Data(ShellHistory.removing(from: old).utf8).write(to: rc, options: .atomic)
        }
        try? fm.removeItem(at: home.appendingPathComponent(shell.hookFile))
    }
}

/// The Shell tab's state and the watch timer (every 60 s while "Watch shell history" is on).
@Observable
final class ShellState {
    var reports: [ShellFiles.FileReport] = []
    var scannedAt: Date?
    var message: String?
    @ObservationIgnored let files: ShellFiles
    @ObservationIgnored let model: AppModel
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var seen: [String: Date] = [:]
    @ObservationIgnored private var notified = 0

    init(model: AppModel, home: URL) {
        self.model = model
        files = ShellFiles(home: home)
    }

    var total: Int { reports.reduce(0) { $0 + $1.findings.count } }

    func scan() {
        reports = files.scan(options: model.settings.secretOptions)
        scannedAt = Date()
        seen = files.modificationDates()
    }

    func scrubAll() -> Int {
        let n = files.scrub(reports.filter { !$0.findings.isEmpty }.map(\.path), options: model.settings.secretOptions)
        message = String(format: L("Removed %d commands. A backup of each file is next to it (ending in .grabwell-backup-…)."), n)
        scan()
        return n
    }

    func updateWatch() {
        timer?.invalidate(); timer = nil
        guard model.settings.shellWatch, !System.selfTest else { return }
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Re-scans files that changed; scrubs them when auto-scrub is on, else says how many were found.
    func check() {
        let now = files.modificationDates()
        guard now != seen else { return }
        scan()
        guard total > 0 else { notified = 0; return }
        if model.settings.shellAutoScrub {
            let n = scrubAll()
            if n > 0 { System.notify(title: L("Shell history scrubbed"), body: String(format: L("%d secret-looking commands removed; backups kept."), n)) }
        } else if total > notified {
            notified = total
            System.notify(title: L("Secrets in shell history"), body: String(format: L("%d secret-looking commands. Open the clipboard log's Shell tab to remove them."), total))
        }
    }
}
