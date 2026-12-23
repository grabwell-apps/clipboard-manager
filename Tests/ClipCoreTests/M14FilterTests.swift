import XCTest
@testable import ClipCore

private func item(_ s: String) -> ClipItem {
    ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(s.utf8))])
}

final class M14FilterTests: XCTestCase {
    func testNewTextTools() {
        func t(_ x: TextTransform, _ s: String) -> String? { x.apply(s) }
        XCTAssertEqual(t(.invertCase, "Hello World"), "hELLO wORLD")
        XCTAssertEqual(t(.camel, "user first-name"), "userFirstName")
        XCTAssertEqual(t(.pascal, "userFirstName"), "UserFirstName")
        XCTAssertEqual(t(.snake, "userFirstName"), "user_first_name")
        XCTAssertEqual(t(.constant, "max retry count"), "MAX_RETRY_COUNT")
        XCTAssertEqual(t(.kebab, "Max Retry"), "max-retry")
        XCTAssertEqual(t(.slug, "Crème Brûlée: 2 ways!"), "creme-brulee-2-ways")
        XCTAssertEqual(t(.ascii, "naïve café"), "naive cafe")
        XCTAssertEqual(t(.straightQuotes, "\u{201C}hi\u{201D} it\u{2019}s"), "\"hi\" it's")
        XCTAssertEqual(t(.sortLines, "b\na10\na2"), "a2\na10\nb")
        XCTAssertEqual(t(.sortLinesDescending, "b\na\nc"), "c\nb\na")
        XCTAssertEqual(t(.reverseLines, "1\n2\n3"), "3\n2\n1")
        XCTAssertEqual(t(.dedupeLines, "a\nb\na\nc\nb"), "a\nb\nc")
        XCTAssertEqual(t(.removeEmptyLines, "a\n\n  \nb"), "a\nb")
        XCTAssertEqual(t(.numberLines, "x\ny"), "1. x\n2. y")
        XCTAssertEqual(t(.quoteLines, "a\nsay \"hi\""), "\"a\"\n\"say \\\"hi\\\"\"")
        XCTAssertEqual(t(.joinWithCommas, "a\n b \n\nc"), "a, b, c")
        XCTAssertEqual(t(.base64Encode, "héllo"), "aMOpbGxv")
        XCTAssertEqual(t(.base64Decode, "aMOpbGxv"), "héllo")
        XCTAssertNil(t(.base64Decode, "not base64!"))
        XCTAssertEqual(t(.htmlEscape, "<a href=\"x\">&</a>"), "&lt;a href=&quot;x&quot;&gt;&amp;&lt;/a&gt;")
        XCTAssertEqual(t(.htmlUnescape, "&lt;b&gt; &amp;amp;"), "<b> &amp;")
        XCTAssertEqual(t(.extractLinks, "see https://a.com/x and http://b.org, also https://a.com/x"), "https://a.com/x\nhttp://b.org")
        XCTAssertEqual(t(.extractEmails, "Mail ann@example.com or bob@test.org"), "ann@example.com\nbob@test.org")
        XCTAssertNil(t(.extractLinks, "nothing here"))
        XCTAssertEqual(t(.extractNumbers, "3 apples, 1,250.5 kg and -2"), "3\n1,250.5\n-2")
        XCTAssertEqual(t(.sumNumbers, "10\n20.5\n-0.5"), "30")
        XCTAssertNil(t(.sumNumbers, "just 4"))
        XCTAssertEqual(t(.windowsPath, "C:\\Users\\ann\\file.txt"), "/Users/ann/file.txt")
        XCTAssertEqual(t(.colorHex, "rgb(52, 120, 246)"), "#3478F6")
        XCTAssertEqual(t(.colorRGB, "#3478F6"), "rgb(52, 120, 246)")
        XCTAssertEqual(t(.colorHSL, "#ff0000"), "hsl(0, 100%, 50%)")
        XCTAssertEqual(t(.colorHex, "hsl(120, 100%, 25%)"), "#008000")
        XCTAssertEqual(t(.colorRGB, "hsla(0, 100%, 50%, 0.5)"), "rgba(255, 0, 0, 0.5)")
        XCTAssertNil(t(.colorHex, "not a colour"))
        for x in TextTransform.allCases { XCTAssertFalse(x.title.isEmpty) ; XCTAssertNotEqual(x.title, x.rawValue == "camel" ? "" : x.rawValue) }
    }

