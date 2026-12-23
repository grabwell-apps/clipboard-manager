import Foundation

/// The clipboard history: the items in memory, kept in step with the store, plus the rules for repeats, pins,
/// limits and clearing. Used from the main thread only.
public final class History {
    public private(set) var items: [ClipItem] = []
    public private(set) var collections: [ClipCollection] = []
    public let store: Store
    public var settings: Settings
    /// Called after every change, so the interface can refresh.
    public var onChange: (() -> Void)?
    /// Items the limits are about to remove (not ones the user deletes), complete, e.g. to archive them (row 10.17).
    public var onTrim: (([ClipItem]) -> Void)?

    /// Letters a pin can get. Left out: letters used by common text-editing shortcuts in the search field
    /// (a, c, q, v, w, x, z), so a pin never takes over ⌘A, ⌘C, ⌘Q, ⌘V, ⌘W, ⌘X or ⌘Z.
    public static let pinLetters = Array("bdefghijklmnoprstuy").map(String.init)

    public init(store: Store, settings: Settings) throws {
        self.store = store
        self.settings = settings
        items = try store.loadAll()
        collections = try store.loadCollections()
        recategorizeColors()
    }

    // MARK: Views of the list

    /// Pinned items in their own order, then the others in the chosen sort order.
    public var pinned: [ClipItem] { items.filter(\.isPinned).sorted { ($0.pinOrder, $0.id) < ($1.pinOrder, $1.id) } }

    public var unpinned: [ClipItem] {
        let rest = items.filter { !$0.isPinned }
        switch settings.sortBy {
        case .lastCopied: return rest.sorted { ($0.lastCopiedAt, $0.id) > ($1.lastCopiedAt, $1.id) }
        case .firstCopied: return rest.sorted { ($0.firstCopiedAt, $0.id) > ($1.firstCopiedAt, $1.id) }
        case .numberOfCopies: return rest.sorted { ($0.numberOfCopies, $0.lastCopiedAt) > ($1.numberOfCopies, $1.lastCopiedAt) }
        }
    }

    /// The order the popup shows: pins at the top or bottom.
    public var ordered: [ClipItem] { settings.pinPosition == .top ? pinned + unpinned : unpinned + pinned }

    public func item(_ id: Int64) -> ClipItem? { items.first { $0.id == id } }

    /// The item with every content loaded (large pictures are read from disk on demand).
    public func complete(_ item: ClipItem) -> ClipItem {
        guard !item.isComplete, let full = try? store.contents(of: item.id) else { return item }
        var c = item; c.contents = full; c.isComplete = true
        return c
    }

    // MARK: Adding

    /// Adds a copy. A repeat of an existing item (same text, files or picture) updates that item instead:
    /// it keeps its first copy time, pin, title and source app, counts one more copy, and takes the new
    /// contents only when they are richer (more representations).
    @discardableResult
    public func add(_ new: ClipItem) throws -> ClipItem {
        let print = new.fingerprint
        if let i = items.firstIndex(where: { $0.fingerprint == print }) {
            var old = complete(items[i])
            old.lastCopiedAt = new.lastCopiedAt
            old.numberOfCopies += 1
            let richer = new.contents.count > old.contents.count
            if richer { old.contents = new.contents; old.thumbnail = new.thumbnail ?? old.thumbnail }
            old.savedFingerprint = print
            if old.title.isEmpty { old.title = new.title }
            try store.update(old, contents: richer)
            items[i] = old
            try trim()
            onChange?()
            return old
        }
        var item = new
        item.savedFingerprint = print
        item.id = try store.insert(item)
        items.append(item)
        try trim()
        onChange?()
        return item
    }

    /// Keeps the history inside its limits: the item limit, the size limit, the age limit, and each kind's own
    /// rule. Oldest items (by the sort order) go first. Pinned and saved items never count and are never removed.
    public func trim(now: Date = Date()) throws {
        try enforceCollectionLimits()
        let victims = Array(Set(try victims(settings, now: now)))
        guard !victims.isEmpty else { return }
        // Items a rule said to forget aren't archived.
        if let onTrim { onTrim(victims.compactMap { item($0) }.filter { ($0.expiresAt ?? .distantFuture) > now }.map(complete)) }
        try remove(victims, notify: false)
    }

