import CryptoKit
import Foundation
import SQLite3

public enum StoreError: Error, CustomStringConvertible {
    case open(String), sql(String)
    public var description: String {
        switch self { case .open(let m): return "Could not open the history file: \(m)"; case .sql(let m): return m }
    }
}

/// The history on disk: one SQLite file. Item details and small contents load at launch; contents larger than
/// `lazyThreshold` (big pictures) are read only when needed, so a long history of screenshots stays light.
public final class Store {
    public static let lazyThreshold = 256 * 1024
    private var db: OpaquePointer?
    public let url: URL?
    /// When set, contents and every text the user copied or typed are encrypted in the file (AES-GCM).
    private let key: SymmetricKey?
    public var isEncrypted: Bool { key != nil }

    /// `url` nil keeps everything in memory (self-test, previews). `key` encrypts the file's contents.
    public init(url: URL?, key: SymmetricKey? = nil) throws {
        self.url = url
        self.key = key
        if let url { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
        let path = url?.path ?? ":memory:"
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(db); db = nil
            throw StoreError.open(msg)
        }
        try exec("""
            PRAGMA journal_mode=WAL;
            PRAGMA foreign_keys=ON;
            CREATE TABLE IF NOT EXISTS items(
              id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, custom_title TEXT, application TEXT,
              first_copied REAL NOT NULL, last_copied REAL NOT NULL, copies INTEGER NOT NULL,
              pin TEXT, pin_order INTEGER NOT NULL DEFAULT 0, thumbnail BLOB, fingerprint TEXT);
            CREATE TABLE IF NOT EXISTS contents(
              item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE, idx INTEGER NOT NULL,
              type TEXT NOT NULL, data BLOB NOT NULL, PRIMARY KEY(item_id, idx));
            """)
        try migrate()
        if key != nil { try encryptPlainRows() }
    }

    // MARK: Encryption

    static let blobMark = Data("GWE1".utf8)
    static let textMark = "gwe1:"

    func seal(_ d: Data?) -> Data? {
        guard let d, let key, let box = try? AES.GCM.seal(d, using: key), let combined = box.combined else { return d }
        return Store.blobMark + combined
    }

    func open(_ d: Data?) -> Data? {
        guard let d, d.starts(with: Store.blobMark) else { return d }
        guard let key, let box = try? AES.GCM.SealedBox(combined: d.dropFirst(4)), let plain = try? AES.GCM.open(box, using: key) else { return Data() }
        return plain
    }

    func seal(_ t: String?) -> String? {
        guard let t, key != nil, let d = seal(Data(t.utf8)) else { return t }
        return Store.textMark + d.base64EncodedString()
    }

    func open(_ t: String?) -> String? {
        guard let t, t.hasPrefix(Store.textMark) else { return t }
        guard let d = Data(base64Encoded: String(t.dropFirst(Store.textMark.count))), let plain = open(d) else { return "" }
        return String(decoding: plain, as: UTF8.self)
    }

    /// Rows written before encryption was on (or by an older version) are encrypted once.
    private func encryptPlainRows() throws {
        var ids: [Int64] = []
        try query("SELECT id FROM items WHERE title NOT LIKE 'gwe1:%'") { ids.append(sqlite3_column_int64($0, 0)) }
        guard !ids.isEmpty else { return }
        let all = Dictionary(uniqueKeysWithValues: try loadAll().map { ($0.id, $0) })
        for id in ids {
            guard var item = all[id] else { continue }
            item.contents = try contents(of: id); item.isComplete = true
            try update(item, contents: true)
        }
    }

