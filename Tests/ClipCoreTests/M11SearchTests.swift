import XCTest
@testable import ClipCore

private func item(_ s: String, at: Date = Date(), app: String? = nil) -> ClipItem {
    ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(s.utf8))], application: app, firstCopiedAt: at)
}

final class M11SearchTests: XCTestCase {
    func testSyntax() {
        XCTAssertFalse(QuerySyntax.uses("plain words here"))
        XCTAssertFalse(QuerySyntax.uses("e-mail $64.20"))
        XCTAssertTrue(QuerySyntax.uses("\"exact words\""))
        XCTAssertTrue(QuerySyntax.uses("apple -pie"))
        XCTAssertTrue(QuerySyntax.uses("tea OR coffee"))
        XCTAssertTrue(QuerySyntax.uses("inv*"))
        let items = ["Apple pie recipe", "apple crumble", "Coffee notes\nwith tea", "the tea time", "Café menu", "invoice 42"].map { item($0) }
        func found(_ q: String) -> [String] { Search.run(q, in: items, mode: .exact).compactMap(\.item.plainText) }
        XCTAssertEqual(found("apple -pie"), ["apple crumble"])
        XCTAssertEqual(found("apple NOT crumble"), ["Apple pie recipe"])
        XCTAssertEqual(found("\"pie recipe\""), ["Apple pie recipe"])
        XCTAssertEqual(found("\"recipe pie\""), [])
        XCTAssertEqual(found("crumble OR recipe"), ["Apple pie recipe", "apple crumble"])
        XCTAssertEqual(found("^with"), ["Coffee notes\nwith tea"])
        XCTAssertEqual(found("notes$"), ["Coffee notes\nwith tea"])
        XCTAssertEqual(found("inv*42"), ["invoice 42"])
        XCTAssertEqual(found("+cafe"), ["Café menu"], "accents are ignored")
        let hit = Search.run("\"pie recipe\"", in: items, mode: .fuzzy).first
        XCTAssertEqual(hit?.ranges, [NSRange(location: 6, length: 10)], "the phrase is highlighted, in any search mode")
        let q = QuerySyntax.parse("a b OR c -d NOT \"e f\"")
        XCTAssertEqual(q.must.map { $0.map(\.text) }, [["a"], ["b", "c"]])
        XCTAssertEqual(q.not.map(\.text), ["d", "e f"])
    }

    func testLayouts() {
        // Two made-up layouts sharing key numbers: key 1 types q / й, key 2 types w / ц.
        let us: [Character: Int] = ["q": 1, "w": 2, " ": 9]
        let ru: [Character: Int] = ["й": 1, "ц": 2, " ": 9]
        XCTAssertEqual(LayoutSwap.alternatives("йц", layouts: [us, ru]), ["qw"])
        XCTAssertEqual(LayoutSwap.alternatives("qw w", layouts: [us, ru]), ["йц ц"])
        XCTAssertEqual(LayoutSwap.alternatives("qw", layouts: [us]), [], "one layout: nothing to swap")
    }

    func testFilters() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-12-18T10:00:00Z")!
        let f = QueryFilter.parse("date:2026-12-01..2026-12-10 device:iphone site:example.com hello", now: now, calendar: cal)
        XCTAssertEqual(f.since, ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"))
        XCTAssertEqual(f.until, ISO8601DateFormatter().date(from: "2026-12-11T00:00:00Z"))
        XCTAssertEqual(f.otherDevice, true)
        XCTAssertEqual(f.sites, ["example.com"])
        XCTAssertEqual(f.text, "hello")
        XCTAssertEqual(QueryFilter.parse("date:2026-12-05", now: now, calendar: cal).until, ISO8601DateFormatter().date(from: "2026-12-06T00:00:00Z"))
        XCTAssertEqual(QueryFilter.parse("date:nonsense", now: now, calendar: cal).text, "date:nonsense")
        var phone = item("from phone", at: ISO8601DateFormatter().date(from: "2026-12-03T00:00:00Z")!, app: QueryFilter.iCloudSource)
        phone.sourceURL = "https://www.example.com/page"
        XCTAssertTrue(f.matches(phone, appName: { _ in nil }, collectionName: { _ in nil }))
        phone.application = "com.apple.Safari"
        XCTAssertFalse(f.matches(phone, appName: { _ in nil }, collectionName: { _ in nil }))
    }

    func testCleanUp() {
        let now = Date()
        var a = item("Hello  World", at: now.addingTimeInterval(-100 * 86_400)); a.id = 1
        var b = item("hello world", at: now); b.id = 2
        var c = item("x", at: now); c.id = 3
        var d = item("x", at: now.addingTimeInterval(-10)); d.id = 4; d.saved = true
        let all = [a, b, c, d]
        var crit = CleanUpCriteria()
        XCTAssertEqual(CleanUp.find(all, sizes: [:], crit), [], "no criterion finds nothing")
        crit.duplicates = true
        XCTAssertEqual(CleanUp.find(all, sizes: [:], crit).map(\.id), [1], "the older copy, not the saved one")
        crit = CleanUpCriteria(); crit.shorterThan = 3
        XCTAssertEqual(CleanUp.find(all, sizes: [:], crit).map(\.id), [3])
        crit.includeKept = true
        XCTAssertEqual(CleanUp.find(all, sizes: [:], crit).map(\.id), [3, 4])
        crit = CleanUpCriteria(); crit.olderThanDays = 30
        XCTAssertEqual(CleanUp.find(all, sizes: [:], crit).map(\.id), [1])
        crit = CleanUpCriteria(); crit.largerThanKB = 1
        XCTAssertEqual(CleanUp.find(all, sizes: [2: 5000], crit).map(\.id), [2])
    }

    func testTrimPreviewArchiveAndRestore() throws {
        var s = Settings()
        s.historyLimit = 0
        let h = try History(store: Store(url: nil), settings: s)
        for i in 0..<5 { try h.add(item("item \(i)", at: Date().addingTimeInterval(Double(i)))) }
        var lower = s; lower.historyLimit = 2
        XCTAssertEqual(h.wouldTrim(with: lower), 3)
        XCTAssertEqual(h.items.count, 5, "asking changes nothing")
        var trimmed: [String] = []
        h.onTrim = { trimmed += $0.compactMap(\.plainText) }
        h.settings = lower
        try h.trim()
        XCTAssertEqual(Set(trimmed), ["item 0", "item 1", "item 2"])
        let gone = h.items.first!
        var full = h.complete(gone)
        full.windowTitle = "Window"
        try h.delete([gone.id])
        let back = try h.restore([full])
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(h.item(back[0])?.windowTitle, "Window")
        XCTAssertEqual(try h.restore([full]), [], "restoring twice adds nothing")
    }

    func testSourceDetailsSurviveTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-m11-\(UUID().uuidString).sqlite")
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + s) } }
        do {
            let h = try History(store: Store(url: url), settings: Settings())
            var it = item("page text")
            it.sourceURL = "https://example.com/a"; it.windowTitle = "Example — Safari"
            try h.add(it)
            try h.store.compact()
        }
        let again = try History(store: Store(url: url), settings: Settings())
        XCTAssertEqual(again.items.first?.sourceURL, "https://example.com/a")
        XCTAssertEqual(again.items.first?.windowTitle, "Example — Safari")
        XCTAssertEqual(Search.run("Safari", in: again.items, mode: .exact).count, 1, "the window title is searched")
    }
}