    /// How many items these settings would remove now (row 10.14: asked before a lower limit applies).
    public func wouldTrim(with s: Settings, now: Date = Date()) -> Int {
        (try? Set(victims(s, now: now)).count) ?? 0
    }

    private func victims(_ settings: Settings, now: Date) throws -> [Int64] {
        var victims: [Int64] = []
        // Items held in an extra clipboard (row 4.10) are kept like saved ones.
        let rest = unpinned.filter { !$0.saved && !settings.extraClipboards.contains($0.id) }
        // A rule's "forget after" (rows 9.22, 15.28) applies to saved items too; only pins stay.
        victims += unpinned.filter { ($0.expiresAt ?? .distantFuture) <= now }.map(\.id)
        if settings.historyLimit > 0, rest.count > settings.historyLimit {
            victims += rest[settings.historyLimit...].map(\.id)
        }
        if settings.sizeLimitMB > 0 {
            let sizes = try store.contentBytes()
            let budget = settings.sizeLimitMB * 1_048_576
            var used = items.filter(\.isKept).reduce(0) { $0 + (sizes[$1.id] ?? 0) }
            for item in rest where !victims.contains(item.id) {
                used += sizes[item.id] ?? 0
                if used > budget { victims.append(item.id) }
            }
        }
        if settings.deleteAfterDays > 0 {
            let limit = now.addingTimeInterval(-Double(settings.deleteAfterDays) * 86_400)
            victims += rest.filter { $0.lastCopiedAt < limit }.map(\.id)
        }
        var sizes: [Int64: Int]?
        for kind in RuleKind.allCases {
            let rule = settings.rule(for: kind)
            guard !rule.isDefault else { continue }
            let group = rest.filter { $0.category.ruleKind == kind }
            if rule.maxItems > 0, group.count > rule.maxItems { victims += group[rule.maxItems...].map(\.id) }
            if rule.keepForHours > 0 {
                let limit = now.addingTimeInterval(-Double(rule.keepForHours) * 3600)
                victims += group.filter { $0.lastCopiedAt < limit }.map(\.id)
            }
            if rule.maxMB > 0 {
                if sizes == nil { sizes = try store.contentBytes() }
                var used = 0
                for item in group {
                    used += sizes?[item.id] ?? 0
                    if used > rule.maxMB * 1_048_576 { victims.append(item.id) }
                }
            }
        }
        return victims
    }

    /// Puts deleted items back (Undo, row 10.13), with their pins, collections and dates. Items already back
    /// (same contents) are skipped. Returns the ids they have now.
    @discardableResult
    public func restore(_ old: [ClipItem]) throws -> [Int64] {
        let known = Set(items.map(\.fingerprint))
        var ids: [Int64] = []
        for var item in old where !known.contains(item.computedFingerprint) {
            if let p = item.pin, items.contains(where: { $0.pin == p }) { item.pin = nil }
            item.collections = item.collections.filter { c in collections.contains { $0.id == c } }
            item.savedFingerprint = item.computedFingerprint
            item.id = try store.insert(item)
            items.append(item)
            ids.append(item.id)
        }
        onChange?()
        return ids
    }

    /// At launch: drops the kinds whose rule says they don't survive a restart (pinned and saved items stay).
    public func dropKindsNotKeptAcrossRestart() throws {
        let kinds = Set(RuleKind.allCases.filter { !settings.rule(for: $0).keepAcrossRestart })
        guard !kinds.isEmpty else { return }
        try remove(items.filter { !$0.isKept && kinds.contains($0.category.ruleKind) }.map(\.id), notify: true)
    }

    /// Number of items and bytes of one kind (for the usage line in the history window).
    public func usage(of kind: RuleKind) -> (count: Int, bytes: Int) {
        let sizes = (try? store.contentBytes()) ?? [:]
        let group = items.filter { $0.category.ruleKind == kind }
        return (group.count, group.reduce(0) { $0 + (sizes[$1.id] ?? 0) })
    }