    /// Brings an older history file up to date. Version 2 (M2) adds saved, notes, tags, categories, picture text,
    /// link titles and collections; old items get their category worked out once. Version 3 (M4) adds secrets;
    /// version 4 (M6) adds summaries and ticked checklist lines; version 5 (M7) adds the clipboard log; version 6
    /// (M11) adds where a copy came from (page address, window title); version 7 (M12) adds when an item was last
    /// pasted from the app; version 8 (M13) adds when a rule said to forget it; version 9 (M15) adds the paste log
    /// behind Suggestions (which item was pasted into which app, and when).
    private func migrate() throws {
        var version = 0
        try query("PRAGMA user_version") { version = Int(sqlite3_column_int64($0, 0)) }
        if version < 5 { try migrateTo5() }
        if version < 9 {
            try exec("""
                CREATE TABLE IF NOT EXISTS pastes(item_id INTEGER NOT NULL, app TEXT NOT NULL, at REAL NOT NULL);
                CREATE INDEX IF NOT EXISTS pastes_app ON pastes(app);
                """)
        }
        if version < 10 {
            var cols = Set<String>()
            try query("PRAGMA table_info(collections)") { cols.insert(text($0, 1) ?? "") }
            if !cols.contains("parent") { try exec("ALTER TABLE collections ADD COLUMN parent INTEGER") }
            if !cols.contains("options") { try exec("ALTER TABLE collections ADD COLUMN options TEXT") }
            try exec("PRAGMA user_version = 10")
        }
        guard version < 9 else { return }
        var columns = Set<String>()
        try query("PRAGMA table_info(items)") { columns.insert(text($0, 1) ?? "") }
        try transaction {
            for name in ["source_url", "window_title"] where !columns.contains(name) {
                try exec("ALTER TABLE items ADD COLUMN \(name) TEXT")
            }
            if !columns.contains("pasted_at") { try exec("ALTER TABLE items ADD COLUMN pasted_at REAL NOT NULL DEFAULT 0") }
            if !columns.contains("expires_at") { try exec("ALTER TABLE items ADD COLUMN expires_at REAL NOT NULL DEFAULT 0") }
            try exec("PRAGMA user_version = 10")
        }
    }

    private func migrateTo5() throws {
        var columns = Set<String>()
        try query("PRAGMA table_info(items)") { columns.insert(text($0, 1) ?? "") }
        try transaction {
            for (name, decl) in [("saved", "INTEGER NOT NULL DEFAULT 0"), ("note", "TEXT"), ("tags", "TEXT"), ("category", "TEXT"),
                                 ("image_text", "TEXT"), ("link_title", "TEXT"), ("secret", "TEXT"),
                                 ("summary", "TEXT"), ("checked", "TEXT")] where !columns.contains(name) {
                try exec("ALTER TABLE items ADD COLUMN \(name) \(decl)")
            }
            try exec("""
                CREATE TABLE IF NOT EXISTS collections(
                  id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, symbol TEXT NOT NULL, color TEXT NOT NULL,
                  note TEXT, ord INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE IF NOT EXISTS item_collections(
                  item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                  collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                  PRIMARY KEY(item_id, collection_id));
                CREATE TABLE IF NOT EXISTS log(
                  id INTEGER PRIMARY KEY, at REAL NOT NULL, app TEXT, kind TEXT NOT NULL, length INTEGER NOT NULL,
                  hash TEXT NOT NULL, preview TEXT, flags TEXT, missed INTEGER NOT NULL DEFAULT 0, readers TEXT,
                  restored REAL, secret_kind TEXT);
                PRAGMA user_version = 5;
                """)
        }
        // Categories for items made before version 2.
        var missing: [Int64] = []
        try query("SELECT id FROM items WHERE category IS NULL") { missing.append(sqlite3_column_int64($0, 0)) }
        guard !missing.isEmpty else { return }
        try transaction {
            for id in missing {
                let probe = ClipItem(id: id, contents: try contents(of: id), title: "")
                // (category of an encrypted row is always set already, so `contents` here is plain)
                try run("UPDATE items SET category=? WHERE id=?", [.text(probe.category.rawValue), .int(id)])
            }
        }
    }

    deinit { sqlite3_close(db) }

    // MARK: Clipboard log (M7)

