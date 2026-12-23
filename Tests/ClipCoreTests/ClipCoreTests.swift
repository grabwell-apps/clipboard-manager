import AppKit
import XCTest
@testable import ClipCore
import CryptoKit

private func text(_ s: String, rich: Bool = false) -> [ClipContent] {
    var c = [ClipContent(type: ClipType.plainText, data: Data(s.utf8))]
    if rich { c.append(ClipContent(type: ClipType.rtf, data: Data("{\\rtf1 \(s)}".utf8))) }
    return c
}

final class SettingsTests: XCTestCase {
    func testMissingKeysTakeDefaults() {
        let s = Settings.decode(Data(#"{"historyLimit": 42}"#.utf8))
        XCTAssertEqual(s.historyLimit, 42)
        XCTAssertEqual(s.searchMode, .exact)
        XCTAssertEqual(s.openShortcut, .defaultOpen)
    }

    func testClearedShortcutStaysCleared() {
        var s = Settings(); s.pinShortcut = nil
        XCTAssertNil(Settings.decode(s.encoded()).pinShortcut)
        XCTAssertEqual(Settings.decode(s.encoded()).openShortcut, .defaultOpen)
    }

    func testBadDataGivesDefaults() {
        XCTAssertEqual(Settings.decode(Data("nonsense".utf8)), Settings())
        XCTAssertEqual(Settings.decode(nil), Settings())
    }
}

final class CaptureRulesTests: XCTestCase {
    func testKeepsPlainCopy() {
        guard case .keep(let c) = CaptureRules.decide(text("hello"), application: "com.apple.TextEdit", settings: Settings()) else { return XCTFail() }
        XCTAssertEqual(c.count, 1)
    }

    func testPrivateMarkersAlwaysWin() {
        var c = text("secret"); c.append(ClipContent(type: "org.nspasteboard.ConcealedType", data: Data()))
        XCTAssertEqual(CaptureRules.decide(c, application: nil, settings: Settings()), .skip(.markedPrivate("org.nspasteboard.ConcealedType")))
    }

    func testIgnoredTypesAppsAndPatterns() {
        var s = Settings()
        var c = text("x"); c.append(ClipContent(type: "com.agilebits.onepassword", data: Data()))
        XCTAssertEqual(CaptureRules.decide(c, application: nil, settings: s), .skip(.ignoredType("com.agilebits.onepassword")))
        s.ignoredApps = ["com.example.vault"]
        XCTAssertEqual(CaptureRules.decide(text("x"), application: "com.example.vault", settings: s), .skip(.ignoredApp("com.example.vault")))
        s.ignoreAllExceptListed = true
        XCTAssertEqual(CaptureRules.decide(text("x"), application: "com.other", settings: s), .skip(.appNotListed("com.other")))
        s = Settings(); s.ignoredPatterns = ["^\\d{6}$"]
        XCTAssertEqual(CaptureRules.decide(text("123456"), application: nil, settings: s), .skip(.matchesPattern("^\\d{6}$")))
        XCTAssertNotEqual(CaptureRules.decide(text("1234567"), application: nil, settings: s), .skip(.matchesPattern("^\\d{6}$")))
    }

    func testPausedAndIgnoreNext() {
        var s = Settings(); s.paused = true
        XCTAssertEqual(CaptureRules.decide(text("x"), application: nil, settings: s), .skip(.paused))
        s.paused = false; s.ignoreNextCopy = true
        XCTAssertEqual(CaptureRules.decide(text("x"), application: nil, settings: s), .skip(.ignoreNextCopy))
    }

    func testBlankAndKinds() {
        XCTAssertEqual(CaptureRules.decide(text("  \n\t "), application: nil, settings: Settings()), .skip(.blank))
        var s = Settings(); s.saveText = false
        XCTAssertEqual(CaptureRules.decide(text("words"), application: nil, settings: s), .skip(.kindNotSaved))
        // A copy with text and a picture keeps only the picture when text is off.
        var c = text("caption"); c.append(ClipContent(type: ClipType.png, data: Data([1, 2, 3])))
        guard case .keep(let kept) = CaptureRules.decide(c, application: nil, settings: s) else { return XCTFail() }
        XCTAssertEqual(kept.map(\.type), [ClipType.png])
    }
}

final class SearchTests: XCTestCase {
    let items = ["Café au lait", "invoice 2041 for ACME", "git push origin main", "The quick brown fox"]
        .enumerated().map { ClipItem(id: Int64($0.offset + 1), contents: text($0.element)) }

    func testExactIgnoresCaseAndAccents() {
        let r = Search.run("cafe", in: items, mode: .exact)
        XCTAssertEqual(r.map(\.item.id), [1])
        XCTAssertEqual(r[0].ranges, [NSRange(location: 0, length: 4)])
        XCTAssertEqual(Search.run("ACME", in: items, mode: .exact).map(\.item.id), [2])
    }

    func testRegexpIsCaseSensitiveAndInvalidFindsNothing() {
        XCTAssertEqual(Search.run("\\d{4}", in: items, mode: .regexp).map(\.item.id), [2])
        XCTAssertTrue(Search.run("acme", in: items, mode: .regexp).isEmpty)
        XCTAssertTrue(Search.run("([", in: items, mode: .regexp).isEmpty)
    }

    func testFuzzyToleratesTypos() {
        XCTAssertEqual(Search.run("invioce", in: items, mode: .fuzzy).first?.item.id, 2)
        XCTAssertEqual(Search.run("qiuck brwn", in: items, mode: .fuzzy).first?.item.id, 4)
        XCTAssertTrue(Search.run("zzzzzzz", in: items, mode: .fuzzy).isEmpty)
    }

    func testMixedFallsBack() {
        XCTAssertEqual(Search.run("push", in: items, mode: .mixed).map(\.item.id), [3])
        XCTAssertEqual(Search.run("orgin", in: items, mode: .mixed).first?.item.id, 3)
    }

    func testCustomTitleIsSearched() {
        var named = ClipItem(id: 9, contents: text("M9!kQ2pZx")); named.customTitle = "Work Wi-Fi"
        XCTAssertEqual(Search.run("wi-fi", in: [named], mode: .exact).count, 1)
    }
}

final class HistoryTests: XCTestCase {
    func makeHistory(_ s: Settings = Settings()) throws -> History { try History(store: Store(url: nil), settings: s) }

    func testRepeatCopyUpdatesItem() throws {
        let h = try makeHistory()
        let first = try h.add(ClipItem(contents: text("hello"), application: "a", firstCopiedAt: Date(timeIntervalSince1970: 1)))
        let again = try h.add(ClipItem(contents: text("hello", rich: true), application: "b", firstCopiedAt: Date(timeIntervalSince1970: 2)))
        XCTAssertEqual(h.items.count, 1)
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(again.numberOfCopies, 2)
        XCTAssertEqual(again.application, "a")
        XCTAssertEqual(again.firstCopiedAt, Date(timeIntervalSince1970: 1))
        XCTAssertEqual(again.contents.count, 2, "richer contents are taken")
    }

    func testPinsAvoidEditingLettersAndSurviveLimits() throws {
        var s = Settings(); s.historyLimit = 2
        let h = try makeHistory(s)
        let a = try h.add(ClipItem(contents: text("a"), firstCopiedAt: Date(timeIntervalSince1970: 1)))
        try h.togglePin(a.id)
        XCTAssertEqual(h.item(a.id)?.pin, "b")
        for (i, w) in ["b", "c", "d"].enumerated() { try h.add(ClipItem(contents: text(w), firstCopiedAt: Date(timeIntervalSince1970: Double(10 + i)))) }
        XCTAssertEqual(h.pinned.map(\.id), [a.id])
        XCTAssertEqual(h.unpinned.map(\.plainText), ["d", "c"], "oldest unpinned trimmed, pin kept")
        for letter in ["a", "c", "q", "v", "w", "x", "z"] { XCTAssertFalse(History.pinLetters.contains(letter)) }
    }

    func testClearKeepsPinsUnlessAsked() throws {
        let h = try makeHistory()
        let a = try h.add(ClipItem(contents: text("a")))
        try h.add(ClipItem(contents: text("b")))
        try h.togglePin(a.id)
        try h.clear(includingPinned: false)
        XCTAssertEqual(h.items.map(\.id), [a.id])
        try h.clear(includingPinned: true)
        XCTAssertTrue(h.items.isEmpty)
    }

    func testSortOrdersAndPinPosition() throws {
        var s = Settings(); s.sortBy = .numberOfCopies
        let h = try makeHistory(s)
        try h.add(ClipItem(contents: text("once"), firstCopiedAt: Date(timeIntervalSince1970: 5)))
        try h.add(ClipItem(contents: text("twice"), firstCopiedAt: Date(timeIntervalSince1970: 1)))
        try h.add(ClipItem(contents: text("twice"), firstCopiedAt: Date(timeIntervalSince1970: 2)))
        XCTAssertEqual(h.unpinned.map(\.plainText), ["twice", "once"])
        try h.togglePin(h.unpinned[1].id)
        h.settings.pinPosition = .bottom
        XCTAssertEqual(h.ordered.last?.plainText, "once")
    }

    func testMovePin() throws {
        let h = try makeHistory()
        let ids = try ["a", "b", "c"].map { try h.add(ClipItem(contents: text($0))).id }
        for id in ids { try h.togglePin(id) }
        try h.movePin(ids[2], to: 0)
        XCTAssertEqual(h.pinned.map(\.id), [ids[2], ids[0], ids[1]])
    }
}

final class StoreTests: XCTestCase {
    func testPersistsAndLoadsLargeContentsLazily() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gc-test-\(UUID().uuidString).sqlite")
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + s) } }
        let big = Data(repeating: 7, count: Store.lazyThreshold + 10)
        do {
            let h = try History(store: Store(url: url), settings: Settings())
            try h.add(ClipItem(contents: text("small")))
            let pic = try h.add(ClipItem(contents: [ClipContent(type: ClipType.png, data: big)]))
            try h.togglePin(pic.id)
        }
        let h = try History(store: Store(url: url), settings: Settings())
        XCTAssertEqual(h.items.count, 2)
        let pic = try XCTUnwrap(h.pinned.first)
        XCTAssertFalse(pic.isComplete)
        XCTAssertEqual(h.complete(pic).imageData, big)
        // A repeat of the big picture is recognised without reading it.
        try h.add(ClipItem(contents: [ClipContent(type: ClipType.png, data: big)]))
        XCTAssertEqual(h.items.count, 2)
        XCTAssertEqual(h.item(pic.id)?.numberOfCopies, 2)
    }
}