    // MARK: Changing

    public func update(_ item: ClipItem, contents: Bool = false) throws {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        try store.update(item, contents: contents)
        items[i] = item
        onChange?()
    }

    /// Pins an item with a free letter (or the one given), at the end of the pins; or unpins it.
    public func togglePin(_ id: Int64, letter: String? = nil) throws {
        guard var item = item(id) else { return }
        if item.isPinned {
            item.pin = nil
        } else {
            guard let free = letter ?? freePinLetter() else { throw HistoryError.noFreePinLetter }
            item.pin = free
            item.pinOrder = (pinned.map(\.pinOrder).max() ?? 0) + 1
        }
        try update(item)
        try trim()
    }

    public func freePinLetter() -> String? {
        let used = Set(items.compactMap(\.pin))
        return History.pinLetters.first { !used.contains($0) }
    }

    /// Moves a pin to a new place among the pins.
    public func movePin(_ id: Int64, to index: Int) throws {
        var pins = pinned
        guard let from = pins.firstIndex(where: { $0.id == id }) else { return }
        let moved = pins.remove(at: from)
        pins.insert(moved, at: max(0, min(index, pins.count)))
        for (n, var p) in pins.enumerated() where p.pinOrder != n {
            p.pinOrder = n; try store.update(p)
            if let i = items.firstIndex(where: { $0.id == p.id }) { items[i] = p }
        }
        onChange?()
    }

    public func delete(_ ids: [Int64]) throws { try remove(ids, notify: true) }

    /// Clears the history: everything but pinned and saved items, or everything.
    public func clear(includingPinned: Bool) throws {
        try remove(items.filter { includingPinned || !$0.isKept }.map(\.id), notify: true)
    }

    // MARK: Collections

    public func saveCollection(_ c: ClipCollection) throws -> ClipCollection {
        var c = c
        if c.id == 0 { c.order = (collections.map(\.order).max() ?? 0) + 1 }
        c.id = try store.save(c)
        if let i = collections.firstIndex(where: { $0.id == c.id }) { collections[i] = c } else { collections.append(c) }
        onChange?()
        return c
    }

    public func deleteCollection(_ id: Int64) throws {
        // Collections inside it move up one level.
        let parent = collections.first { $0.id == id }?.parent
        for var child in collections where child.parent == id {
            child.parent = parent
            try store.save(child)
            if let i = collections.firstIndex(where: { $0.id == child.id }) { collections[i] = child }
        }
        try store.deleteCollection(id)
        collections.removeAll { $0.id == id }
        for i in items.indices { items[i].collections.remove(id) }
        onChange?()
    }

    public func moveCollection(_ id: Int64, to index: Int) throws {
        var list = collections
        guard let from = list.firstIndex(where: { $0.id == id }) else { return }
        let c = list.remove(at: from)
        list.insert(c, at: max(0, min(index, list.count)))
        for (n, var c) in list.enumerated() { c.order = n; try store.save(c); list[n] = c }
        collections = list
        onChange?()
    }

    /// Adds items from a backup or another history, skipping those already here. Returns how many were added.
    public func merge(_ incoming: [ClipItem], collections incomingCollections: [ClipCollection]) throws -> Int {
        var idMap: [Int64: Int64] = [:]
        for c in incomingCollections {
            if let same = collections.first(where: { $0.name == c.name }) { idMap[c.id] = same.id; continue }
            var copy = c; copy.id = 0
            idMap[c.id] = try saveCollection(copy).id
        }
        let known = Set(items.map(\.fingerprint))
        var added = 0
        for var item in incoming where !known.contains(item.computedFingerprint) {
            item.collections = Set(item.collections.compactMap { idMap[$0] })
            if let p = item.pin, items.contains(where: { $0.pin == p }) { item.pin = nil }
            item.savedFingerprint = item.computedFingerprint
            item.id = try store.insert(item)
            items.append(item)
            added += 1
        }
        try trim()
        onChange?()
        return added
    }

