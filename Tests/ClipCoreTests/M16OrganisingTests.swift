import XCTest
@testable import ClipCore

private func item(_ s: String, app: String? = nil, at: Date) -> ClipItem {
    ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(s.utf8))], application: app, firstCopiedAt: at)
}

final class M16OrganisingTests: XCTestCase {
    func testCollections() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("m16-\(UUID().uuidString).sqlite")
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + s) } }
        let h = try History(store: Store(url: url), settings: Settings())
        let t0 = Date()
        let a = try h.add(item("https://apple.com", app: "com.apple.Safari", at: t0))
        let b = try h.add(item("plain words", at: t0.addingTimeInterval(1)))
        let c = try h.add(item("https://example.org", at: t0.addingTimeInterval(2)))

        // Nested (6.14)
        let work = try h.saveCollection(ClipCollection(name: "Work"))
        var inv = ClipCollection(name: "Invoices"); inv.parent = work.id
        let invoices = try h.saveCollection(inv)
        var deep = ClipCollection(name: "2026"); deep.parent = invoices.id
        let y = try h.saveCollection(deep)
        let home = try h.saveCollection(ClipCollection(name: "Home"))
        XCTAssertEqual(h.collectionTree().map { "\($0.collection.name):\($0.depth)" }, ["Work:0", "Invoices:1", "2026:2", "Home:0"])
        XCTAssertEqual(h.descendants(of: work.id), [work.id, invoices.id, y.id])
        XCTAssertEqual(h.path(of: y.id), "Work › Invoices › 2026")

        // Smart (6.12)
        var links = ClipCollection(name: "Links"); links.smartQuery = "type:link"
        let smart = try h.saveCollection(links)
        XCTAssertEqual(h.members(of: smart.id).map(\.id), [c.id, a.id])
        var safari = links; safari.id = 0; safari.smartQuery = "app:com.apple.Safari"
        let s2 = try h.saveCollection(safari)
        XCTAssertEqual(h.members(of: s2.id).map(\.id), [a.id])

        // Manual order (6.13)
        for it in [a, b, c] { var x = h.item(it.id)!; x.collections.insert(work.id); try h.update(x) }
        XCTAssertEqual(h.members(of: work.id).map(\.id), [c.id, b.id, a.id])
        try h.moveMember(a.id, in: work.id, to: 0)
        XCTAssertEqual(h.members(of: work.id).map(\.id), [a.id, c.id, b.id])
        let d = try h.add(item("newcomer", at: t0.addingTimeInterval(3)))
        var dx = h.item(d.id)!; dx.collections.insert(work.id); try h.update(dx)
        XCTAssertEqual(h.members(of: work.id).map(\.id), [d.id, a.id, c.id, b.id], "new members come first")

        // Limits (6.16)
        var w = h.collection(work.id)!; w.limit = 2
        _ = try h.saveCollection(w)
        XCTAssertEqual(try h.enforceCollectionLimits(), 2)
        XCTAssertEqual(Set(h.members(of: work.id).map(\.id)), [d.id, c.id], "only the newest stay")
        XCTAssertNotNil(h.item(a.id), "…and the others stay in the history")

        // It all survives a reopen.
        let again = try History(store: Store(url: url), settings: Settings())
        XCTAssertEqual(again.collection(y.id)?.parent, invoices.id)
        XCTAssertEqual(again.collection(smart.id)?.smartQuery, "type:link")
        XCTAssertEqual(again.collection(work.id)?.limit, 2)
        XCTAssertEqual(again.collection(work.id)?.manualOrder?.first, a.id)

        // Deleting a parent moves its children up.
        try h.deleteCollection(invoices.id)
        XCTAssertEqual(h.collection(y.id)?.parent, work.id)

        // Memory only (6.16)
        var m = ClipCollection(name: "Scratch"); m.memoryOnly = true
        let scratch = try h.saveCollection(m)
        var bx = h.item(b.id)!; bx.collections = [scratch.id]; try h.update(bx)
        var ax = h.item(a.id)!; ax.collections = [scratch.id, home.id]; try h.update(ax)
        XCTAssertEqual(try h.dropMemoryOnlyItems(), 1)
        XCTAssertNil(h.item(b.id)); XCTAssertNotNil(h.item(a.id), "an item also in a normal collection stays")

        // Backups from before M16 still read.
        let old = ##"{"id":3,"name":"Old","symbol":"folder","color":"#000000","order":1}"##
        let decoded = try JSONDecoder().decode(ClipCollection.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.name, "Old"); XCTAssertNil(decoded.parent); XCTAssertFalse(decoded.isSmart)
    }

    func testDuplicateTagsProfiles() throws {
        let h = try History(store: Store(url: nil), settings: Settings())
        let t0 = Date()
        var orig = item("hello", at: t0); orig.tags = ["work", "todo"]
        let a = try h.add(orig)
        try h.togglePin(a.id)
        let copy = try h.duplicate(a.id, now: t0.addingTimeInterval(5))!
        XCTAssertNotEqual(copy.id, a.id)
        XCTAssertEqual(copy.plainText, "hello"); XCTAssertEqual(copy.customTitle, "hello copy"); XCTAssertNil(copy.pin)
        XCTAssertEqual(copy.tags, ["work", "todo"])
        XCTAssertEqual(h.items.count, 2)

        var other = item("other", at: t0.addingTimeInterval(1)); other.tags = ["Todo-Later", "todo"]
        _ = try h.add(other)
        XCTAssertEqual(h.tagCounts().map { "\($0.tag)=\($0.count)" }, ["Todo-Later=1", "todo=3", "work=2"])
        XCTAssertEqual(try h.renameTag("work", to: "Office Stuff"), 2)
        XCTAssertEqual(h.item(a.id)?.tags, ["office-stuff", "todo"])
        XCTAssertEqual(try h.renameTag("Todo-Later", to: "todo"), 1, "renaming to an existing tag merges")
        XCTAssertEqual(h.items.first { $0.plainText == "other" }?.tags, ["todo"])
        XCTAssertEqual(try h.deleteTag("todo"), 3)
        XCTAssertEqual(h.tagCounts().map(\.tag), ["office-stuff"])

        XCTAssertEqual(Profiles.fileName(for: ""), "History.sqlite")
        XCTAssertEqual(Profiles.fileName(for: "Work Stuff!"), "History-work-stuff.sqlite")
        XCTAssertEqual(Profiles.fileName(for: "!!"), "History.sqlite")
        var s = Settings(); s.profiles = ["Work"]; s.activeProfile = "Work"; s.tagColors = ["todo": "#FF0000"]
        let back = Settings.decode(s.encoded())
        XCTAssertEqual(back.profiles, ["Work"]); XCTAssertEqual(back.activeProfile, "Work"); XCTAssertEqual(back.tagColors["todo"], "#FF0000")
    }
}
