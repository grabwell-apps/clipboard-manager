import Foundation

/// Paste One by One: a queue of items. The current one is on the clipboard; each paste the user makes moves the
/// next one in. Skip moves on without pasting; a copy made elsewhere ends the queue.
public struct PasteQueue: Equatable, Sendable {
    public private(set) var items: [ClipItem]
    public private(set) var index = 0

    public init(_ items: [ClipItem]) { self.items = items }

    public var current: ClipItem? { index < items.count ? items[index] : nil }
    public var next: ClipItem? { index + 1 < items.count ? items[index + 1] : nil }
    public var isFinished: Bool { index >= items.count }
    /// "2 of 5" (1-based position of the item now on the clipboard).
    public var position: (Int, Int) { (min(index + 1, items.count), items.count) }

    /// The user pasted the current item (or skipped it): moves on. Returns the new current item, if any.
    @discardableResult
    public mutating func advance() -> ClipItem? {
        if index < items.count { index += 1 }
        return current
    }

    // MARK: Editing the queue (rows 4.7, 16.8)

    /// The items still to paste, the current one first.
    public var remaining: [ClipItem] { index < items.count ? Array(items[index...]) : [] }

    /// Adds an item at the end (an item already waiting isn't added twice). Returns false when it was there.
    @discardableResult
    public mutating func append(_ item: ClipItem) -> Bool {
        guard !remaining.contains(where: { $0.id == item.id }) else { return false }
        items.append(item)
        return true
    }

    /// Takes an item out of the waiting ones (pasted out of turn, or removed). Returns it.
    @discardableResult
    public mutating func remove(id: Int64) -> ClipItem? {
        guard let i = items[index...].firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: i)
    }

    /// Moves waiting items (offsets count from the current one), as a list's drag and drop does.
    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var rest = remaining
        let moving = source.sorted().filter { $0 < rest.count }.map { rest[$0] }
        let before = source.filter { $0 < destination }.count
        for o in source.sorted(by: >) where o < rest.count { rest.remove(at: o) }
        rest.insert(contentsOf: moving, at: max(0, min(rest.count, destination - before)))
        items = Array(items[..<index]) + rest
    }

    /// Reverse Order: the last waiting item comes first.
    public mutating func reverse() { items = Array(items[..<index]) + remaining.reversed() }

    /// Replaces an item's copy (after an edit) wherever it waits.
    public mutating func refresh(_ item: ClipItem) {
        for i in items.indices where items[i].id == item.id { items[i] = item }
    }
}

/// How the items of Paste All are separated.
public enum PasteSeparator: String, Codable, CaseIterable, Sendable {
    case newline, space, tab, nothing
    public var text: String {
        switch self { case .newline: return "\n"; case .space: return " "; case .tab: return "\t"; case .nothing: return "" }
    }
}

public enum Joining {
    /// Copy as one: the texts of the items, one per line; pictures and items without text are left out.
    public static func joined(_ items: [ClipItem], separator: String = "\n") -> String? {
        let texts = items.filter { !$0.isSecret }.compactMap { $0.fileURLs.isEmpty ? $0.plainText : $0.fileURLs.map(\.path).joined(separator: separator) }
        return texts.isEmpty ? nil : texts.joined(separator: separator)
    }
}

/// Recognises a double tap of one modifier key: pressed and released alone, twice within `window` seconds, with
/// no other key or modifier in between.
public struct DoubleTapDetector: Sendable {
    public var flag: UInt = 0
    public var window: TimeInterval = 0.35
    private var lastRelease: TimeInterval?
    private var down = false

    public init(flag: UInt = 0) { self.flag = flag }

    /// A key that isn't a modifier was pressed: the tap sequence starts over.
    public mutating func otherKey() { lastRelease = nil; down = false }

    /// The modifiers now held (masked to ⌃⌥⇧⌘). Returns true on the second release.
    public mutating func flagsChanged(_ held: UInt, at t: TimeInterval) -> Bool {
        if held == flag { down = true; return false }
        if held == 0, down {
            down = false
            if let last = lastRelease, t - last <= window { lastRelease = nil; return true }
            lastRelease = t
            return false
        }
        // Another modifier joined in: not a clean tap.
        down = false; lastRelease = nil
        return false
    }
}