    private func remove(_ ids: [Int64], notify: Bool) throws {
        try store.delete(ids)
        let gone = Set(ids)
        items.removeAll { gone.contains($0.id) }
        if notify { onChange?() }
    }
}

public enum HistoryError: Error, CustomStringConvertible {
    case noFreePinLetter
    public var description: String { "Every pin letter is in use. Unpin an item first." }
}

extension History {
    /// Every item with its size and formats, largest first (row 16.10).
    public func storageRows() -> [StorageRow] {
        let types = (try? store.contentTypes()) ?? [:]
        return items.map { i in
            let t = types[i.id] ?? i.contents.map { ($0.type, $0.data.count) }
            return StorageRow(id: i.id, title: i.displayTitle, bytes: t.reduce(0) { $0 + $1.bytes }, formats: t.map(\.type),
                              lastCopiedAt: i.lastCopiedAt, kept: i.isKept)
        }.sorted { ($0.bytes, $0.id) > ($1.bytes, $1.id) }
    }

    /// Removes one stored format from an item (row 7.18); the last format can't be removed.
    @discardableResult
    public func removeFormat(_ type: String, from id: Int64) throws -> ClipItem? {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        var item = complete(items[i])
        guard item.contents.count > 1, item.contents.contains(where: { $0.type == type }) else { return nil }
        item.contents.removeAll { $0.type == type }
        item.isComplete = true
        try store.update(item, contents: true)
        items[i] = item
        return item
    }

    /// Items worked out before colours had a kind of their own become colours now (row 8.24).
    public func recategorizeColors() {
        for i in items.indices where items[i].category == .text && !items[i].isSecret && items[i].title.count <= 32 && ColorCode.isColorItem(items[i].title) {
            items[i].category = .color
            try? store.update(items[i])
        }
    }
}

// MARK: M16: organising (rows 6.12, 6.13, 6.14, 6.16, 6.17, 6.20)

extension History {
    public func collection(_ id: Int64) -> ClipCollection? { collections.first { $0.id == id } }

    /// Collections as a tree, flattened: each with its depth, children after their parent, in the user's order.
    public func collectionTree() -> [(collection: ClipCollection, depth: Int)] {
        let ids = Set(collections.map(\.id))
        var out: [(ClipCollection, Int)] = []
        func add(_ parent: Int64?, _ depth: Int) {
            for c in collections where (c.parent.flatMap { ids.contains($0) ? $0 : nil }) == parent && depth < 8 {
                out.append((c, depth))
                add(c.id, depth + 1)
            }
        }
        add(nil, 0)
        return out
    }

    /// A collection and everything inside it.
    public func descendants(of id: Int64) -> Set<Int64> {
        var out: Set<Int64> = [id]
        var grew = true
        while grew {
            grew = false
            for c in collections where c.parent.map(out.contains) == true && !out.contains(c.id) { out.insert(c.id); grew = true }
        }
        return out
    }

    /// The full name, with the collections it sits in ("Work › Invoices").
    public func path(of id: Int64) -> String {
        var names: [String] = []
        var at: Int64? = id
        var seen = Set<Int64>()
        while let a = at, let c = collection(a), seen.insert(a).inserted { names.insert(c.name, at: 0); at = c.parent }
        return names.joined(separator: " › ")
    }

