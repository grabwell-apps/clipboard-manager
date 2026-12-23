import Foundation

// App housekeeping (M21): starter examples, what's new, usage statistics, settings files, the Applications
// folder, tips, setup cards, a second copy of the app, and diagnostics. Nothing here reads clip contents for
// reports: diagnostics hold counts, kinds, sizes and settings only.

/// Version numbers such as 0.10.2 compared part by part.
public enum Versions {
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }, pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

/// Row 13.15: the examples in the Getting Started collection.
public enum StarterContent {
    public static let collectionName = "Getting Started"
    public static let symbol = "graduationcap"
}

/// Row 13.18: what changed in each version, shown once after an update.
public enum WhatsNew {
    public struct Entry: Equatable, Sendable {
        public let version: String
        /// Lines in English; the app translates them.
        public let lines: [String]
    }

    public static let entries: [Entry] = [
        Entry(version: "0.2.1", lines: [
            "Quick Copy shows each item in a card at the bottom of the screen; let go of the keys to paste it.",
            "Choose how many lines of text Quick Copy shows (Settings › Shortcuts); notes near the pointer fit their text.",
        ]),
        Entry(version: "0.2.0", lines: [
            "Snippets with placeholders, typed by keyword anywhere.",
            "Global keys for any item, the paste queue and Paste One by One.",
            "Rules and actions that run on new copies; shell commands and Shortcuts on items.",
            "Text filters, a command line tool, an MCP server for AI apps and event hooks.",
            "Nested collections, smart collections, tags with colours and profiles.",
            "Item tools: Quick Look, Share, QR codes, Read Aloud, Large Type, picture editing, compare.",
            "A rich text editor, editing in another app, locks and memory-only history, folder collections.",
            "Screenshots join the history, kept file copies, a copy preview, Continuity Camera.",
            "Colour themes, row density, Dock icon styles, paste timing.",
            "Statistics, settings backup, diagnostics and setup cards.",
        ]),
    ]

    /// The entries to show after moving from `lastSeen` to `current`: none on a first run (lastSeen empty) or
    /// when nothing is newer.
    public static func toShow(current: String, lastSeen: String) -> [Entry] {
        guard !lastSeen.isEmpty, Versions.isNewer(current, than: lastSeen) else { return [] }
        return entries.filter { Versions.isNewer($0.version, than: lastSeen) && !Versions.isNewer($0.version, than: current) }
    }
}

/// Row 13.19: statistics over what's in the history (counted from the items still kept).
public struct UsageStats: Equatable, Sendable {
    public struct Day: Equatable, Sendable { public let start: Date; public let copies: Int }
    public var days: [Day] = []
    public var byCategory: [(Category, Int)] = []
    public var topApps: [(String, Int)] = []
    public var items = 0
    public var copies = 0
    public var pasted = 0
    public var saved = 0
    public var pinned = 0
    public var bytes = 0

    public static func == (a: UsageStats, b: UsageStats) -> Bool {
        a.days == b.days && a.items == b.items && a.copies == b.copies && a.pasted == b.pasted
            && a.byCategory.map { "\($0.0)\($0.1)" } == b.byCategory.map { "\($0.0)\($0.1)" }
            && a.topApps.map { "\($0.0)\($0.1)" } == b.topApps.map { "\($0.0)\($0.1)" }
    }

    /// New items per day for the last `dayCount` days (today last), kinds, the five busiest apps and totals.
    public static func compute(_ list: [ClipItem], now: Date, dayCount: Int = 14, calendar: Calendar = .current) -> UsageStats {
        var s = UsageStats()
        let today = calendar.startOfDay(for: now)
        let starts = (0..<dayCount).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var perDay = [Date: Int]()
        var cats = [Category: Int]()
        var apps = [String: Int]()
        for it in list {
            s.items += 1
            s.copies += it.numberOfCopies
            if it.pastedAt != nil { s.pasted += 1 }
            if it.saved { s.saved += 1 }
            if it.isPinned { s.pinned += 1 }
            s.bytes += it.byteCount
            cats[it.category, default: 0] += 1
            if let a = it.application, !a.isEmpty { apps[a, default: 0] += 1 }
            let d = calendar.startOfDay(for: it.firstCopiedAt)
            if d >= (starts.first ?? today) { perDay[d, default: 0] += 1 }
        }
        s.days = starts.map { Day(start: $0, copies: perDay[$0] ?? 0) }
        s.byCategory = Category.allCases.compactMap { c in cats[c].map { (c, $0) } }.sorted { $0.1 > $1.1 }
        s.topApps = apps.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(5).map { ($0.key, $0.value) }
        return s
    }
}

/// Row 13.20: settings saved to a file, read back, or reset.
public enum SettingsFile {
    public static let format = "grabwell-clipboard-settings"

    public enum Problem: Error, Equatable { case notSettings, newerFormat }

