import Foundation

// MARK: M18: locks, folder collections, outside editing (rows 6.15, 6.18, 6.24, 9.21, 10.19, 15.25, 15.29)

/// When the history and locked collections lock again (rows 9.21, 15.25).
public enum LockPolicy {
    /// Minutes away from the app after which they lock again; 0 = only at sleep, screen lock or Lock Now.
    public static let choices = [1, 3, 5, 15, 60, 0]

    /// Away since `leftAt` (nil: the app is in use now).
    public static func shouldRelock(leftAt: Date?, now: Date, minutes: Int) -> Bool {
        guard let leftAt, minutes > 0 else { return false }
        return now.timeIntervalSince(leftAt) >= Double(minutes) * 60
    }

    /// The items a locked collection hides: members of locked, ordinary collections (smart ones can't be locked).
    public static func hiddenItems(_ items: [ClipItem], collections: [ClipCollection]) -> Set<Int64> {
        let locked = Set(collections.filter { $0.locked && !$0.isSmart }.map(\.id))
        guard !locked.isEmpty else { return [] }
        return Set(items.filter { !$0.collections.isDisjoint(with: locked) }.map(\.id))
    }
}

/// One file of a folder collection: the item it stands for and what it looked like when last in step.
public struct FolderFile: Codable, Equatable, Hashable, Sendable {
    public var item: Int64
    /// The file's modification time (seconds since 1970) when last read or written.
    public var modified: Double
    /// The item's fingerprint then.
    public var fingerprint: String
    public init(item: Int64, modified: Double, fingerprint: String) { self.item = item; self.modified = modified; self.fingerprint = fingerprint }
}

/// Row 6.18: what to do to bring a collection and its folder in step. The file wins when both changed.
public enum FolderSync {
    public enum Action: Equatable, Sendable {
        /// Write the item to this file (new member, or the item changed in the app).
        case write(item: Int64, name: String)
        /// A new file in the folder becomes an item in the collection.
        case importFile(name: String)
        /// The file changed on disk: the item takes its contents.
        case update(item: Int64, name: String)
        /// The file was removed: the item leaves the collection (it stays in the history).
        case leave(item: Int64)
        /// The item left the collection: its file goes to the Trash.
        case trash(name: String)
    }

    public struct Member: Sendable {
        public var id: Int64
        public var fingerprint: String
        /// The file name it would get, with its extension.
        public var name: String
        public init(id: Int64, fingerprint: String, name: String) { self.id = id; self.fingerprint = fingerprint; self.name = name }
    }

    /// The kinds of file a folder collection reads; anything else in the folder is left alone.
    public static let readable: Set<String> = ["txt", "text", "md", "markdown", "rtf", "png", "jpg", "jpeg", "tiff", "tif", "heic", "gif"]

    public static func isReadable(_ name: String) -> Bool {
        !name.hasPrefix(".") && readable.contains((name as NSString).pathExtension.lowercased())
    }

    /// `files`: the folder's readable files and their modification times. `known`: the last state in step.
    public static func plan(members: [Member], files: [String: Double], known: [String: FolderFile]) -> [Action] {
        var actions: [Action] = []
        let memberIDs = Set(members.map(\.id))
        let byID = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var placed = Set<Int64>()
        for (name, entry) in known.sorted(by: { $0.key < $1.key }) {
            placed.insert(entry.item)
            guard let modified = files[name] else {
                if memberIDs.contains(entry.item) { actions.append(.leave(item: entry.item)) }
                continue
            }
            if !memberIDs.contains(entry.item) {
                actions.append(.trash(name: name))
            } else if modified > entry.modified + 0.5 {
                actions.append(.update(item: entry.item, name: name))
            } else if let m = byID[entry.item], m.fingerprint != entry.fingerprint {
                actions.append(.write(item: entry.item, name: name))
            }
        }
        var taken = Set(files.keys).union(known.keys)
        for m in members where !placed.contains(m.id) {
            let name = unique(m.name, taken: taken)
            taken.insert(name)
            actions.append(.write(item: m.id, name: name))
        }
        // Names for new members were chosen to differ from every file there, so these are new from outside.
        for name in files.keys.sorted() where known[name] == nil && isReadable(name) {
            actions.append(.importFile(name: name))
        }
        return actions
    }

    /// "Notes.txt", then "Notes 2.txt", "Notes 3.txt" … (case doesn't matter, as on the Mac's disks).
    public static func unique(_ name: String, taken: Set<String>) -> String {
        let lower = Set(taken.map { $0.lowercased() })
        guard lower.contains(name.lowercased()) else { return name }
        let ext = (name as NSString).pathExtension, base = (name as NSString).deletingPathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            if !lower.contains(candidate.lowercased()) { return candidate }
            n += 1
        }
    }
}