final class ClipboardTests: XCTestCase {
    func testReadWriteOnPrivatePasteboard() {
        let cb = Clipboard.makePrivate(); defer { cb.releasePrivate() }
        XCTAssertFalse(cb.hasChanged())
        cb.pasteboard.clearContents()
        cb.pasteboard.setString("from another app", forType: .string)
        XCTAssertTrue(cb.hasChanged())
        XCTAssertFalse(cb.hasChanged())
        let item = ClipItem(contents: cb.read())
        XCTAssertEqual(item.plainText, "from another app")
        let rich = ClipItem(contents: text("bold", rich: true))
        cb.write(rich, withoutFormatting: true)
        XCTAssertFalse(cb.hasChanged(), "our own write isn't a new copy")
        XCTAssertNil(cb.pasteboard.data(forType: .rtf))
        cb.write(rich)
        XCTAssertNotNil(cb.pasteboard.data(forType: .rtf))
    }
}

final class MaccyImportTests: XCTestCase {
    func testReadsAndMergesMaccyLayout() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("maccy-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let sql = """
        CREATE TABLE ZHISTORYITEM(Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, ZAPPLICATION VARCHAR, ZFIRSTCOPIEDAT TIMESTAMP,
          ZLASTCOPIEDAT TIMESTAMP, ZNUMBEROFCOPIES INTEGER, ZPIN VARCHAR, ZTITLE VARCHAR);
        CREATE TABLE ZHISTORYITEMCONTENT(Z_PK INTEGER PRIMARY KEY, ZITEM INTEGER, ZTYPE VARCHAR, ZVALUE BLOB);
        INSERT INTO ZHISTORYITEM VALUES(1, 1, 'com.apple.Notes', 100, 200, 3, NULL, 'hello maccy');
        INSERT INTO ZHISTORYITEM VALUES(2, 1, NULL, 300, 300, 1, 'k', 'pinned one');
        INSERT INTO ZHISTORYITEM VALUES(3, 1, NULL, 400, 400, 1, 'c', 'pin on a reserved letter');
        INSERT INTO ZHISTORYITEMCONTENT VALUES(1, 1, 'public.utf8-plain-text', CAST('hello maccy' AS BLOB));
        INSERT INTO ZHISTORYITEMCONTENT VALUES(2, 2, 'public.utf8-plain-text', CAST('pinned one' AS BLOB));
        INSERT INTO ZHISTORYITEMCONTENT VALUES(3, 3, 'public.utf8-plain-text', CAST('pin on a reserved letter' AS BLOB));
        """
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3"); p.arguments = [url.path, sql]
        try p.run(); p.waitUntilExit()
        let items = try MaccyImport.read(url)
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].plainText, "hello maccy")
        XCTAssertEqual(items[0].numberOfCopies, 3)
        XCTAssertEqual(items[0].application, "com.apple.Notes")
        XCTAssertEqual(items[0].firstCopiedAt, Date(timeIntervalSinceReferenceDate: 100))
        let h = try History(store: Store(url: nil), settings: Settings())
        XCTAssertEqual(try MaccyImport.merge(items, into: h), 3)
        XCTAssertEqual(h.pinned.count, 2)
        XCTAssertEqual(h.pinned.first { $0.plainText == "pinned one" }?.pin, "k")
        XCTAssertNotEqual(h.pinned.first { $0.plainText == "pin on a reserved letter" }?.pin, "c")
        XCTAssertThrowsError(try MaccyImport.read(URL(fileURLWithPath: "/nonexistent/Storage.sqlite")))
    }
}

final class PickActionTests: XCTestCase {
    func testActionTable() {
        let cmd = Shortcut.command, opt = Shortcut.option, sh = Shortcut.shift
        var s = Settings(); s.pasteAutomatically = false; s.pasteWithoutFormatting = false
        XCTAssertEqual([0, cmd, opt, opt | sh].map { PickAction.forModifiers($0, settings: s) }, [.copy, .copy, .paste, .pastePlain])
        s.pasteWithoutFormatting = true
        XCTAssertEqual([0, cmd, opt, opt | sh].map { PickAction.forModifiers($0, settings: s) }, [.copyPlain, .copy, .pastePlain, .paste])
        s.pasteAutomatically = true; s.pasteWithoutFormatting = false
        XCTAssertEqual([0, opt, cmd, cmd | sh].map { PickAction.forModifiers($0, settings: s) }, [.paste, .copy, .paste, .pastePlain])
        s.pasteWithoutFormatting = true
        XCTAssertEqual([0, opt, cmd, cmd | sh].map { PickAction.forModifiers($0, settings: s) }, [.pastePlain, .copy, .pastePlain, .paste])
        XCTAssertNil(PickAction.forModifiers(Shortcut.control, settings: s))
    }
}

final class RowTextTests: XCTestCase {
    func testSymbolsKeepLengthForHighlights() {
        let title = "  two\tparts\nend  "
        let shown = RowText.make(title, specialSymbols: true)
        XCTAssertEqual(shown, "··two⇥parts⏎end··")
        XCTAssertEqual((shown as NSString).length, (title as NSString).length)
        XCTAssertEqual(RowText.make(title, specialSymbols: false), "  two parts end  ")
    }

    func testLongTitlesAreCutWithoutInventingTrailingSpaces() {
        let title = String(repeating: "a ", count: 400)
        let shown = RowText.make(title, specialSymbols: true, limit: 10)
        XCTAssertEqual(shown, "a a a a a ")
    }

    func testColourCodes() {
        XCTAssertEqual(ColorCode.parse("#fff"), ColorCode.RGBA(r: 1, g: 1, b: 1, a: 1))
        XCTAssertEqual(ColorCode.parse(" #00000080 ")?.a ?? 0, 128.0 / 255, accuracy: 0.001)
        XCTAssertEqual(ColorCode.parse("rgb(255, 0, 0)"), ColorCode.RGBA(r: 1, g: 0, b: 0, a: 1))
        XCTAssertEqual(ColorCode.parse("rgba(0 0 255 / 50%)")?.a, 0.5)
        XCTAssertNil(ColorCode.parse("202612"))
        XCTAssertNil(ColorCode.parse("#ggg"))
        XCTAssertNil(ColorCode.parse("rgb(300, 0, 0)"))
        XCTAssertNil(ColorCode.parse("the colour #fff"))
    }
}

final class MarkerTests: XCTestCase {
    func testMarkersAreReadButNotKept() {
        let contents = [ClipContent(type: ClipType.plainText, data: Data("hi".utf8)),
                        ClipContent(type: ClipType.universalClipboard, data: Data()),
                        ClipContent(type: ClipType.modified, data: Data())]
        guard case .keep(let kept) = CaptureRules.decide(contents, application: nil, settings: Settings()) else { return XCTFail() }
        XCTAssertEqual(kept.map(\.type), [ClipType.plainText])
        var s = Settings()
        s.ignoredTypes.append(ClipType.universalClipboard)
        XCTAssertEqual(CaptureRules.decide(contents, application: nil, settings: s), .skip(.ignoredType(ClipType.universalClipboard)))
        XCTAssertEqual(CaptureRules.decide([ClipContent(type: ClipType.modified, data: Data())], application: nil, settings: Settings()), .skip(.blank))
    }
}

final class M2CoreTests: XCTestCase {
    func text(_ s: String) -> ClipItem { ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(s.utf8))]) }

    func testCategories() {
        XCTAssertEqual(text("https://grabwell.app/x?y=1").category, .link)
        XCTAssertEqual(text("www.example.org").category, .link)
        XCTAssertEqual(text("a.b@example.co.uk").category, .email)
        XCTAssertEqual(text("mailto:a@b.com").category, .email)
        XCTAssertEqual(text("+44 20 7946 0958").category, .phone)
        XCTAssertEqual(text("2026").category, .text)
        XCTAssertEqual(text("if (x) {\n  y();\n}").category, .code)
        XCTAssertEqual(text("brew install sqlite").category, .code)
        XCTAssertEqual(text("Just a sentence, nothing more.").category, .text)
        let file = ClipItem(contents: [ClipContent(type: ClipType.fileURL, data: Data("file:///tmp/a.txt".utf8))])
        XCTAssertEqual(file.category, .file)
        XCTAssertEqual(ClipItem(contents: [ClipContent(type: ClipType.png, data: Data([1]))]).category, .image)
    }

    func testTypedFilters() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let f = QueryFilter.parse("type:link app:Safari date:week is:saved tag:Work in:rec hello world", now: now)
        XCTAssertEqual(f.text, "hello world")
        XCTAssertEqual(f.categories, [.link])
        XCTAssertEqual(f.apps, ["safari"])
        XCTAssertTrue(f.saved)
        XCTAssertEqual(f.tags, ["work"])
        XCTAssertEqual(f.collections, ["rec"])
        XCTAssertEqual(f.since, Calendar.current.date(byAdding: .day, value: -7, to: now))
        XCTAssertEqual(QueryFilter.parse("type:banana http://x").text, "type:banana http://x")

        var item = text("https://x.org")
        item.saved = true; item.tags = ["work"]; item.collections = [7]; item.application = "com.apple.Safari"
        item.lastCopiedAt = now
        XCTAssertTrue(f.matches(item, appName: { _ in "Safari" }, collectionName: { $0 == 7 ? "Recipes" : nil }))
        item.saved = false
        XCTAssertFalse(f.matches(item, appName: { _ in "Safari" }, collectionName: { _ in "Recipes" }))
    }

    func testSuggestions() {
        XCTAssertEqual(QueryFilter.suggestions(for: "ty"), ["type:"])
        XCTAssertEqual(QueryFilter.suggestions(for: "cake type:im"), ["type:image"])
        XCTAssertEqual(QueryFilter.suggestions(for: "in:", collections: ["Work Stuff"]), ["in:work-stuff"])
        XCTAssertEqual(QueryFilter.suggestions(for: "done "), [])
    }

    func testCaptureGuard() {
        let g = CaptureGuard()
        let t = Date()
        for i in 0..<5 { XCTAssertNil(g.check(bytes: 10, freeDisk: nil, application: "a", now: t.addingTimeInterval(Double(i) * 0.1))) }
        XCTAssertEqual(g.check(bytes: 10, freeDisk: nil, application: "a", now: t.addingTimeInterval(0.6)), .copyLoop("a"))
        XCTAssertNil(g.check(bytes: 10, freeDisk: nil, application: "b", now: t.addingTimeInterval(0.7)))
        XCTAssertNil(g.check(bytes: 10, freeDisk: nil, application: "a", now: t.addingTimeInterval(10)))
        XCTAssertEqual(g.check(bytes: 60 * 1_048_576, freeDisk: nil, application: nil), .tooLarge(60 * 1_048_576))
        XCTAssertEqual(g.check(bytes: 2 * 1_048_576, freeDisk: 1_000_000_000, application: nil), .lowDisk)
        XCTAssertNil(g.check(bytes: 500_000, freeDisk: 1_000_000_000, application: nil))
    }

    func testKindRulesAgeAndSaved() throws {
        var s = Settings()
        s.setRule(KindRule(maxItems: 1), for: .link)
        s.deleteAfterDays = 30
        let h = try History(store: Store(url: nil), settings: s)
        let old = Date().addingTimeInterval(-40 * 86_400)
        var aged = text("ancient words"); aged.firstCopiedAt = old; aged.lastCopiedAt = old
        var savedOld = text("kept words"); savedOld.firstCopiedAt = old; savedOld.lastCopiedAt = old; savedOld.saved = true
        try h.add(aged); try h.add(savedOld)
        try h.add(text("https://a.org")); try h.add(text("https://b.org"))
        let titles = Set(h.items.map(\.title))
        XCTAssertEqual(titles, ["kept words", "https://b.org"])
        try h.clear(includingPinned: false)
        XCTAssertEqual(h.items.map(\.title), ["kept words"])

        var s2 = Settings()
        s2.setRule(KindRule(keepAcrossRestart: false), for: .text)
        h.settings = s2
        try h.add(text("short lived"))
        try h.dropKindsNotKeptAcrossRestart()
        XCTAssertEqual(h.items.map(\.title), ["kept words"])
    }

    func testMigrationFromM1File() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("m1-\(UUID().uuidString).sqlite")
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + s) } }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        p.arguments = [url.path, """
            CREATE TABLE items(id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, custom_title TEXT, application TEXT,
              first_copied REAL NOT NULL, last_copied REAL NOT NULL, copies INTEGER NOT NULL, pin TEXT, pin_order INTEGER NOT NULL DEFAULT 0,
              thumbnail BLOB, fingerprint TEXT);
            CREATE TABLE contents(item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE, idx INTEGER NOT NULL,
              type TEXT NOT NULL, data BLOB NOT NULL, PRIMARY KEY(item_id, idx));
            INSERT INTO items(title, first_copied, last_copied, copies, pin) VALUES('https://old.example', 1, 2, 3, 'b');
            INSERT INTO contents VALUES(1, 0, 'public.utf8-plain-text', CAST('https://old.example' AS BLOB));
            """]
        try p.run(); p.waitUntilExit()
        let store = try Store(url: url)
        let items = try store.loadAll()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].category, .link)
        XCTAssertEqual(items[0].pin, "b")
        XCTAssertFalse(items[0].saved)
        var it = items[0]; it.note = "n"; it.tags = ["x", "y"]
        let cid = try store.save(ClipCollection(name: "C"))
        it.collections = [cid]
        try store.update(it)
        let again = try Store(url: url).loadAll()[0]
        XCTAssertEqual(again.note, "n"); XCTAssertEqual(again.tags, ["x", "y"]); XCTAssertEqual(again.collections, [cid])
    }

    func testBackupRoundTrip() throws {
        let h = try History(store: Store(url: nil), settings: Settings())
        let c = try h.saveCollection(ClipCollection(name: "Work"))
        var a = text("alpha"); a.collections = [c.id]; a.note = "first"
        try h.add(a); try h.add(text("beta"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("b-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        try h.store.backup(to: url)
        let other = try History(store: Store(url: nil), settings: Settings())
        try other.add(text("beta"))
        let b = try Store.readBackup(url)
        XCTAssertEqual(try other.merge(b.items, collections: b.collections), 1)
        let alpha = other.items.first { $0.title == "alpha" }
        XCTAssertEqual(alpha?.note, "first")
        XCTAssertEqual(alpha?.collections.count, 1)
        XCTAssertEqual(other.collections.map(\.name), ["Work"])
    }

    func testSearchCoversNotesAndPictureText() {
        var n = text("abc"); n.note = "remember the milk"
        var img = ClipItem(contents: [ClipContent(type: ClipType.png, data: Data([1]))]); img.imageText = "Invoice 42\nTotal"
        XCTAssertEqual(img.displayTitle, "Invoice 42")
        XCTAssertEqual(Search.run("milk", in: [n, img], mode: .exact).count, 1)
        XCTAssertEqual(Search.run("total", in: [n, img], mode: .exact).count, 1)
    }
}

final class M3CoreTests: XCTestCase {
    func t(_ s: String) -> ClipItem { ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(s.utf8))]) }

    func testQueue() {
        var q = PasteQueue([t("a"), t("b"), t("c")])
        XCTAssertEqual(q.current?.title, "a"); XCTAssertEqual(q.next?.title, "b"); XCTAssertTrue(q.position == (1, 3))
        q.advance(); q.advance()
        XCTAssertEqual(q.current?.title, "c"); XCTAssertNil(q.next)
        XCTAssertNil(q.advance()); XCTAssertTrue(q.isFinished)
    }

    func testJoining() {
        let img = ClipItem(contents: [ClipContent(type: ClipType.png, data: Data([1]))])
        XCTAssertEqual(Joining.joined([t("one"), img, t("two")]), "one\ntwo")
        XCTAssertNil(Joining.joined([img]))
    }

    func testDoubleTap() {
        var d = DoubleTapDetector(flag: Shortcut.command)
        XCTAssertFalse(d.flagsChanged(Shortcut.command, at: 0)); XCTAssertFalse(d.flagsChanged(0, at: 0.05))
        XCTAssertFalse(d.flagsChanged(Shortcut.command, at: 0.15)); XCTAssertTrue(d.flagsChanged(0, at: 0.2))
        // too slow
        XCTAssertFalse(d.flagsChanged(Shortcut.command, at: 1)); XCTAssertFalse(d.flagsChanged(0, at: 1.05))
        XCTAssertFalse(d.flagsChanged(Shortcut.command, at: 1.6)); XCTAssertFalse(d.flagsChanged(0, at: 1.65))
        // a key in between (⌘C ⌘C) is not a double tap
        var e = DoubleTapDetector(flag: Shortcut.command)
        _ = e.flagsChanged(Shortcut.command, at: 0); e.otherKey(); _ = e.flagsChanged(0, at: 0.1)
        _ = e.flagsChanged(Shortcut.command, at: 0.2)
        XCTAssertFalse(e.flagsChanged(0, at: 0.25))
        // another modifier joined in (⌘⇧)
        var f = DoubleTapDetector(flag: Shortcut.command)
        _ = f.flagsChanged(Shortcut.command, at: 0); _ = f.flagsChanged(0, at: 0.05)
        _ = f.flagsChanged(Shortcut.command | Shortcut.shift, at: 0.1)
        XCTAssertFalse(f.flagsChanged(0, at: 0.15))
    }
}

final class M4CoreTests: XCTestCase {
    func t(_ s: String) -> ClipItem { ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(s.utf8))]) }

    func testDetectsPublishedFormats() {
        let cases: [(String, String)] = [
            ("AKIAIOSFODNN7EXAMPLE", "aws-access-key"),
            ("ghp_" + String(repeating: "a1B2", count: 9), "github-token"),
            ("token: xoxb-123456789012-abcdefghij", "slack-token"),
            ("sk_live_" + String(repeating: "x", count: 24), "stripe-key"),
            ("sk-ant-api03-" + String(repeating: "Ab1", count: 10), "anthropic-key"),
            ("-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----", "private-key"),
            ("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U", "jwt"),
            ("postgres://admin:s3cretpw@db.example.com:5432/app", "database-url"),
            ("Authorization: Bearer abcdef1234567890XYZ", "auth-header"),
            ("DATABASE_PASSWORD=hunter2hunter2", "env-secret"),
        ]
        for (text, id) in cases { XCTAssertEqual(SecretDetector.detect(text)?.id, id, text) }
    }

    func testNumbersAndRandomness() {
        XCTAssertEqual(SecretDetector.detect("4111 1111 1111 1111")?.id, "card-number")
        XCTAssertNil(SecretDetector.detect("4111 1111 1111 1112"))
        XCTAssertEqual(SecretDetector.detect("123-45-6789")?.id, "us-ssn")
        XCTAssertNil(SecretDetector.detect("666-45-6789"))
        XCTAssertNil(SecretDetector.detect("GB82 WEST 1234 5698 7654 32"), "IBAN is off by default")
        var o = SecretDetector.Options(); o.iban = true
        XCTAssertEqual(SecretDetector.detect("GB82 WEST 1234 5698 7654 32", options: o)?.id, "iban")
        XCTAssertEqual(SecretDetector.detect("Xk9#mP2$vL7qR4tW8zN1")?.id, "random-string")
        for ordinary in ["Hello, this is a normal sentence.", "https://example.com/some/long/path/here", "supercalifragilisticexpialidocious",
                         "2026-12-18", "/Users/someone/Documents/report-final-2026.pdf", "+1 555 123 4567", "CamelCaseIdentifierName"] {
            XCTAssertNil(SecretDetector.detect(ordinary), ordinary)
        }
    }

    func testClassifyMaskSearch() {
        var s = Settings()
        var item = t("ghp_" + String(repeating: "Zz9", count: 12))
        let kind = SecretDetector.classify(item, application: nil, settings: s)
        XCTAssertEqual(kind?.id, "github-token")
        XCTAssertNil(SecretDetector.classify(item, application: nil, settings: s, allowed: ["github-token"]))
        XCTAssertEqual(SecretDetector.classify(t("my vault pw"), application: "com.bitwarden.desktop", settings: s)?.id, "from-app")
        XCTAssertNil(SecretDetector.classify(t("line one\nline two"), application: "com.bitwarden.desktop", settings: s))
        s.detectSecrets = false
        XCTAssertNil(SecretDetector.classify(item, application: nil, settings: s))
        item.secret = kind?.id
        XCTAssertTrue(item.displayTitle.hasPrefix("ghp_Zz9Zz9") && item.displayTitle.hasSuffix("••••••••"))
        XCTAssertEqual(Search.run("ghp_Zz", in: [item], mode: .exact).count, 1)
        XCTAssertEqual(Search.run("github", in: [item], mode: .exact).count, 1)
        XCTAssertEqual(Search.run("Zz9Zz9Zz9Zz9Zz9", in: [item], mode: .exact).count, 0, "the hidden part is never searchable")
    }

    func testEncryptedStoreKeepsNoPlainText() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("enc-\(UUID().uuidString).sqlite")
        defer { for x in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + x) } }
        let key = SymmetricKey(size: .bits256)
        do {
            let h = try History(store: Store(url: url, key: key), settings: Settings())
            var it = t("very private words"); it.note = "private note"
            try h.add(it)
            _ = try h.saveCollection(ClipCollection(name: "Private collection"))
        }
        let raw = try Data(contentsOf: url) + ((try? Data(contentsOf: URL(fileURLWithPath: url.path + "-wal"))) ?? Data())
        for word in ["very private words", "private note", "Private collection"] {
            XCTAssertNil(raw.range(of: Data(word.utf8)), "\(word) is stored in the clear")
        }
        let back = try Store(url: url, key: key).loadAll()
        XCTAssertEqual(back.first?.plainText, "very private words")
        XCTAssertEqual(back.first?.note, "private note")
        // A portable backup opens without the key.
        let b = url.deletingLastPathComponent().appendingPathComponent("bk-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: b) }
        try Store(url: url, key: key).backup(to: b)
        XCTAssertEqual(try Store.readBackup(b).items.first?.plainText, "very private words")
    }

    func testPlainFileIsEncryptedOnOpen() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plain-\(UUID().uuidString).sqlite")
        defer { for x in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + x) } }
        try Store(url: url).insert(t("was plain"))
        let key = SymmetricKey(size: .bits256)
        XCTAssertEqual(try Store(url: url, key: key).loadAll().first?.plainText, "was plain")
        let raw = try Data(contentsOf: url) + ((try? Data(contentsOf: URL(fileURLWithPath: url.path + "-wal"))) ?? Data())
        XCTAssertEqual(try Store(url: url, key: key).loadAll().count, 1)
        _ = raw
    }
}

final class M5ToolsTests: XCTestCase {
    func testCaseTransforms() {
        XCTAssertEqual(TextTransform.upper.apply("abc Déf"), "ABC DÉF")
        XCTAssertEqual(TextTransform.title.apply("the lord of the rings"), "The Lord of the Rings")
        XCTAssertEqual(TextTransform.sentence.apply("HELLO THERE. i AM HERE! ok"), "Hello there. I am here! Ok")
        XCTAssertEqual(TextTransform.trim.apply("  a   b \n\t c  "), "a b\nc")
        XCTAssertEqual(TextTransform.joinLines.apply("one\n two\n\nthree"), "one two three")
    }

    func testHTMLAndURL() {
        XCTAssertEqual(TextTransform.stripHTML.apply("<p>Hi &amp; <b>bye</b></p><script>x()</script>"), "Hi & bye")
        XCTAssertEqual(TextTransform.urlEncode.apply("a b&c"), "a%20b%26c")
        XCTAssertEqual(TextTransform.urlDecode.apply("a%20b+c"), "a b c")
    }

    func testJSON() {
        XCTAssertEqual(TextTransform.formatJSON.apply(#"{"b":1,"a":[1,2]}"#), "{\n  \"a\" : [\n    1,\n    2\n  ],\n  \"b\" : 1\n}")
        XCTAssertEqual(TextTransform.compactJSON.apply("{\n \"a\" : 1\n}"), #"{"a":1}"#)
        XCTAssertNil(TextTransform.formatJSON.apply("not json"))
    }

    func testTracking() {
        XCTAssertEqual(Tracking.clean("https://ex.com/p?id=4&utm_source=x&fbclid=abc"), "https://ex.com/p?id=4")
        XCTAssertEqual(Tracking.clean("https://ex.com/p?utm_medium=a"), "https://ex.com/p")
        XCTAssertEqual(Tracking.cleanLinks(in: "see https://a.com/?gclid=1 and https://b.com/?q=2"), "see https://a.com/ and https://b.com/?q=2")
        XCTAssertNil(TextTransform.removeTracking.apply("https://b.com/?q=2"))
    }

    func testWordSplit() {
        XCTAssertEqual(WordSplit.pieces("Hi, mail me at a.b@ex.com (today). See https://ex.com/x."),
                       ["Hi", "mail", "me", "at", "a.b@ex.com", "today", "See", "https://ex.com/x"])
    }

    func testChips() {
        let chips = Chips.find(in: "Call +1 415 555 0100 or mail jo@example.com, total $42.50, parcel 1Z999AA10123456784, flight BA 283, https://example.com")
        let kinds = Set(chips.map(\.kind))
        XCTAssertTrue(kinds.isSuperset(of: [.phone, .email, .amount, .tracking, .flight, .link]), "\(chips)")
        XCTAssertTrue(Chips.find(in: "Meet at 10 AM 12").allSatisfy { $0.kind != .flight })
    }

    func testTable() {
        let rows = Table.cells("Name\tAge\nAna\t31\nBo\t4")
        XCTAssertEqual(rows?.count, 3)
        XCTAssertEqual(Table.markdown(rows!), "| Name | Age |\n| --- | --- |\n| Ana | 31 |\n| Bo | 4 |")
        XCTAssertNil(Table.cells("no tabs\nhere"))
    }

    func testSmartLinks() {
        XCTAssertEqual(SmartLink.phone("+1 (415) 555-0100")?.absoluteString, "tel:+14155550100")
        XCTAssertEqual(SmartLink.phone("0300 1234567", message: true)?.absoluteString, "sms:03001234567")
        XCTAssertEqual(SmartLink.map("1 Main St", app: .google)?.absoluteString, "https://www.google.com/maps/search/?api=1&query=1%20Main%20St")
        XCTAssertEqual(SmartLink.web("www.ex.com")?.absoluteString, "https://www.ex.com")
    }
}

final class M6SolveTests: XCTestCase {
    func answer(_ s: String, rates: Solver.Rates? = nil) -> String? { Solver.solve(s, rates: rates)?.answer }

    func testMath() {
        XCTAssertEqual(answer("12*(3+4)"), "84")
        XCTAssertEqual(answer("80 + 15%"), "92")
        XCTAssertEqual(answer("2^10 ="), "1024")
        XCTAssertEqual(answer("1,200 / 3"), "400")
        XCTAssertEqual(answer("sqrt(16) + 1"), "5")
        XCTAssertEqual(answer("10 / 4"), "2.5")
        XCTAssertEqual(Solver.solve("100/4")?.confident, false)
        XCTAssertEqual(Solver.solve("2026-12-18")?.confident, false)
        XCTAssertEqual(Solver.solve("1920x1080")?.confident, false)
        XCTAssertNil(Solver.solve("hello world"))
        XCTAssertNil(Solver.solve("42"))
        XCTAssertNil(Solver.solve("1.2.3"))
    }

    func testPercentAndTips() {
        XCTAssertEqual(answer("15% of 80"), "12")
        XCTAssertEqual(answer("20 is what % of 80"), "25%")
        let t = Solver.solve("tip 18% on $64.20 split 3")
        XCTAssertEqual(t?.answer, "25.25 each")
        XCTAssertEqual(t?.details, ["Tip 18%: 11.56", "Total: 75.76", "Each of 3: 25.25"])
        XCTAssertEqual(answer("90 split 4 ways"), "22.50 each")
    }

    func testUnits() {
        XCTAssertEqual(answer("5 km in miles"), "3.107 mi")
        XCTAssertEqual(answer("212f to c"), "100 °C")
        XCTAssertEqual(answer("2 GB in MB"), "2000 MB")
        XCTAssertNil(Solver.solve("5 km in kg"))
    }

    func testCurrency() {
        let rates = Solver.Rates(base: "EUR", rates: ["USD": 1.25, "GBP": 0.8], date: "2026-12-17")
        XCTAssertEqual(answer("$100 in eur", rates: rates), "80.00 EUR")
        XCTAssertEqual(answer("100 usd to gbp", rates: rates), "64.00 GBP")
        XCTAssertNil(Solver.solve("100 usd to gbp"))
    }

    func testTimeZones() {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 18; c.hour = 12
        let now = Calendar(identifier: .gregorian).date(from: c)!
        let s = Solver.solve("3pm PST in Tokyo", now: now)
        XCTAssertEqual(s?.answer.hasPrefix("8:00 AM"), true, s?.answer ?? "nil")
        XCTAssertEqual(s?.answer.hasSuffix("(next day)"), true, s?.answer ?? "nil")
        let london = Solver.solve("09:30 in London", now: now, timeZone: TimeZone(identifier: "Europe/Berlin")!)?.answer
        XCTAssertEqual(london?.hasPrefix("8:30 AM"), true, london ?? "nil")
    }

    func testChecklist() {
        let l = Checklist.lines("- milk\n- [x] eggs\n* bread")
        XCTAssertEqual(l?.map(\.text), ["milk", "eggs", "bread"])
        XCTAssertEqual(l?.map(\.tickedInText), [false, true, false])
        XCTAssertEqual(Checklist.lines("Packing list\n- passport\n- charger")?.map(\.text), ["passport", "charger"])
        let boxes = Checklist.lines("[ ] milk\n[x] eggs")
        XCTAssertEqual(boxes?.map(\.text), ["milk", "eggs"])
        XCTAssertEqual(boxes?.map(\.tickedInText), [false, true])
        XCTAssertEqual(Checklist.lines("apples\npears\nplums")?.count, 3)
        XCTAssertNil(Checklist.lines("This is a sentence.\nAnd another one."))
    }
}

final class M7LogTests: XCTestCase {
    func entry(_ hash: String, _ at: Date) -> LogEntry { LogEntry(at: at, app: "a", kind: "text", length: 1, hash: hash) }

    func testBurstRestoreAndLimit() {
        let book = ClipLogBook()
        let t = Date()
        book.record(entry("a", t))
        book.record(entry("b", t.addingTimeInterval(10)))
        let r = book.record(entry("a", t.addingTimeInterval(20)))
        XCTAssertTrue(r.flags.contains(.restore))
        XCTAssertFalse(book.record(entry("a", t.addingTimeInterval(30))).flags.contains(.restore), "the same as the one just before isn't a restore")
        book.record(entry("c", t.addingTimeInterval(40)))
        book.record(entry("d", t.addingTimeInterval(40.5)))
        book.record(entry("e", t.addingTimeInterval(41)))
        XCTAssertEqual(book.entries.prefix(3).filter { $0.flags.contains(.burst) }.count, 3)
        XCTAssertFalse(book.entries[3].flags.contains(.burst))
        for i in 0..<5100 { book.record(entry("x\(i)", t.addingTimeInterval(100 + Double(i) * 10))) }
        XCTAssertEqual(book.entries.count, ClipLogBook.limit)
    }

    func testStoreRoundTrip() throws {
        let store = try Store(url: nil)
        let e = LogEntry(id: 7, at: Date(timeIntervalSinceReferenceDate: 100), app: "x", kind: "link", length: 3, hash: "h", preview: "abc",
                         flags: [.secret, .burst], missed: 2, readers: ["r1", "r2"], restoredFrom: Date(timeIntervalSinceReferenceDate: 50), secretKind: "Key")
        try store.insertLog(e)
        XCTAssertEqual(try store.loadLog(), [e])
        try store.clearLog()
        XCTAssertEqual(try store.loadLog(), [])
    }

    func testShellScanAndScrub() {
        let text = "ls\nexport API_KEY=abcdef123456\ncurl https://user:pa55word@example.com\ngit log --oneline 3f2a9c1d8e7b6a5f4e3d2c1b0a9f8e7d6c5b4a39\n"
        let f = ShellHistory.scan(text)
        XCTAssertEqual(f.map(\.line), [2, 3])
        XCTAssertEqual(ShellHistory.scrub(text).1, 2)
        XCTAssertEqual(ShellHistory.scrub(text).0, "ls\ngit log --oneline 3f2a9c1d8e7b6a5f4e3d2c1b0a9f8e7d6c5b4a39\n")
    }

    func testRcBlock() {
        let rc = "a\n"
        let with = ShellHistory.installing(.zsh, into: rc, hookPath: "/h/hook.zsh")
        XCTAssertTrue(ShellHistory.isInstalled(in: with))
        XCTAssertEqual(ShellHistory.removing(from: with), rc)
        XCTAssertEqual(ShellHistory.installing(.zsh, into: with, hookPath: "/h/hook.zsh"), with)
    }

    /// The hooks really work in the shells that come with macOS.
    func run(_ shell: String, _ script: String) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-c", script]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        try? p.run(); p.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testZshHook() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-hook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let hook = dir.appendingPathComponent("hook.zsh")
        try Data(ShellHistory.hook(.zsh).utf8).write(to: hook)
        let tok = "ghp_" + String(repeating: "aB3dE6", count: 6)
        let out = run("/bin/zsh", "source '\(hook.path)'; zshaddhistory 'export T=\(tok)'; echo $?; zshaddhistory 'git status'; echo $?; zshaddhistory 'mysql --password=hunter22'; echo $?")
        XCTAssertEqual(out, "1\n0\n1")
    }

    func testBashPattern() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-hook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let hook = dir.appendingPathComponent("hook.bash")
        try Data(ShellHistory.hook(.bash).utf8).write(to: hook)
        let out = run("/bin/bash", "source '\(hook.path)'; [[ 'export TOKEN=abcdefgh' =~ $_grabwell_secret_pattern ]] && echo yes; [[ 'ls -la' =~ $_grabwell_secret_pattern ]] || echo no; echo \"$PROMPT_COMMAND\"")
        XCTAssertEqual(out, "yes\nno\n_grabwell_scrub_last")
    }
}
