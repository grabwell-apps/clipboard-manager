import Foundation

// MARK: Custom actions and their log (rows 18.3, 18.4, 8.26)

public struct CustomAction: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// A shell command run with zsh; the text comes in on standard input, the result is what it prints.
        case shell
        /// A shortcut from the Shortcuts app, run by name; the text is its input, its output the result.
        case shortcut
        /// One of the built-in text tools.
        case transform
        /// One of the user's filters (M14); `command` holds the filter's id.
        case filter
    }

    /// Where the result goes.
    public enum Output: String, Codable, CaseIterable, Sendable {
        /// A new history item (and the clipboard).
        case newItem
        /// The item it ran on takes the result; on a selection, the result is pasted over it.
        case replace
        /// Only the clipboard.
        case clipboard
        /// Pasted into the app in front.
        case paste
        /// Nothing (the command does its own thing).
        case nothing
    }

    public var id = UUID()
    public var name = ""
    public var kind: Kind = .shell
    /// The shell command, the shortcut's name, or the text tool's id.
    public var command = ""
    public var output: Output = .newItem
    /// Seconds before a command is stopped.
    public var timeout = 10.0

    public init(name: String = "", kind: Kind = .shell, command: String = "", output: Output = .newItem) {
        self.name = name; self.kind = kind; self.command = command; self.output = output
    }
}

public enum ActionError: Error, Equatable, Sendable {
    case empty, timedOut, failed(Int32, String), cannotStart(String), noText

    public var message: String {
        switch self {
        case .empty: return "The action has no command."
        case .timedOut: return "Stopped: it took too long."
        case .failed(let code, let err): return "Exit code \(code)" + (err.isEmpty ? "" : ": " + err)
        case .cannotStart(let why): return "Couldn't start: " + why
        case .noText: return "There's no text to work on."
        }
    }
}

public enum ActionRunner {
    /// Runs the action on `input` and returns its result. Blocks until done: call it off the main thread.
    public static func run(_ action: CustomAction, input: String, filters: [TextFilter] = []) -> Result<String, ActionError> {
        let cmd = action.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return .failure(.empty) }
        switch action.kind {
        case .transform:
            guard let t = TextTransform(rawValue: cmd) else { return .failure(.empty) }
            return t.apply(input).map { .success($0) } ?? .failure(.failed(1, ""))
        case .filter:
            guard let f = filters.first(where: { $0.id.uuidString == cmd }) else { return .failure(.cannotStart("the filter no longer exists")) }
            switch f.run(input) {
            case .success(let s): return .success(s)
            case .failure(let e): return .failure(.failed(1, "step \(e.step + 1): " + e.message))
            }
        case .shell:
            return process("/bin/zsh", ["-c", straightened(cmd)], input: input, timeout: action.timeout)
        case .shortcut:
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-action-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let inFile = dir.appendingPathComponent("input.txt"), outFile = dir.appendingPathComponent("output.txt")
            try? Data(input.utf8).write(to: inFile)
            switch process("/usr/bin/shortcuts", ["run", cmd, "-i", inFile.path, "-o", outFile.path], input: "", timeout: action.timeout) {
            case .failure(let e): return .failure(e)
            case .success: return .success((try? String(contentsOf: outFile, encoding: .utf8)) ?? "")
            }
        }
    }

    /// The editor may have turned typed quotes and dashes into typographic ones; a shell needs the plain ones.
    public static func straightened(_ cmd: String) -> String {
        var s = cmd
        for (a, b) in [("\u{2018}", "'"), ("\u{2019}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2014}", "--"), ("\u{2013}", "-")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        return s
    }

    /// Runs a program with the text on standard input; its standard output is the result.
    public static func process(_ path: String, _ args: [String], input: String, timeout: TimeInterval,
                               environment: [String: String] = [:]) -> Result<String, ActionError> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if !environment.isEmpty { p.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 } }
        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = errPipe
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return .failure(.cannotStart(error.localizedDescription)) }
        // Output is read while the program runs, so a long result can't fill the pipe and stall it.
        var out = Data(), err = Data()
        let reading = DispatchGroup()
        reading.enter()
        DispatchQueue.global().async { out = outPipe.fileHandleForReading.readDataToEndOfFile(); reading.leave() }
        reading.enter()
        DispatchQueue.global().async { err = errPipe.fileHandleForReading.readDataToEndOfFile(); reading.leave() }
        inPipe.fileHandleForWriting.write(Data(input.utf8))
        try? inPipe.fileHandleForWriting.close()
        if done.wait(timeout: .now() + max(0.5, timeout)) == .timedOut {
            p.terminate()
            _ = reading.wait(timeout: .now() + 1)
            return .failure(.timedOut)
        }
        reading.wait()
        let text = String(decoding: out, as: UTF8.self)
        guard p.terminationStatus == 0 else {
            return .failure(.failed(p.terminationStatus, String(decoding: err, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        // One trailing line break (as `echo` adds) is dropped.
        return .success(text.hasSuffix("\n") ? String(text.dropLast()) : text)
    }
}

/// What rules and actions did, newest first (row 18.4). Kept until the app quits.
public struct ActionLogEntry: Identifiable, Hashable, Sendable {
    public enum Source: String, Sendable { case rule, action, hook, commandLine, ai }
    public let id = UUID()
    public let date: Date
    public let source: Source
    public let name: String
    public let ok: Bool
    public let message: String
    public init(date: Date, source: Source, name: String, ok: Bool, message: String) {
        self.date = date; self.source = source; self.name = name; self.ok = ok; self.message = message
    }
}

public struct ActionLog: Sendable {
    public private(set) var entries: [ActionLogEntry] = []
    public static let limit = 300
    public init() {}
    public mutating func add(_ e: ActionLogEntry) {
        entries.insert(e, at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }
    public mutating func clear() { entries = [] }
}