    public static func export(_ s: Settings) -> Data {
        var dict: [String: Any] = ["format": format, "formatVersion": 1]
        if let d = try? JSONEncoder().encode(s), let obj = try? JSONSerialization.jsonObject(with: d) { dict["settings"] = obj }
        return (try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    /// Settings from a file, on top of `current` for what stays with this Mac (profiles, first-run and tips state).
    public static func read(_ data: Data, keeping current: Settings) throws -> Settings {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["format"] as? String == format,
              let inner = obj["settings"], let innerData = try? JSONSerialization.data(withJSONObject: inner) else { throw Problem.notSettings }
        if let v = obj["formatVersion"] as? Int, v > 1 { throw Problem.newerFormat }
        return keepLocal(Settings.decode(innerData), from: current)
    }

    /// Everything back to its default, except what stays with this Mac.
    public static func reset(keeping current: Settings) -> Settings { keepLocal(Settings(), from: current) }

    static func keepLocal(_ new: Settings, from current: Settings) -> Settings {
        var s = new
        s.profiles = current.profiles; s.activeProfile = current.activeProfile
        s.welcomeDone = current.welcomeDone; s.maccyImportOffered = current.maccyImportOffered
        s.lastSeenVersion = current.lastSeenVersion; s.firstUseAt = current.firstUseAt
        s.tipsShown = current.tipsShown; s.lastTipAt = current.lastTipAt
        s.moveOffered = current.moveOffered; s.accessibilityWasGranted = current.accessibilityWasGranted
        s.memoryOnlyHistory = current.memoryOnlyHistory  // switching that needs a restart; it's done in Settings
        return s
    }
}

/// Row 13.22: whether to offer moving the app into the Applications folder.
public enum AppLocation {
    public static func isInApplications(_ bundlePath: String, home: String) -> Bool {
        let p = (bundlePath as NSString).standardizingPath
        return p.hasPrefix("/Applications/") || p.hasPrefix((home as NSString).appendingPathComponent("Applications") + "/")
    }

    /// Only for a real app bundle outside the Applications folders, once.
    public static func shouldOffer(bundlePath: String, home: String, alreadyOffered: Bool) -> Bool {
        !alreadyOffered && bundlePath.hasSuffix(".app") && !isInApplications(bundlePath, home: home)
    }

    /// The app was started from a disk image or a quarantined download (macOS runs those from a hidden copy), so
    /// it must be copied rather than moved.
    public static func mustCopy(_ bundlePath: String) -> Bool {
        bundlePath.hasPrefix("/Volumes/") || bundlePath.contains("/AppTranslocation/")
    }

    public static func destination(for bundlePath: String) -> String {
        "/Applications/" + (bundlePath as NSString).lastPathComponent
    }
}

/// Rows 13.23, 15.30: tips as occasional notifications.
public enum Tips {
    /// The first tip comes a day after first use; then at most one every three days, until all are shown.
    public static let firstAfter: TimeInterval = 86_400
    public static let every: TimeInterval = 3 * 86_400

    /// The index of the tip due now, if any.
    public static func due(count: Int, shown: Int, firstUse: Date?, lastTip: Date?, now: Date) -> Int? {
        guard shown < count, let firstUse, now.timeIntervalSince(firstUse) >= firstAfter else { return nil }
        if let lastTip, now.timeIntervalSince(lastTip) < every { return nil }
        return shown
    }
}

/// Row 13.26: setup cards at the top of the history window.
public enum SetupCard: String, CaseIterable, Sendable {
    case permissionLost, damagedHistory, accessibility, moveToApplications, startAtLogin, examples

    /// Cards that can't be dismissed: they go away once fixed.
    public var dismissible: Bool { self != .permissionLost }

    /// The cards to show, most important first, at most `limit`.
    public static func visible(_ candidates: Set<SetupCard>, dismissed: [String], limit: Int = 2) -> [SetupCard] {
        Array(allCases.filter { candidates.contains($0) && !($0.dismissible && dismissed.contains($0.rawValue)) }.prefix(limit))
    }
}

/// Row 13.27: a second copy of the app steps aside for the one already running.
public enum SingleInstance {
    public static let showNotification = "app.grabwell.clipboard.show"
    public static func shouldStepAside(running: [Int32], me: Int32) -> Bool { running.contains { $0 != me } }
}

/// Rows 13.17, 15.37: what happened, for a diagnostics report: events without any clip content.
public struct DiagnosticsLog: Sendable {
    public struct Event: Sendable { public let at: Date; public let text: String }
    public private(set) var events: [Event] = []
    public static let maxEvents = 500
    /// Details are recorded until this time (errors always are).
    public var recordingUntil: Date?

    public init() {}

    public func isRecording(now: Date) -> Bool { recordingUntil.map { now < $0 } ?? false }

    public mutating func add(_ text: String, at: Date, always: Bool = false) {
        guard always || isRecording(now: at) else { return }
        events.append(Event(at: at, text: text))
        if events.count > Self.maxEvents { events.removeFirst(events.count - Self.maxEvents) }
    }
}

public enum Diagnostics {
    static let sensitive = ["key", "token", "secret", "password", "pattern", "folder", "path", "editor", "url", "search",
                            "archive", "custom", "command", "word", "text", "title", "name", "apps", "profile"]

    /// Settings for a report: switches and numbers as they are; words only when they are simple choices
    /// (like "system"); anything that could hold a person's text, a path or an address as "(set)" or "(empty)";
    /// lists as a count.
    public static func settingsSummary(_ s: Settings) -> [(String, String)] {
        guard let d = try? JSONEncoder().encode(s), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        return obj.keys.sorted().map { key in
            let v = obj[key]!
            let lower = key.lowercased()
            let isSensitive = sensitive.contains { lower.contains($0) }
            switch v {
            case let n as NSNumber:
                return (key, CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "on" : "off") : n.stringValue)
            case let str as String:
                if str.isEmpty { return (key, "(empty)") }
                if !isSensitive, str.count <= 24, str.range(of: #"^[A-Za-z][A-Za-z0-9]*$"#, options: .regularExpression) != nil { return (key, str) }
                return (key, "(set)")
            case let a as [Any]: return (key, "\(a.count) entries")
            case let o as [String: Any]: return (key, "\(o.count) entries")
            default: return (key, "(set)")
            }
        }
    }
}
