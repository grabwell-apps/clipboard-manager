import Foundation

/// Typed filters in the search field, mixed with ordinary words: `type:image`, `app:safari`, `date:week`,
/// `is:saved`, `tag:work`, `in:recipes`. Unknown `word:` tokens are searched as text.
public struct QueryFilter: Equatable, Sendable {
    public var text = ""
    public var categories: Set<Category> = []
    public var apps: [String] = []
    public var since: Date?
    public var until: Date?
    public var saved = false, pinned = false, hasNote = false
    /// `is:pasted` / `is:unpasted` (row 3.20).
    public var pasted: Bool?
    public var tags: [String] = []
    public var collections: [String] = []
    /// `device:mac` (copied on this Mac) or `device:iphone` / `device:icloud` (came through Universal Clipboard).
    public var otherDevice: Bool?
    /// `site:example.com`: copied from that web site (row 1.22).
    public var sites: [String] = []

    public var isEmpty: Bool { self == QueryFilter() }
    public var hasFilters: Bool { var f = self; f.text = ""; return !f.isEmpty }

    public static let keys = ["type:", "app:", "date:", "is:", "tag:", "in:", "device:", "site:"]
    public static let iCloudSource = "com.apple.iCloud"
    static let typeWords: [String: Category] = [
        "text": .text, "link": .link, "links": .link, "url": .link, "email": .email, "mail": .email, "phone": .phone,
        "address": .address, "code": .code, "image": .image, "images": .image, "picture": .image, "file": .file, "files": .file,
        "color": .color, "colour": .color, "colors": .color, "colours": .color,
    ]
    public static let dateWords = ["today", "yesterday", "week", "month", "year"]
    public static let isWords = ["saved", "pinned", "noted", "pasted", "unpasted"]

