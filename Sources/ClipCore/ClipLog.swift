import Foundation

/// One clipboard change in the clipboard log (M7, row 11.1). Holds no content unless the user chose to keep a
/// short preview, and never for a secret.
public struct LogEntry: Identifiable, Equatable, Sendable {
    public enum Flag: String, CaseIterable, Sendable {
        case you, programmatic, missed, burst, background, restore, remote, concealed, transient, auto, secret, cleared, paste
        public var title: String {
            switch self {
            case .you: return "YOU"
            case .programmatic: return "PROGRAMMATIC"
            case .missed: return "MISSED"
            case .burst: return "BURST"
            case .background: return "BACKGROUND"
            case .restore: return "RESTORE"
            case .remote: return "REMOTE"
            case .concealed: return "CONCEALED"
            case .transient: return "TRANSIENT"
            case .auto: return "AUTO"
            case .secret: return "SECRET"
            case .cleared: return "CLEARED"
            case .paste: return "⌘V"
            }
        }
    }

    public var id: Int64
    public var at: Date
    /// The app that wrote the change (or pasted, for a ⌘V row), as a bundle id.
    public var app: String?
    /// What it was: a Category raw value, or "empty".
    public var kind: String
    public var length: Int
    /// A short hash of the content (to spot a copy put back later); never the content.
    public var hash: String
    public var preview: String?
    public var flags: Set<Flag>
    /// How many changes happened between two checks and were missed (for MISSED #n).
    public var missed: Int
    /// Apps that opened the clipboard soon after this change (they may have read it).
    public var readers: [String]
    /// For RESTORE: when the same content was first seen.
    public var restoredFrom: Date?
    /// For SECRET: the kind of secret.
    public var secretKind: String?

    public init(id: Int64 = 0, at: Date, app: String?, kind: String, length: Int, hash: String, preview: String? = nil,
                flags: Set<Flag> = [], missed: Int = 0, readers: [String] = [], restoredFrom: Date? = nil, secretKind: String? = nil) {
        self.id = id; self.at = at; self.app = app; self.kind = kind; self.length = length; self.hash = hash; self.preview = preview
        self.flags = flags; self.missed = missed; self.readers = readers; self.restoredFrom = restoredFrom; self.secretKind = secretKind
    }

    public var chips: [String] {
        Flag.allCases.filter { flags.contains($0) }.map { $0 == .missed ? "MISSED #\(missed)" : $0.title }
    }
}

/// Keeps the log in memory (newest first, at most `limit`) and works out the chips that depend on earlier rows.
public final class ClipLogBook {
    public static let limit = 5000
    /// Three or more changes within this many seconds are a burst.
    public static let burstWindow: TimeInterval = 2
    public private(set) var entries: [LogEntry] = []
    private var nextID: Int64 = 1
    private var firstSeen: [String: Date] = [:]

    public init(entries: [LogEntry] = []) {
        self.entries = entries
        nextID = (entries.map(\.id).max() ?? 0) + 1
        for e in entries.reversed() where e.kind != "empty" && firstSeen[e.hash] == nil { firstSeen[e.hash] = e.at }
    }

