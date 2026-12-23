import XCTest
@testable import ClipCore

private func item(_ s: String, id: Int64 = 0, at: Date = Date()) -> ClipItem {
    ClipItem(id: id, contents: [ClipContent(type: ClipType.plainText, data: Data(s.utf8))], firstCopiedAt: at)
}

final class M12QueueTests: XCTestCase {
    func testQueueEditing() {
        var q = PasteQueue([item("a", id: 1), item("b", id: 2), item("c", id: 3)])
        q.advance()
        XCTAssertEqual(q.remaining.map(\.id), [2, 3])
        XCTAssertTrue(q.append(item("d", id: 4)))
        XCTAssertFalse(q.append(item("b", id: 2)), "an item already waiting isn't added twice")
        XCTAssertTrue(q.append(item("a", id: 1)), "one already pasted can wait again")
        XCTAssertEqual(q.remaining.map(\.id), [2, 3, 4, 1])
        q.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
        XCTAssertEqual(q.remaining.map(\.id), [1, 2, 3, 4])
        q.move(fromOffsets: IndexSet(integer: 0), toOffset: 4)
        XCTAssertEqual(q.remaining.map(\.id), [2, 3, 4, 1])
        q.reverse()
        XCTAssertEqual(q.remaining.map(\.id), [1, 4, 3, 2])
        XCTAssertEqual(q.current?.id, 1)
        XCTAssertEqual(q.remove(id: 4)?.id, 4)
        XCTAssertNil(q.remove(id: 4))
        XCTAssertEqual(q.remaining.map(\.id), [1, 3, 2])
        XCTAssertEqual(q.position.1, 4, "the count includes the one already pasted")
    }

    func testPasteSequence() {
        var s = PasteSequence()
        let t0 = Date()
        var order: [Int64] = [3, 2, 1]
        XCTAssertEqual(s.next(newestFirst: order, timeout: 60, now: t0), 3)
        order = [2, 3, 1]   // pasting moved 2 up: the sequence keeps its own order
        XCTAssertEqual(s.next(newestFirst: order, timeout: 60, now: t0 + 5), 2)
        XCTAssertEqual(s.position.0, 2)
        XCTAssertEqual(s.next(newestFirst: order, timeout: 60, now: t0 + 10), 1)
        XCTAssertNil(s.next(newestFirst: order, timeout: 60, now: t0 + 11), "the end: nothing older")
        XCTAssertFalse(s.isRunning)
        XCTAssertEqual(s.next(newestFirst: order, timeout: 60, now: t0 + 12), 2, "then it starts over from the newest")
        XCTAssertEqual(s.next(newestFirst: order, timeout: 60, now: t0 + 100), 2, "after the timeout it starts over")
        XCTAssertEqual(s.next(newestFirst: order, timeout: 0, now: t0 + 10_000), 3, "0 = no timeout")
        s.reset()
        XCTAssertEqual(s.next(newestFirst: [9], timeout: 0, now: t0), 9)
    }

    func testRepeatPressAndOpenSelection() {
        var r = RepeatPress(window: 0.4)
        let t = Date()
        XCTAssertFalse(r.press(at: t))
        XCTAssertTrue(r.press(at: t + 0.3))
        XCTAssertFalse(r.press(at: t + 0.5), "a third press starts a new pair")
        XCTAssertFalse(r.press(at: t + 1.2))
        let ids: [Int64] = [10, 11, 5, 4, 3]   // two pins, then the newest copies
        XCTAssertNil(OpenSelection.newest.index(in: ids, firstUnpinned: 2, remembered: nil))
        XCTAssertEqual(OpenSelection.second.index(in: ids, firstUnpinned: 2, remembered: nil), 3)
        XCTAssertEqual(OpenSelection.second.index(in: [5], firstUnpinned: 0, remembered: nil), 0)
        XCTAssertEqual(OpenSelection.afterLastPasted.index(in: ids, firstUnpinned: 2, remembered: 3), 4)
        XCTAssertNil(OpenSelection.lastHighlighted.index(in: ids, firstUnpinned: 2, remembered: 99), "gone: the default")
        XCTAssertEqual(ExtraClipboards.normalized([7]), [7, 0, 0, 0, 0])
        XCTAssertEqual(ExtraClipboards.normalized(Array(1...9)).count, 5)
    }

    func testAppendNewestAndPastedMark() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-m12-\(UUID().uuidString).sqlite")
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + s) } }
        let t = Date()
        do {
            let h = try History(store: Store(url: url), settings: Settings())
            try h.add(item("first line", at: t))
            try h.add(item("second line", at: t + 1))
            let joined = try XCTUnwrap(h.appendNewest(separator: "\n", now: t + 2))
            XCTAssertEqual(joined.plainText, "first line\nsecond line")
            XCTAssertEqual(h.items.count, 1, "the newest copy went into the one before")
            var pic = ClipItem(contents: [ClipContent(type: ClipType.png, data: Data([1, 2, 3]))], firstCopiedAt: t + 3)
            pic = try h.add(pic)
            XCTAssertNil(try h.appendNewest(separator: "\n", now: t + 4), "a picture isn't joined")
            var used = try XCTUnwrap(h.item(joined.id))
            used.pastedAt = t + 5
            try h.update(used)
        }
        let again = try History(store: Store(url: url), settings: Settings())
        let back = try XCTUnwrap(again.items.first { $0.plainText == "first line\nsecond line" })
        XCTAssertEqual(back.pastedAt?.timeIntervalSinceReferenceDate ?? 0, (t + 5).timeIntervalSinceReferenceDate, accuracy: 0.001)
        let f = QueryFilter.parse("is:pasted")
        XCTAssertTrue(f.matches(back, appName: { _ in nil }, collectionName: { _ in nil }))
        let un = QueryFilter.parse("is:unpasted")
        XCTAssertEqual(again.items.filter { un.matches($0, appName: { _ in nil }, collectionName: { _ in nil }) }.count, 1)
    }

    func testExtraClipboardItemsAreNotTrimmed() throws {
        var s = Settings()
        s.historyLimit = 1
        let h = try History(store: Store(url: nil), settings: Settings())
        let t = Date()
        let kept = try h.add(item("in clipboard 1", at: t))
        try h.add(item("newer", at: t + 1))
        try h.add(item("newest", at: t + 2))
        s.extraClipboards = [kept.id]
        h.settings = s
        try h.trim()
        XCTAssertNotNil(h.item(kept.id), "an extra clipboard's item stays")
        XCTAssertEqual(h.items.count, 2)
    }
}