    func testColourKind() {
        XCTAssertEqual(item("#3478F6").category, .color)
        XCTAssertEqual(item("rgb(1, 2, 3)").category, .color)
        XCTAssertEqual(item("hsl(210, 50%, 40%)").category, .color)
        XCTAssertEqual(item("#abc").category, .color)
        XCTAssertNotEqual(item("#123").category, .color, "an issue number isn't a colour")
        XCTAssertEqual(item("the colour #3478F6 is blue").category, .text)
        var f = QueryFilter.parse("type:colour")
        XCTAssertEqual(f.categories, [.color])
        f = QueryFilter.parse("type:color")
        XCTAssertEqual(f.categories, [.color])
    }

    func testFilters() throws {
        let sql = TextFilter.examples().first { $0.name == "SQL IN List" }!
        XCTAssertEqual(sql.output("a\nb\n\na"), "('a', 'b')")
        let md = TextFilter.examples().first { $0.name == "Markdown Bullet List" }!
        XCTAssertEqual(md.output("one\n\ntwo"), "- one\n- two")
        let dom = TextFilter.examples().first { $0.name == "Domains from Links" }!
        XCTAssertEqual(dom.output("https://www.apple.com/mac and http://example.org:8080/x https://apple.com/"), "apple.com\nexample.org")
        let clean = TextFilter.examples().first { $0.name == "Clean Up Pasted Text" }!
        XCTAssertEqual(clean.output("  \u{201C}a\u{201D}   b\n\n\tc  "), "\"a\" b\nc")

        var bad = TextFilter(name: "bad", steps: [.prefix("x"), .replace(find: "(", with: "", regex: true)])
        guard case .failure(let e) = bad.run("t") else { return XCTFail() }
        XCTAssertEqual(e.step, 1)
        bad.steps = [.transform(TextTransform.base64Decode.rawValue), .suffix("!")]
        XCTAssertEqual(bad.output("%%"), "%%!", "a step with nothing to change passes the text on")
        XCTAssertEqual(FilterStep.keepLines(containing: "err", keep: true).apply("ok\nERROR 1\nfine\nerr 2"), "ERROR 1\nerr 2")
        XCTAssertEqual(FilterStep.keepLines(containing: "err", keep: false).apply("ok\nERROR 1"), "ok")
        XCTAssertEqual(FilterStep.extract(pattern: #"(\w+)=(\d+)"#, template: "$2:$1").apply("a=1 b=22"), "1:a\n22:b")

        // Export and import (row 8.16): an import never replaces a filter with the same id.
        let data = try TextFilter.exportData([sql, md])
        let back = try TextFilter.importData(data, existing: [sql])
        XCTAssertEqual(back.count, 2)
        XCTAssertNotEqual(back[0].id, sql.id)
        XCTAssertEqual(back[0].steps, sql.steps)
        XCTAssertEqual(back[1].id, md.id)
        XCTAssertThrowsError(try TextFilter.importData(Data("{\"format\":\"x\",\"version\":1,\"filters\":[]}".utf8), existing: []))

        // As an action (row 8.15) and a shortcut command.
        let a = CustomAction(name: "f", kind: .filter, command: sql.id.uuidString, output: .replace)
        XCTAssertEqual(try ActionRunner.run(a, input: "x", filters: [sql]).get(), "('x')")
        XCTAssertThrowsError(try ActionRunner.run(a, input: "x", filters: []).get())
        XCTAssertEqual(GlobalCommand(id: GlobalCommand.filter(sql.id).id), .filter(sql.id))
        let kept = KeyBindings.pruned([KeyBinding(command: "filter:\(sql.id.uuidString)", shortcut: nil)],
                                      items: [], collections: [], filters: [])
        XCTAssertTrue(kept.isEmpty)

        // Settings round trip keeps filters and the splitter.
        var s = Settings(); s.textFilters = [sql]; s.splitter = Splitter(by: .custom, custom: "|")
        let r = Settings.decode(try JSONEncoder().encode(s))
        XCTAssertEqual(r.textFilters, [sql]); XCTAssertEqual(r.splitter.custom, "|")
        XCTAssertEqual(Settings().textFilters.count, 4)
    }

    func testSplitter() {
        XCTAssertEqual(Splitter().split(" a \n\n b\n"), ["a", "b"])
        XCTAssertEqual(Splitter(by: .paragraphs).split("p1 l1\np1 l2\n\n  \np2"), ["p1 l1\np1 l2", "p2"])
        XCTAssertEqual(Splitter(by: .commas).split("a, b,,c"), ["a", "b", "c"])
        XCTAssertEqual(Splitter(by: .commas, skipEmpty: false).split("a,,c"), ["a", "", "c"])
        XCTAssertEqual(Splitter(by: .tabs).split("x\ty"), ["x", "y"])
        XCTAssertEqual(Splitter(by: .spaces).split("one  two\nthree"), ["one", "two", "three"])
        XCTAssertEqual(Splitter(by: .custom, custom: "\\n--\\n").split("a\n--\nb"), ["a", "b"])
        XCTAssertEqual(Splitter(by: .custom, custom: "").split("ab"), ["ab"])
    }

    func testFormatsAndStorage() throws {
        XCTAssertEqual(Formats.name(ClipType.rtf), "Rich text (RTF)")
        XCTAssertEqual(Formats.name("com.example.thing"), "com.example.thing")
        XCTAssertEqual(Formats.hexDump(Data("AB\n".utf8)), "00000000  41 42 0a" + String(repeating: " ", count: 40) + " AB.")
        XCTAssertEqual(Formats.fileName(for: item("Meeting notes: 3/4\nmore")), "Meeting notes  3 4.txt")
        XCTAssertEqual(Formats.fileName(for: item("   ")), "Clipping.txt")
        let pic = ClipItem(contents: [ClipContent(type: ClipType.png, data: Data([1, 2]))])
        XCTAssertEqual(Formats.fileName(for: pic), "Picture.png")
        XCTAssertEqual(Formats.fileData(for: pic), Data([1, 2]))

        let store = try Store(url: nil)
        let h = try History(store: store, settings: Settings())
        let rich = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("hi".utf8)),
                                       ClipContent(type: ClipType.html, data: Data("<b>hi</b>".utf8))])
        let a = try h.add(rich)
        try h.add(item("small"))
        let rows = h.storageRows()
        XCTAssertEqual(rows.first?.id, a.id)
        XCTAssertEqual(rows.first?.bytes, 11)
        XCTAssertEqual(rows.first?.formats, [ClipType.plainText, ClipType.html])
        let after = try h.removeFormat(ClipType.html, from: a.id)
        XCTAssertEqual(after?.types, [ClipType.plainText])
        XCTAssertNil(try h.removeFormat(ClipType.plainText, from: a.id), "the last format stays")
        XCTAssertEqual(try store.contents(of: a.id).map(\.type), [ClipType.plainText])

        // Items stored before colours had a kind become colours when the history is read.
        var old = item("#3478F6"); old.category = .text
        let id = try store.insert(old)
        let h2 = try History(store: store, settings: Settings())
        XCTAssertEqual(h2.item(id)?.category, .color)
    }
}
