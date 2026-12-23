import XCTest
@testable import ClipCore

final class M18LocksTests: XCTestCase {
    func testRelock() {
        let t = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(LockPolicy.shouldRelock(leftAt: nil, now: t, minutes: 3), "not while in use")
        XCTAssertFalse(LockPolicy.shouldRelock(leftAt: t, now: t.addingTimeInterval(179), minutes: 3))
        XCTAssertTrue(LockPolicy.shouldRelock(leftAt: t, now: t.addingTimeInterval(180), minutes: 3))
        XCTAssertFalse(LockPolicy.shouldRelock(leftAt: t, now: t.addingTimeInterval(99_999), minutes: 0), "0 = only at sleep or Lock Now")
    }

    func testHiddenItems() {
        var a = ClipItem(id: 1, contents: []); a.collections = [10]
        var b = ClipItem(id: 2, contents: []); b.collections = [11]
        let c = ClipItem(id: 3, contents: [])
        var locked = ClipCollection(id: 10, name: "Bank"); locked.locked = true
        var smart = ClipCollection(id: 11, name: "Links"); smart.locked = true; smart.smartQuery = "type:link"
        XCTAssertEqual(LockPolicy.hiddenItems([a, b, c], collections: [locked, smart]), [1], "smart collections can't be locked")
        XCTAssertEqual(LockPolicy.hiddenItems([a, b, c], collections: [ClipCollection(id: 10, name: "Open")]), [])
    }

    func testOptionsFromM16StillRead() throws {
        let old = #"{"limit":5,"memoryOnly":true,"apps":["com.apple.mail"]}"#
        let o = try JSONDecoder().decode(ClipCollection.Options.self, from: Data(old.utf8))
        XCTAssertEqual(o.limit, 5)
        XCTAssertFalse(o.locked)
        XCTAssertNil(o.folder)
        var c = ClipCollection(name: "X"); c.locked = true; c.folder = "/tmp/x"; c.folderFiles = ["a.txt": FolderFile(item: 4, modified: 1, fingerprint: "f")]
        var back = ClipCollection(name: "Y"); back.options = try JSONDecoder().decode(ClipCollection.Options.self, from: JSONEncoder().encode(c.options))
        XCTAssertEqual([back.locked, back.folder == "/tmp/x", back.folderFiles["a.txt"]?.item == 4], [true, true, true])
    }

    func testFolderPlan() {
        let m = { (id: Int64, fp: String, name: String) in FolderSync.Member(id: id, fingerprint: fp, name: name) }
        // A first sync: members are written, files there become items, other files are left alone.
        let first = FolderSync.plan(members: [m(1, "a", "Notes.txt"), m(2, "b", "Notes.txt")],
                                    files: ["Notes.txt": 5, "photo.png": 6, "report.pdf": 7, ".DS_Store": 8], known: [:])
        XCTAssertEqual(first, [.write(item: 1, name: "Notes 2.txt"), .write(item: 2, name: "Notes 3.txt"),
                               .importFile(name: "Notes.txt"), .importFile(name: "photo.png")])
        let known = ["Notes 2.txt": FolderFile(item: 1, modified: 10, fingerprint: "a"),
                     "Notes 3.txt": FolderFile(item: 2, modified: 10, fingerprint: "b"),
                     "x.txt": FolderFile(item: 3, modified: 10, fingerprint: "c")]
        // In step: nothing to do.
        XCTAssertEqual(FolderSync.plan(members: [m(1, "a", "N.txt"), m(2, "b", "N.txt"), m(3, "c", "x.txt")],
                                       files: ["Notes 2.txt": 10, "Notes 3.txt": 10.2, "x.txt": 10], known: known), [])
        // Edited on disk, changed in the app, removed from the folder, and taken out of the collection.
        let plan = FolderSync.plan(members: [m(1, "a2", "N.txt"), m(3, "c", "x.txt")],
                                   files: ["Notes 2.txt": 20, "Notes 3.txt": 10], known: known)
        XCTAssertEqual(plan, [.update(item: 1, name: "Notes 2.txt"), .trash(name: "Notes 3.txt"), .leave(item: 3)],
                       "the file wins when both changed")
        XCTAssertEqual(FolderSync.unique("a.TXT", taken: ["A.txt", "a 2.txt"]), "a 3.TXT")
    }

    func testCLIHidesLockedItems() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("m18-\(UUID().uuidString).sqlite")
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + s) } }
        let h = try History(store: Store(url: url), settings: Settings())
        let a = try h.add(ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("bank pin note".utf8))], firstCopiedAt: Date(timeIntervalSince1970: 1)))
        _ = try h.add(ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("hello".utf8))], firstCopiedAt: Date(timeIntervalSince1970: 2)))
        let (list, _) = CLIService.handle(CLIRequest("list"), history: h, settings: Settings(), hidden: [a.id])
        XCTAssertEqual(list.items?.map(\.title), ["hello"])
        let (get, _) = CLIService.handle(CLIRequest("get", item: "#\(a.id)"), history: h, settings: Settings(), hidden: [a.id])
        XCTAssertFalse(get.ok, "a hidden item can't be fetched by its id either")
    }
}