    public static func parse(_ query: String, now: Date = Date(), calendar: Calendar = .current) -> QueryFilter {
        var f = QueryFilter()
        var words: [String] = []
        for token in query.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
            let lower = token.lowercased()
            guard let colon = lower.firstIndex(of: ":"), colon != lower.startIndex else { words.append(token); continue }
            let key = String(lower[..<colon]), value = String(lower[lower.index(after: colon)...])
            guard !value.isEmpty else { words.append(token); continue }
            switch key {
            case "type", "kind":
                if let c = typeWords[value] { f.categories.insert(c) } else { words.append(token) }
            case "app", "from": f.apps.append(value)
            case "date":
                let start = calendar.startOfDay(for: now)
                switch value {
                case "today": f.since = start
                case "yesterday": f.since = calendar.date(byAdding: .day, value: -1, to: start); f.until = start
                case "week": f.since = calendar.date(byAdding: .day, value: -7, to: now)
                case "month": f.since = calendar.date(byAdding: .month, value: -1, to: now)
                case "year": f.since = calendar.date(byAdding: .year, value: -1, to: now)
                default:
                    // A day (2026-12-01) or a range of days (2026-12-01..2026-12-10), both ends included.
                    let ends = value.components(separatedBy: "..")
                    let fmt = DateFormatter()
                    fmt.calendar = calendar; fmt.timeZone = calendar.timeZone; fmt.locale = Locale(identifier: "en_US_POSIX")
                    fmt.dateFormat = "yyyy-MM-dd"
                    let days = ends.map { $0.isEmpty ? nil : fmt.date(from: $0) }
                    if ends.count <= 2, !days.isEmpty, days.contains(where: { $0 != nil }), zip(ends, days).allSatisfy({ $0.isEmpty || $1 != nil }) {
                        if let a = days.first ?? nil { f.since = calendar.startOfDay(for: a) }
                        if let b = days.last ?? nil { f.until = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: b)) }
                    } else {
                        words.append(token)
                    }
                }
            case "is", "has":
                switch value {
                case "saved", "starred", "favorite": f.saved = true
                case "pinned": f.pinned = true
                case "noted", "note": f.hasNote = true
                case "pasted", "used": f.pasted = true
                case "unpasted", "unused": f.pasted = false
                default: words.append(token)
                }
            case "tag": f.tags.append(value)
            case "in", "collection": f.collections.append(value)
            case "device":
                switch value {
                case "mac", "this", "here": f.otherDevice = false
                case "iphone", "ipad", "icloud", "other", "phone": f.otherDevice = true
                default: words.append(token)
                }
            case "site", "url": f.sites.append(value)
            default: words.append(token)
            }
        }
        f.text = words.joined(separator: " ")
        return f
    }

    /// Whether an item passes the filters (the text part is left to Search). `appName` gives an app's shown name;
    /// `collectionName` a collection's.
    public func matches(_ item: ClipItem, appName: (String?) -> String?, collectionName: (Int64) -> String?) -> Bool {
        if !categories.isEmpty, !categories.contains(item.category) { return false }
        if let since, item.lastCopiedAt < since { return false }
        if let until, item.lastCopiedAt >= until { return false }
        if saved, !item.saved { return false }
        if pinned, !item.isPinned { return false }
        if hasNote, (item.note ?? "").isEmpty { return false }
        if let pasted, (item.pastedAt != nil) != pasted { return false }
        for a in apps {
            let name = (appName(item.application) ?? "").lowercased(), id = (item.application ?? "").lowercased()
            if !name.contains(a) && !id.contains(a) { return false }
        }
        if let other = otherDevice, (item.application == Self.iCloudSource) != other { return false }
        for s in sites where !(item.sourceURL ?? "").lowercased().contains(s) { return false }
        for t in tags where !item.tags.contains(where: { $0.lowercased() == t }) { return false }
        for c in collections where !item.collections.contains(where: { (collectionName($0) ?? "").lowercased().hasPrefix(c) }) { return false }
        return true
    }

    /// Completions for the last word being typed: keys first, then values for a typed key.
    public static func suggestions(for query: String, tags: [String] = [], collections: [String] = []) -> [String] {
        guard !query.hasSuffix(" "), let last = query.split(separator: " ").last.map(String.init)?.lowercased(), !last.isEmpty else { return [] }
        if let colon = last.firstIndex(of: ":") {
            let key = String(last[...colon]), value = String(last[last.index(after: colon)...])
            let options: [String]
            switch key {
            case "type:": options = ["text", "link", "email", "phone", "address", "code", "image", "file", "color"]
            case "date:": options = dateWords
            case "is:": options = isWords
            case "device:": options = ["mac", "iphone"]
            case "tag:": options = tags.map { $0.lowercased() }
            case "in:": options = collections.map { $0.lowercased().replacingOccurrences(of: " ", with: "-") }
            default: options = []
            }
            return options.filter { $0.hasPrefix(value) && $0 != value }.map { key + $0 }
        }
        return keys.filter { $0.hasPrefix(last) && $0 != last }
    }
}

/// Copies that are refused before they reach the history, with the reason shown to the user.
public final class CaptureGuard {
    public static let maxItemBytes = 50 * 1_048_576
    public static let minFreeBytes: Int64 = 2 * 1_073_741_824
    /// One app copying more than this many times within `loopWindow` seconds is copying in a loop.
    public static let loopCount = 5
    public static let loopWindow: TimeInterval = 2
    private var recent: [(app: String, at: Date)] = []
    /// The largest copy kept (Settings › Storage, row 1.25).
    public var maxBytes = CaptureGuard.maxItemBytes

    public init() {}

    public enum Refusal: Equatable, Sendable {
        case tooLarge(Int), lowDisk, copyLoop(String)
    }

    public func check(bytes: Int, freeDisk: Int64?, application: String?, now: Date = Date()) -> Refusal? {
        if let app = application {
            recent.removeAll { now.timeIntervalSince($0.at) > CaptureGuard.loopWindow }
            recent.append((app, now))
            if recent.filter({ $0.app == app }).count > CaptureGuard.loopCount { return .copyLoop(app) }
        }
        if bytes > maxBytes { return .tooLarge(bytes) }
        if bytes > 1_048_576, let free = freeDisk, free < CaptureGuard.minFreeBytes { return .lowDisk }
        return nil
    }
}
