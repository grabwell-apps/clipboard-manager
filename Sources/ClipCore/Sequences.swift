import Foundation

// MARK: Paste Sequentially (rows 4.8, 15.23)

/// A global key that pastes the newest item, then the next older one each press. The order is fixed at the first
/// press, so pasting (which moves an item up) doesn't change it. It starts over after `timeout` seconds without a
/// press, after a new copy, or on Reset.
public struct PasteSequence: Sendable {
    public private(set) var ids: [Int64] = []
    public private(set) var index = 0
    private var last: Date?

    public init() {}

    public var isRunning: Bool { !ids.isEmpty }

    /// The id to paste next, or nil when every item has been pasted (the sequence then starts over).
    /// `newestFirst` is read only when the sequence starts.
    public mutating func next(newestFirst: @autoclosure () -> [Int64], timeout: TimeInterval, now: Date = Date()) -> Int64? {
        if let last, timeout > 0, now.timeIntervalSince(last) > timeout { reset() }
        if ids.isEmpty { ids = newestFirst(); index = 0 }
        last = now
        guard index < ids.count else { reset(); return nil }
        defer { index += 1 }
        return ids[index]
    }

    /// 1-based position of the item last handed out, and the total ("3 of 12").
    public var position: (Int, Int) { (index, ids.count) }

    public mutating func reset() { ids = []; index = 0; last = nil }

    /// How long a sequence waits for the next press (row 15.23); 0 = until a new copy or Reset.
    public static let timeoutChoices: [Int] = [30, 60, 180, 0]
}

// MARK: ⌘C twice (row 4.9)

/// Recognises the same key pressed twice within `window` seconds (⌘C twice appends to the newest item).
public struct RepeatPress: Sendable {
    public var window: TimeInterval
    private var last: Date?
    public init(window: TimeInterval = 0.4) { self.window = window }

    /// Returns true on the second press of a quick pair (a third press starts a new pair).
    public mutating func press(at t: Date = Date()) -> Bool {
        if let last, t.timeIntervalSince(last) <= window { self.last = nil; return true }
        last = t
        return false
    }
}

// MARK: Which row is highlighted when the popup opens (row 2.24)

public enum OpenSelection: String, Codable, CaseIterable, Sendable {
    /// The newest copy (what's on the clipboard).
    case newest
    /// The one under it: the newest is already on the clipboard, so this is the one usually wanted.
    case second
    /// The one that was under the item last pasted from the popup, so Return pastes a list in order.
    case afterLastPasted
    /// The row highlighted when the popup last closed.
    case lastHighlighted

    /// The row to highlight among `ids` (the popup's rows, pins included), or nil for the default (first unpinned).
    /// `firstUnpinned` is where the newest copy is; `remembered` is the item kept for the last two choices.
    public func index(in ids: [Int64], firstUnpinned: Int?, remembered: Int64?) -> Int? {
        switch self {
        case .newest: return nil
        case .second:
            guard let f = firstUnpinned else { return nil }
            return f + 1 < ids.count ? f + 1 : f
        case .afterLastPasted, .lastHighlighted:
            guard let r = remembered else { return nil }
            return ids.firstIndex(of: r)
        }
    }
}

// MARK: Extra clipboards (row 4.10)

public enum ExtraClipboards {
    /// How many there are.
    public static let count = 5

    /// The stored list, always `count` long; 0 = empty.
    public static func normalized(_ ids: [Int64]) -> [Int64] {
        Array((ids + Array(repeating: 0, count: count)).prefix(count))
    }
}

extension History {
    /// Row 4.9: ⌘C twice joins the newest copy onto the text item before it. The earlier item takes the joined
    /// text (plain text only), moves to the top, and the newest copy is removed unless pinned or saved.
    /// Returns the joined item, or nil when the two newest items aren't both plain text.
    @discardableResult
    public func appendNewest(separator: String, now: Date = Date()) throws -> ClipItem? {
        let newestFirst = items.sorted { $0.lastCopiedAt > $1.lastCopiedAt }
        guard newestFirst.count >= 2 else { return nil }
        let newest = complete(newestFirst[0]), before = complete(newestFirst[1])
        guard !newest.isSecret, !before.isSecret, newest.fileURLs.isEmpty, before.fileURLs.isEmpty,
              let a = before.plainText, let b = newest.plainText, !b.isEmpty else { return nil }
        var joined = before
        joined.contents = [ClipContent(type: ClipType.plainText, data: Data((a + separator + b).utf8))]
        joined.title = ClipItem.makeTitle(joined.contents)
        joined.lastCopiedAt = now
        joined.savedFingerprint = joined.computedFingerprint
        joined.category = Category.detect(joined)
        try update(joined, contents: true)
        if !newest.isKept { try delete([newest.id]) }
        return item(joined.id)
    }
}