    /// Adds a change and returns it with its chips filled in (and marks earlier rows of a burst).
    @discardableResult
    public func record(_ e: LogEntry) -> LogEntry {
        var e = e
        e.id = nextID; nextID += 1
        if e.missed > 0 { e.flags.insert(.missed) }
        if e.kind == "empty" { e.flags.insert(.cleared) }
        if !e.flags.contains(.paste), e.kind != "empty" {
            // RESTORE: the same content as an earlier change, but not the one just before.
            if let first = firstSeen[e.hash], let prev = entries.first(where: { !$0.flags.contains(.paste) }), prev.hash != e.hash {
                e.flags.insert(.restore)
                e.restoredFrom = first
            }
            if firstSeen[e.hash] == nil { firstSeen[e.hash] = e.at }
            // BURST: this and at least two other changes in the last two seconds.
            let recent = entries.prefix { e.at.timeIntervalSince($0.at) <= Self.burstWindow }.filter { !$0.flags.contains(.paste) }
            if recent.count >= 2 {
                e.flags.insert(.burst)
                for i in entries.indices.prefix(recent.count + 2) where e.at.timeIntervalSince(entries[i].at) <= Self.burstWindow && !entries[i].flags.contains(.paste) {
                    entries[i].flags.insert(.burst)
                }
            }
        }
        entries.insert(e, at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        return e
    }

    /// Adds an app that opened the clipboard after the newest change (within `window` seconds of it).
    public func noteReader(_ app: String, at: Date, window: TimeInterval = 3) -> LogEntry? {
        guard let i = entries.firstIndex(where: { !$0.flags.contains(.paste) }), at.timeIntervalSince(entries[i].at) <= window,
              at >= entries[i].at, entries[i].app != app, !entries[i].readers.contains(app) else { return nil }
        entries[i].readers.append(app)
        return entries[i]
    }

    public func clear() { entries = []; firstSeen = [:] }

    /// Changes that were concealed (secret or marked private) and that some app may have read.
    public var leaks: [LogEntry] {
        entries.filter { !$0.readers.isEmpty && !$0.flags.isDisjoint(with: [.secret, .concealed, .transient, .auto]) }
    }

    public static func hash(_ contents: [ClipContent]) -> String {
        String(ClipItem.hashed(ClipItem(contents: contents).computedFingerprint).suffix(16))
    }
}

/// Matching for the log window's search and chip filters.
public enum LogFilter {
    public static func matches(_ e: LogEntry, query: String, flags: Set<LogEntry.Flag>, appName: (String?) -> String?) -> Bool {
        if !flags.isEmpty, flags.isDisjoint(with: e.flags) { return false }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        let hay = [appName(e.app) ?? "", e.app ?? "", e.kind, e.preview ?? "", e.secretKind ?? "", e.chips.joined(separator: " ")]
            + e.readers.map { appName($0) ?? $0 }
        return hay.joined(separator: " ").lowercased().contains(q)
    }
}

// MARK: Shell history (rows 11.4, 11.5)

public enum ShellHistory {
    /// History files we know, relative to the home folder.
    public static let knownFiles = [
        ".zsh_history", ".zhistory", ".histfile", ".bash_history", ".sh_history",
        ".local/share/fish/fish_history", ".config/fish/fish_history",
        ".local/share/nushell/history.txt", ".config/nushell/history.txt",
        ".local/share/powershell/PSReadLine/ConsoleHost_history.txt",
        ".local/share/xonsh/xonsh-history.json",
        ".python_history", ".node_repl_history", ".psql_history", ".mysql_history", ".sqlite_history",
        ".irb_history", ".rediscli_history", ".scala_history",
    ]

    public struct Finding: Equatable, Sendable {
        public var line: Int
        public var kind: String
        public var masked: String
    }

    /// Words that, with a value after them, make a command line secret-looking.
    static let assignment = #"(?i)\b(?:password|passwd|pwd|secret|token|api[_-]?key|access[_-]?key|private[_-]?key|auth|bearer)\b\s*[=:]\s*\S{6,}"#

    /// Lines that hold a secret: a known token format, or a password/token assignment.
    public static func scan(_ text: String, options: SecretDetector.Options = SecretDetector.Options()) -> [Finding] {
        var out: [Finding] = []
        for (i, line) in text.components(separatedBy: "\n").enumerated() where !line.isEmpty {
            if let f = finding(line, options: options) { out.append(Finding(line: i + 1, kind: f, masked: mask(line))) }
        }
        return out
    }