    public func insertLog(_ e: LogEntry) throws {
        try run("INSERT OR REPLACE INTO log(id, at, app, kind, length, hash, preview, flags, missed, readers, restored, secret_kind) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                [.int(e.id), .double(e.at.timeIntervalSinceReferenceDate), .text(e.app), .text(e.kind), .int(Int64(e.length)), .text(e.hash),
                 .text(seal(e.preview)), .text(e.flags.map(\.rawValue).sorted().joined(separator: ",")), .int(Int64(e.missed)),
                 .text(e.readers.isEmpty ? nil : e.readers.joined(separator: "\n")),
                 e.restoredFrom.map { .double($0.timeIntervalSinceReferenceDate) } ?? .text(nil), .text(e.secretKind)])
    }

    /// The newest `limit` log rows, newest first.
    public func loadLog(limit: Int = ClipLogBook.limit) throws -> [LogEntry] {
        var out: [LogEntry] = []
        try query("SELECT id, at, app, kind, length, hash, preview, flags, missed, readers, restored, secret_kind FROM log ORDER BY id DESC LIMIT ?", [.int(Int64(limit))]) { s in
            out.append(LogEntry(id: sqlite3_column_int64(s, 0), at: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(s, 1)),
                                app: text(s, 2), kind: text(s, 3) ?? "text", length: Int(sqlite3_column_int64(s, 4)), hash: text(s, 5) ?? "",
                                preview: open(text(s, 6)),
                                flags: Set((text(s, 7) ?? "").split(separator: ",").compactMap { LogEntry.Flag(rawValue: String($0)) }),
                                missed: Int(sqlite3_column_int64(s, 8)),
                                readers: (text(s, 9) ?? "").split(separator: "\n").map(String.init),
                                restoredFrom: sqlite3_column_type(s, 10) == SQLITE_NULL ? nil : Date(timeIntervalSinceReferenceDate: sqlite3_column_double(s, 10)),
                                secretKind: text(s, 11)))
        }
        return out
    }

    /// Keeps only the newest `keep` rows.
    public func trimLog(keep: Int = ClipLogBook.limit) throws {
        try run("DELETE FROM log WHERE id NOT IN (SELECT id FROM log ORDER BY id DESC LIMIT ?)", [.int(Int64(keep))])
    }

    public func clearLog() throws { try exec("DELETE FROM log") }

    // MARK: Reading

    /// All items, with every content smaller than the lazy threshold (larger ones come back empty and flagged).
    public func loadAll() throws -> [ClipItem] {
        var items: [Int64: ClipItem] = [:]
        var order: [Int64] = []
        try query("SELECT id, title, custom_title, application, first_copied, last_copied, copies, pin, pin_order, thumbnail, fingerprint, saved, note, tags, category, image_text, link_title, secret, summary, checked, source_url, window_title, pasted_at, expires_at FROM items") { s in
            let id = sqlite3_column_int64(s, 0)
            var item = ClipItem(id: id, contents: [], title: open(text(s, 1)) ?? "", customTitle: open(text(s, 2)),
                                application: text(s, 3),
                                firstCopiedAt: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(s, 4)),
                                lastCopiedAt: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(s, 5)),
                                numberOfCopies: Int(sqlite3_column_int64(s, 6)), pin: text(s, 7),
                                pinOrder: Int(sqlite3_column_int64(s, 8)))
            item.thumbnail = open(blob(s, 9))
            item.savedFingerprint = text(s, 10).map(ClipItem.hashed)
            item.saved = sqlite3_column_int64(s, 11) != 0
            item.note = open(text(s, 12))
            item.tags = (open(text(s, 13)) ?? "").split(separator: "\n").map(String.init)
            item.category = text(s, 14).flatMap(Category.init(rawValue:)) ?? .text
            item.imageText = open(text(s, 15))
            item.linkTitle = open(text(s, 16))
            item.secret = text(s, 17)
            item.summary = open(text(s, 18))
            item.checked = Set((text(s, 19) ?? "").split(separator: ",").compactMap { Int($0) })
            item.sourceURL = open(text(s, 20))
            item.windowTitle = open(text(s, 21))
            let pasted = sqlite3_column_double(s, 22)
            item.pastedAt = pasted > 0 ? Date(timeIntervalSinceReferenceDate: pasted) : nil
            let expires = sqlite3_column_double(s, 23)
            item.expiresAt = expires > 0 ? Date(timeIntervalSinceReferenceDate: expires) : nil
            items[id] = item; order.append(id)
        }
        try query("SELECT item_id, collection_id FROM item_collections") { s in
            items[sqlite3_column_int64(s, 0)]?.collections.insert(sqlite3_column_int64(s, 1))
        }
        try query("SELECT item_id, type, CASE WHEN length(data) <= \(Store.lazyThreshold) THEN data END, length(data) FROM contents ORDER BY item_id, idx") { s in
            let id = sqlite3_column_int64(s, 0)
            let data = open(blob(s, 2))
            items[id]?.contents.append(ClipContent(type: text(s, 1) ?? "", data: data ?? Data()))
            if data == nil && sqlite3_column_int64(s, 3) > 0 { items[id]?.isComplete = false }
        }
        return order.compactMap { items[$0] }
    }

    /// The item's full contents (for pasting or previewing an item whose large data wasn't loaded).
    public func contents(of id: Int64) throws -> [ClipContent] {
        var result: [ClipContent] = []
        try query("SELECT type, data FROM contents WHERE item_id = ? ORDER BY idx", [.int(id)]) { s in
            result.append(ClipContent(type: text(s, 0) ?? "", data: open(blob(s, 1)) ?? Data()))
        }
        return result
    }

    // MARK: Writing

    /// Inserts a new item and returns its id.
    @discardableResult
    public func insert(_ item: ClipItem) throws -> Int64 {
        try transaction {
            try run("INSERT INTO items(title, custom_title, application, first_copied, last_copied, copies, pin, pin_order, thumbnail, fingerprint, saved, note, tags, category, image_text, link_title, secret, summary, checked, source_url, window_title, pasted_at, expires_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    values(item))
            let id = sqlite3_last_insert_rowid(db)
            try writeContents(id, item.contents)
            try writeCollections(id, item.collections)
            return id
        }
    }

    /// Updates an item's details; its contents too when `contents` is true.
    public func update(_ item: ClipItem, contents: Bool = false) throws {
        try transaction {
            try run("UPDATE items SET title=?, custom_title=?, application=?, first_copied=?, last_copied=?, copies=?, pin=?, pin_order=?, thumbnail=?, fingerprint=?, saved=?, note=?, tags=?, category=?, image_text=?, link_title=?, secret=?, summary=?, checked=?, source_url=?, window_title=?, pasted_at=?, expires_at=? WHERE id=?",
                    values(item) + [.int(item.id)])
            try run("DELETE FROM item_collections WHERE item_id=?", [.int(item.id)])
            try writeCollections(item.id, item.collections)
            if contents {
                try run("DELETE FROM contents WHERE item_id=?", [.int(item.id)])
                try writeContents(item.id, item.contents)
            }
        }
    }

    public func delete(_ ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try transaction {
            for id in ids {
                try run("DELETE FROM items WHERE id=?", [.int(id)])
                try run("DELETE FROM pastes WHERE item_id=?", [.int(id)])
            }
        }
    }

    /// Bytes used by item contents (shown in Settings › Storage, used by the size limit).
    public func contentBytes() throws -> [Int64: Int] {
        var sizes: [Int64: Int] = [:]
        try query("SELECT item_id, sum(length(data)) FROM contents GROUP BY item_id") { s in
            sizes[sqlite3_column_int64(s, 0)] = Int(sqlite3_column_int64(s, 1))
        }
        return sizes
    }

    /// The formats each item is stored in, with their sizes (without reading the data).
    // MARK: Paste log (M15, rows 5.20, 15.34)

    /// Notes that an item was pasted into an app. Only the last 2000 pastes are kept.
    public func recordPaste(item id: Int64, app: String, at: Date) throws {
        try run("INSERT INTO pastes(item_id, app, at) VALUES(?,?,?)", [.int(id), .text(app), .double(at.timeIntervalSince1970)])
        try exec("DELETE FROM pastes WHERE rowid NOT IN (SELECT rowid FROM pastes ORDER BY at DESC LIMIT 2000)")
    }

    /// Pastes into one app: how often each item went there, and when last.
    public func pasteStats(app: String) throws -> [Int64: PasteStat] {
        var out: [Int64: PasteStat] = [:]
        try query("SELECT item_id, count(*), max(at) FROM pastes WHERE app=? GROUP BY item_id", [.text(app)]) { s in
            out[sqlite3_column_int64(s, 0)] = PasteStat(count: Int(sqlite3_column_int64(s, 1)), last: Date(timeIntervalSince1970: sqlite3_column_double(s, 2)))
        }
        return out
    }

    public func clearPastes() throws { try exec("DELETE FROM pastes") }

    /// The format names of one item, without reading its data.
    public func types(of id: Int64) throws -> [String] {
        var out: [String] = []
        try query("SELECT type FROM contents WHERE item_id = ? ORDER BY idx", [.int(id)]) { s in out.append(text(s, 0) ?? "") }
        return out
    }

    public func contentTypes() throws -> [Int64: [(type: String, bytes: Int)]] {
        var out: [Int64: [(String, Int)]] = [:]
        try query("SELECT item_id, type, length(data) FROM contents ORDER BY item_id, idx") { s in
            let id = sqlite3_column_int64(s, 0)
            let type = sqlite3_column_text(s, 1).map { String(cString: $0) } ?? ""
            out[id, default: []].append((type, Int(sqlite3_column_int64(s, 2))))
        }
        return out
    }

    // MARK: Collections

    public func loadCollections() throws -> [ClipCollection] {
        var result: [ClipCollection] = []
        try query("SELECT id, name, symbol, color, note, ord, parent, options FROM collections ORDER BY ord, id") { s in
            var c = ClipCollection(id: sqlite3_column_int64(s, 0), name: open(text(s, 1)) ?? "", symbol: text(s, 2) ?? "folder",
                                   color: text(s, 3) ?? "#3478F6", note: open(text(s, 4)), order: Int(sqlite3_column_int64(s, 5)))
            if sqlite3_column_type(s, 6) != SQLITE_NULL { c.parent = sqlite3_column_int64(s, 6) }
            if let json = open(text(s, 7)), let o = try? JSONDecoder().decode(ClipCollection.Options.self, from: Data(json.utf8)) { c.options = o }
            result.append(c)
        }
        return result
    }

    @discardableResult
    public func save(_ c: ClipCollection) throws -> Int64 {
        let options = (try? JSONEncoder().encode(c.options)).map { String(decoding: $0, as: UTF8.self) }
        let v: [Value] = [.text(seal(c.name)), .text(c.symbol), .text(c.color), .text(seal(c.note)), .int(Int64(c.order)),
                          c.parent.map { .int($0) } ?? .text(nil), .text(seal(options))]
        if c.id == 0 {
            try run("INSERT INTO collections(name, symbol, color, note, ord, parent, options) VALUES(?,?,?,?,?,?,?)", v)
            return sqlite3_last_insert_rowid(db)
        }
        try run("UPDATE collections SET name=?, symbol=?, color=?, note=?, ord=?, parent=?, options=? WHERE id=?", v + [.int(c.id)])
        return c.id
    }

    public func deleteCollection(_ id: Int64) throws { try run("DELETE FROM collections WHERE id=?", [.int(id)]) }

    // MARK: Backup

    /// Writes a complete copy of the history (items, contents, collections) to a new file. The copy is not
    /// encrypted, so it can be restored on another Mac (whose Keychain has a different key).
    public func backup(to target: URL) throws {
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: target.path + s) }
        let out = try Store(url: target)
        var ids: [Int64: Int64] = [:]
        for c in try loadCollections() { var copy = c; copy.id = 0; ids[c.id] = try out.save(copy) }
        for var item in try loadAll() {
            item.contents = try contents(of: item.id); item.isComplete = true
            item.collections = Set(item.collections.compactMap { ids[$0] })
            try out.insert(item)
        }
        try out.exec("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    /// Reads every item of a backup (or another history file), with all contents, without changing it.
    public static func readBackup(_ source: URL) throws -> (items: [ClipItem], collections: [ClipCollection]) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("grabwell-restore-\(UUID().uuidString).sqlite")
        try FileManager.default.copyItem(at: source, to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = try Store(url: tmp)
        var items = try store.loadAll()
        for i in items.indices where !items[i].isComplete {
            items[i].contents = try store.contents(of: items[i].id); items[i].isComplete = true
        }
        return (items, try store.loadCollections())
    }

    /// Rewrites the history file without the space deleted items left behind (row 10.18).
    public func compact() throws {
        try exec("PRAGMA wal_checkpoint(TRUNCATE)")
        try exec("VACUUM")
    }

    /// Size of the history file on disk.
    public var fileSize: Int {
        guard let url else { return 0 }
        return [url, URL(fileURLWithPath: url.path + "-wal")].reduce(0) {
            $0 + ((try? FileManager.default.attributesOfItem(atPath: $1.path)[.size] as? Int) ?? 0)
        }
    }

    // MARK: SQLite plumbing

    enum Value { case int(Int64), double(Double), text(String?), blob(Data?) }

    private func values(_ item: ClipItem) -> [Value] {
        [.text(seal(item.title)), .text(seal(item.customTitle)), .text(item.application),
         .double(item.firstCopiedAt.timeIntervalSinceReferenceDate), .double(item.lastCopiedAt.timeIntervalSinceReferenceDate),
         .int(Int64(item.numberOfCopies)), .text(item.pin), .int(Int64(item.pinOrder)), .blob(seal(item.thumbnail)),
         .text(item.isComplete ? item.computedFingerprint : item.savedFingerprint),
         .int(item.saved ? 1 : 0), .text(seal(item.note)), .text(seal(item.tags.isEmpty ? nil : item.tags.joined(separator: "\n"))),
         .text(item.category.rawValue), .text(seal(item.imageText)), .text(seal(item.linkTitle)), .text(item.secret),
         .text(seal(item.summary)), .text(item.checked.isEmpty ? nil : item.checked.sorted().map(String.init).joined(separator: ",")),
         .text(seal(item.sourceURL)), .text(seal(item.windowTitle)),
         .double(item.pastedAt?.timeIntervalSinceReferenceDate ?? 0),
         .double(item.expiresAt?.timeIntervalSinceReferenceDate ?? 0)]
    }

    private func writeCollections(_ id: Int64, _ ids: Set<Int64>) throws {
        for c in ids.sorted() {
            try run("INSERT OR IGNORE INTO item_collections(item_id, collection_id) SELECT ?, id FROM collections WHERE id=?", [.int(id), .int(c)])
        }
    }

    private func writeContents(_ id: Int64, _ contents: [ClipContent]) throws {
        for (i, c) in contents.enumerated() {
            try run("INSERT INTO contents(item_id, idx, type, data) VALUES(?,?,?,?)", [.int(id), .int(Int64(i)), .text(c.type), .blob(seal(c.data))])
        }
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do { let r = try body(); try exec("COMMIT"); return r } catch { try? exec("ROLLBACK"); throw error }
    }

    func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let m = err.map { String(cString: $0) } ?? "SQL error"; sqlite3_free(err); throw StoreError.sql(m)
        }
    }

    private func prepare(_ sql: String, _ args: [Value]) throws -> OpaquePointer? {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { throw StoreError.sql(String(cString: sqlite3_errmsg(db))) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case .int(let v): sqlite3_bind_int64(s, n, v)
            case .double(let v): sqlite3_bind_double(s, n, v)
            case .text(let v): if let v { sqlite3_bind_text(s, n, v, -1, transient) } else { sqlite3_bind_null(s, n) }
            case .blob(let v):
                if let v { v.withUnsafeBytes { _ = sqlite3_bind_blob(s, n, $0.baseAddress, Int32($0.count), transient) } }
                else { sqlite3_bind_null(s, n) }
            }
        }
        return s
    }

    private func run(_ sql: String, _ args: [Value] = []) throws {
        let s = try prepare(sql, args); defer { sqlite3_finalize(s) }
        guard sqlite3_step(s) == SQLITE_DONE else { throw StoreError.sql(String(cString: sqlite3_errmsg(db))) }
    }

    private func query(_ sql: String, _ args: [Value] = [], row: (OpaquePointer?) throws -> Void) throws {
        let s = try prepare(sql, args); defer { sqlite3_finalize(s) }
        while true {
            let rc = sqlite3_step(s)
            if rc == SQLITE_ROW { try row(s) } else if rc == SQLITE_DONE { break } else { throw StoreError.sql(String(cString: sqlite3_errmsg(db))) }
        }
    }
}

private func text(_ s: OpaquePointer?, _ i: Int32) -> String? {
    sqlite3_column_type(s, i) == SQLITE_NULL ? nil : sqlite3_column_text(s, i).map { String(cString: $0) }
}

private func blob(_ s: OpaquePointer?, _ i: Int32) -> Data? {
    guard sqlite3_column_type(s, i) != SQLITE_NULL else { return nil }
    let n = Int(sqlite3_column_bytes(s, i))
    guard n > 0, let p = sqlite3_column_blob(s, i) else { return Data() }
    return Data(bytes: p, count: n)
}