    /// The items a collection shows: its members (or, for a smart one, every item matching its search), in the
    /// user's order when it has one, else in the history's order.
    public func members(of id: Int64, appName: (String?) -> String? = { $0 }) -> [ClipItem] {
        guard let c = collection(id) else { return [] }
        var list: [ClipItem]
        if c.isSmart, let q = c.smartQuery {
            let f = QueryFilter.parse(q)
            let pool = ordered.filter { f.matches($0, appName: appName, collectionName: { self.collection($0)?.name }) }
            list = Search.run(f.text, in: pool, mode: settings.searchMode).map(\.item)
        } else {
            list = ordered.filter { $0.collections.contains(id) }
        }
        guard let manual = c.manualOrder else { return list }
        let rank = Dictionary(manual.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let unlisted = list.filter { rank[$0.id] == nil }
        return unlisted + list.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
    }

    /// Row 6.13: moves an item within a collection; the collection keeps that order from then on.
    public func moveMember(_ item: Int64, in id: Int64, to index: Int) throws {
        guard var c = collection(id) else { return }
        var ids = members(of: id).map(\.id)
        guard let from = ids.firstIndex(of: item) else { return }
        ids.remove(at: from)
        ids.insert(item, at: max(0, min(index, ids.count)))
        c.manualOrder = ids
        _ = try saveCollection(c)
    }

    /// Row 6.16: a collection with a limit keeps only its newest members; the others leave it (and stay in the history).
    @discardableResult
    public func enforceCollectionLimits() throws -> Int {
        var dropped = 0
        for c in collections where c.limit > 0 && !c.isSmart {
            let members = items.filter { $0.collections.contains(c.id) }.sorted { ($0.lastCopiedAt, $0.id) > ($1.lastCopiedAt, $1.id) }
            guard members.count > c.limit else { continue }
            for m in members[c.limit...] {
                guard let i = items.firstIndex(where: { $0.id == m.id }) else { continue }
                items[i].collections.remove(c.id)
                try store.update(items[i])
                dropped += 1
            }
        }
        if dropped > 0 { onChange?() }
        return dropped
    }

    /// Row 6.16: items only in memory-only collections are forgotten (run at start, for the previous session's).
    @discardableResult
    public func dropMemoryOnlyItems() throws -> Int {
        let memory = Set(collections.filter(\.memoryOnly).map(\.id))
        guard !memory.isEmpty else { return 0 }
        let gone = items.filter { !$0.isKept && !$0.collections.isEmpty && $0.collections.isSubset(of: memory) }.map(\.id)
        try remove(gone, notify: true)
        return gone.count
    }

    /// Row 6.20: a second item with the same contents (named "… copy"), placed just above the original.
    @discardableResult
    public func duplicate(_ id: Int64, now: Date = Date()) throws -> ClipItem? {
        guard let original = item(id) else { return nil }
        var copy = complete(original)
        copy.id = 0
        copy.pin = nil
        copy.saved = false
        copy.customTitle = String(format: "%@ copy", copy.customTitle ?? String(copy.displayTitle.prefix(60)))
        copy.firstCopiedAt = now
        copy.lastCopiedAt = now
        copy.numberOfCopies = 1
        copy.pastedAt = nil
        copy.expiresAt = nil
        copy.savedFingerprint = copy.computedFingerprint
        copy.id = try store.insert(copy)
        items.append(copy)
        onChange?()
        return copy
    }

    // Row 6.17: the tag manager.

    /// Every tag with how many items carry it.
    public func tagCounts() -> [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for i in items { for t in i.tags { counts[t, default: 0] += 1 } }
        return counts.map { ($0.key, $0.value) }.sorted { $0.tag < $1.tag }
    }

    /// Renames a tag on every item; renaming to a tag that exists merges the two. Returns how many items changed.
    @discardableResult
    public func renameTag(_ old: String, to new: String) throws -> Int {
        let name = new.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "-")
        guard !name.isEmpty, name != old else { return 0 }
        var n = 0
        for i in items.indices where items[i].tags.contains(old) {
            var tags = items[i].tags.map { $0 == old ? name : $0 }
            var seen = Set<String>(); tags = tags.filter { seen.insert($0).inserted }
            items[i].tags = tags
            try store.update(items[i])
            n += 1
        }
        if n > 0 { onChange?() }
        return n
    }

    @discardableResult
    public func deleteTag(_ tag: String) throws -> Int {
        var n = 0
        for i in items.indices where items[i].tags.contains(tag) {
            items[i].tags.removeAll { $0 == tag }
            try store.update(items[i])
            n += 1
        }
        if n > 0 { onChange?() }
        return n
    }
}