    static func finding(_ line: String, options: SecretDetector.Options) -> String? {
        for word in line.split(whereSeparator: { $0 == " " || $0 == "=" || $0 == "'" || $0 == "\"" || $0 == ":" }) where word.count >= 16 {
            var o = options
            o.randomStrings = false   // commit hashes and paths would trip it
            if let k = SecretDetector.detect(String(word), options: o) { return k.name }
        }
        if line.range(of: assignment, options: .regularExpression) != nil { return "Password or token" }
        if line.range(of: #"://[^/\s:@]+:[^/\s@]+@"#, options: .regularExpression) != nil { return "Link with a password" }
        return nil
    }

    /// The command with everything after its first 12 characters hidden.
    static func mask(_ line: String) -> String {
        let t = line.trimmingCharacters(in: .whitespaces)
        return String(t.prefix(12)) + (t.count > 12 ? " ••••••" : "")
    }

    /// The text without its secret-looking lines, and how many were removed. zsh's extended history keeps
    /// one command per ": time:0;command" line, and fish's YAML-like file has "- cmd:" lines followed by
    /// indented details, which go with their command.
    public static func scrub(_ text: String, options: SecretDetector.Options = SecretDetector.Options()) -> (String, Int) {
        let lines = text.components(separatedBy: "\n")
        var out: [String] = []
        var removed = 0
        var skippingFishDetails = false
        for line in lines {
            if skippingFishDetails, line.hasPrefix("  ") { continue }
            skippingFishDetails = false
            if !line.isEmpty, finding(line, options: options) != nil {
                removed += 1
                if line.hasPrefix("- cmd:") { skippingFishDetails = true }
                continue
            }
            out.append(line)
        }
        return (out.joined(separator: "\n"), removed)
    }

    // MARK: Hooks (row 11.4)

    public enum Shell: String, CaseIterable, Sendable {
        case zsh, bash, fish, powershell
        public var title: String {
            switch self {
            case .zsh: return "zsh"
            case .bash: return "bash"
            case .fish: return "fish"
            case .powershell: return "PowerShell"
            }
        }
        /// The startup file the hook line goes in, relative to home.
        public var rcFile: String {
            switch self {
            case .zsh: return ".zshrc"
            case .bash: return ".bashrc"
            case .fish: return ".config/fish/config.fish"
            case .powershell: return ".config/powershell/Microsoft.PowerShell_profile.ps1"
            }
        }
        public var hookFile: String { "Library/Application Support/Grabwell Clipboard/Shell/hook." + rawValue + (self == .powershell ? ".ps1" : "") }
    }

    /// A pattern every shell's regular expressions understand: known token prefixes and password-style assignments.
    public static let hookPattern = #"(AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|glpat-[A-Za-z0-9_-]{20,}|xox[abpors]-[A-Za-z0-9-]{10,}|sk_live_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{35}|-----BEGIN [A-Z ]*PRIVATE KEY|[Pp][Aa][Ss][Ss][Ww][Oo]?[Rr]?[Dd]=[^ ]{6,}|[Tt][Oo][Kk][Ee][Nn]=[^ ]{6,}|[Ss][Ee][Cc][Rr][Ee][Tt]=[^ ]{6,}|://[^/ :@]+:[^/ @]+@)"#

    /// The hook script for a shell: commands matching the pattern are left out of history.
    public static func hook(_ shell: Shell) -> String {
        let p = hookPattern
        switch shell {
        case .zsh:
            return """
                # Grabwell Clipboard: keeps secret-looking commands out of zsh history.
                _grabwell_secret_pattern='\(p)'
                zshaddhistory() {
                  emulate -L zsh
                  [[ "$1" =~ $_grabwell_secret_pattern ]] && return 1
                  return 0
                }

                """
        case .bash:
            return """
                # Grabwell Clipboard: keeps secret-looking commands out of bash history.
                _grabwell_secret_pattern='\(p)'
                _grabwell_scrub_last() {
                  local last
                  last=$(HISTTIMEFORMAT= history 1 | sed 's/^ *[0-9]* *//')
                  if [[ "$last" =~ $_grabwell_secret_pattern ]]; then history -d -1 2>/dev/null || history -d $(history 1 | awk '{print $1}'); fi
                }
                case ";$PROMPT_COMMAND;" in *";_grabwell_scrub_last;"*) ;; *) PROMPT_COMMAND="_grabwell_scrub_last${PROMPT_COMMAND:+;$PROMPT_COMMAND}" ;; esac

                """
        case .fish:
            return """
                # Grabwell Clipboard: keeps secret-looking commands out of fish history.
                function fish_should_add_to_history
                    string match -qr -- '\(p)' $argv; and return 1
                    return 0
                end

                """
        case .powershell:
            return """
                # Grabwell Clipboard: keeps secret-looking commands out of PowerShell history.
                $grabwellSecretPattern = '\(p.replacingOccurrences(of: "'", with: "''"))'
                Set-PSReadLineOption -AddToHistoryHandler {
                    param([string]$line)
                    return -not ($line -match $grabwellSecretPattern)
                }

                """
        }
    }

    static let beginMark = "# >>> Grabwell Clipboard shell hook >>>"
    static let endMark = "# <<< Grabwell Clipboard shell hook <<<"

    /// The startup file with our block added (or replaced); the block only loads the hook file if it exists.
    public static func installing(_ shell: Shell, into rc: String, hookPath: String) -> String {
        let load: String
        switch shell {
        case .zsh, .bash: load = "[ -f \"\(hookPath)\" ] && source \"\(hookPath)\""
        case .fish: load = "test -f \"\(hookPath)\"; and source \"\(hookPath)\""
        case .powershell: load = "if (Test-Path \"\(hookPath)\") { . \"\(hookPath)\" }"
        }
        let block = beginMark + "\n" + load + "\n" + endMark + "\n"
        let base = removing(from: rc)
        return base + (base.isEmpty || base.hasSuffix("\n") ? "" : "\n") + block
    }

    /// The startup file without our block.
    public static func removing(from rc: String) -> String {
        guard let a = rc.range(of: beginMark), let b = rc.range(of: endMark, range: a.upperBound..<rc.endIndex) else { return rc }
        var end = b.upperBound
        if end < rc.endIndex, rc[end] == "\n" { end = rc.index(after: end) }
        return String(rc[..<a.lowerBound]) + String(rc[end...])
    }

    public static func isInstalled(in rc: String) -> Bool { rc.contains(beginMark) }
}
