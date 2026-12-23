import Foundation
import SQLite3

/// Brings the user's history across from Maccy (its own file on this Mac, opened read-only and never changed).
public enum MaccyImport {
    /// Where Maccy keeps its history: the App Store build (sandboxed) or the downloaded build.
    public static var candidateURLs: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy/Storage.sqlite"),
            home.appendingPathComponent("Library/Application Support/Maccy/Storage.sqlite"),
        ]
    }

    /// The first Maccy history file that exists (macOS may still refuse to let us read it).
    public static func findStore() -> URL? { candidateURLs.first { FileManager.default.fileExists(atPath: $0.path) } }

    public enum Failure: Error, CustomStringConvertible {
        case notReadable(String), notMaccy
        public var description: String {
            switch self {
            case .notReadable(let m): return "The Maccy history couldn't be read (\(m)). If macOS asked about access to other apps' data, allow it and try again."
            case .notMaccy: return "This file doesn't look like a Maccy history."
            }
        }
    }

    /// Reads every Maccy item: contents, dates, copy count, source app, pin letter and title.
    public static func read(_ url: URL) throws -> [ClipItem] {
        var db: OpaquePointer?
        let uri = "file:\(url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path)?mode=ro&immutable=1"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            let m = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"; sqlite3_close(db)
            throw Failure.notReadable(m)
        }
        defer { sqlite3_close(db) }
        func columns(_ table: String) -> Set<String> {
            var s: OpaquePointer?; var names = Set<String>()
            guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &s, nil) == SQLITE_OK else { return names }
            while sqlite3_step(s) == SQLITE_ROW { if let c = sqlite3_column_text(s, 1) { names.insert(String(cString: c)) } }
            sqlite3_finalize(s); return names
        }
        let itemCols = columns("ZHISTORYITEM"), contentCols = columns("ZHISTORYITEMCONTENT")
        guard itemCols.isSuperset(of: ["Z_PK", "ZTITLE", "ZFIRSTCOPIEDAT", "ZLASTCOPIEDAT", "ZNUMBEROFCOPIES"]),
              contentCols.isSuperset(of: ["ZITEM", "ZTYPE", "ZVALUE"]) else {
            if itemCols.isEmpty { throw Failure.notReadable(String(cString: sqlite3_errmsg(db))) }
            throw Failure.notMaccy
        }
        let app = itemCols.contains("ZAPPLICATION") ? "ZAPPLICATION" : "NULL"
        let pin = itemCols.contains("ZPIN") ? "ZPIN" : "NULL"
        var items: [Int64: ClipItem] = [:], order: [Int64] = []
        var s: OpaquePointer?
        sqlite3_prepare_v2(db, "SELECT Z_PK, ZTITLE, \(app), ZFIRSTCOPIEDAT, ZLASTCOPIEDAT, ZNUMBEROFCOPIES, \(pin) FROM ZHISTORYITEM", -1, &s, nil)
        while sqlite3_step(s) == SQLITE_ROW {
            let id = sqlite3_column_int64(s, 0)
            items[id] = ClipItem(id: 0, contents: [], title: str(s, 1) ?? "", application: str(s, 2),
                                 firstCopiedAt: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(s, 3)),
                                 lastCopiedAt: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(s, 4)),
                                 numberOfCopies: max(1, Int(sqlite3_column_int64(s, 5))), pin: str(s, 6))
            order.append(id)
        }
        sqlite3_finalize(s)
        sqlite3_prepare_v2(db, "SELECT ZITEM, ZTYPE, ZVALUE FROM ZHISTORYITEMCONTENT ORDER BY Z_PK", -1, &s, nil)
        while sqlite3_step(s) == SQLITE_ROW {
            let id = sqlite3_column_int64(s, 0)
            guard let type = str(s, 1), sqlite3_column_type(s, 2) != SQLITE_NULL else { continue }
            let n = Int(sqlite3_column_bytes(s, 2))
            guard n > 0, let p = sqlite3_column_blob(s, 2) else { continue }
            items[id]?.contents.append(ClipContent(type: type, data: Data(bytes: p, count: n)))
        }
        sqlite3_finalize(s)
        return order.compactMap { items[$0] }.filter { !$0.contents.isEmpty }.map { item in
            var i = item
            if i.title.isEmpty { i.title = ClipItem.makeTitle(i.contents) }
            return i
        }
    }

    /// Adds imported items to the history. Repeats merge with what's already there; pins keep their letter when
    /// it's free and allowed, otherwise get a free one. Returns how many items were added or merged.
    @discardableResult
    public static func merge(_ imported: [ClipItem], into history: History) throws -> Int {
        var count = 0
        for var item in imported.sorted(by: { $0.lastCopiedAt < $1.lastCopiedAt }) {
            let wanted = item.pin
            item.pin = nil
            let added = try history.add(item)
            if wanted != nil, !added.isPinned {
                let used = Set(history.items.compactMap(\.pin))
                let letter = wanted.flatMap { History.pinLetters.contains($0) && !used.contains($0) ? $0 : nil }
                try? history.togglePin(added.id, letter: letter)
            }
            count += 1
        }
        return count
    }
}

private func str(_ s: OpaquePointer?, _ i: Int32) -> String? {
    sqlite3_column_type(s, i) == SQLITE_NULL ? nil : sqlite3_column_text(s, i).map { String(cString: $0) }
}
