import XCTest
@testable import ClipCore

final class M9SnippetTests: XCTestCase {
    func ctx(_ answers: [String: String] = [:]) -> Placeholders.Context {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-12-18T10:30:00Z")!
        let history = ["newest", "second"]
        return Placeholders.Context(clipboard: { n in n <= history.count ? history[n - 1] : nil }, now: now, calendar: cal,
                                    locale: Locale(identifier: "en_US_POSIX"),
                                    snippet: { $0 == "sig" ? Snippet(name: "sig", text: "Best, {ask Name}") : nil },
                                    environment: ["HOME": "/Users/x"], selection: { "picked" }, answers: answers,
                                    random: { $0.lowerBound })
    }

    func testPlaceholders() {
        XCTAssertEqual(Placeholders.expand("A {clipboard} B {clipboard 2}", ctx()).text, "A newest B second")
        XCTAssertEqual(Placeholders.expand("{date yyyy-MM-dd}", ctx()).text, "2026-12-18")
        XCTAssertEqual(Placeholders.expand("{date +1d +1w yyyy-MM-dd}", ctx()).text, "2026-12-26")
        XCTAssertEqual(Placeholders.expand("{time -30min HH:mm}", ctx()).text, "10:00")
        XCTAssertEqual(Placeholders.expand("{clipboard | upper}{# note}", ctx()).text, "NEWEST")
        XCTAssertEqual(Placeholders.expand("{{x}} {env HOME} {selection}", ctx()).text, "{x} /Users/x picked")
        XCTAssertEqual(Placeholders.expand("{random 3-6} {random red, green}", ctx()).text, "3 red")
        XCTAssertEqual(Placeholders.expand("{snippet sig}", ctx(["Name": "Ana"])).text, "Best, Ana")
        let r = Placeholders.expand("Dear {cursor}, thanks", ctx())
        XCTAssertEqual(r.text, "Dear , thanks"); XCTAssertEqual(r.cursorFromEnd, 8)
        XCTAssertEqual(Placeholders.expand("{nope} {date +x}", ctx()).text, "{nope} {date +x}")
        XCTAssertEqual(Placeholders.problems("{nope} {date +x} {clipboard | shout} {cursor}{cursor} {ask}"),
                       ["{nope}", "{date +x}", "{clipboard | shout}", "{ask}", "{cursor} ×2"])
        XCTAssertTrue(Placeholders.problems("Hi {ask Name: Ana, Bo} {date EEEE} {clipboard 3 | trim}").isEmpty)
        XCTAssertEqual(Placeholders.asks("{ask Size: S, M} {ask Name} {ask Size}"),
                       [.init(label: "Size", choices: ["S", "M"]), .init(label: "Name", choices: [])])
        XCTAssertEqual(Placeholders.expand("{ask Size: S, M}", ctx(["Size": "M"])).text, "M")
        XCTAssertEqual(Placeholders.expand("{clipboard | json}", ctx()).text, "\"newest\"")
        XCTAssertEqual(Placeholders.apply("ascii", "Crème"), "Creme")
    }

    func testLibraryAndClashes() {
        let f = SnippetFolder(name: "Mail", prefix: ";")
        var lib = SnippetLibrary(folders: [f], snippets: [
            Snippet(name: "Sig", keyword: "sig", text: "Best", folder: f.id),
            Snippet(name: "Sign", keyword: "sign", text: "Signed", folder: f.id),
            Snippet(name: "Off", keyword: "off", text: "x", enabled: false),
        ])
        XCTAssertEqual(lib.fullKeyword(lib.snippets[0]), ";sig")
        XCTAssertEqual(lib.keywordClashes(for: lib.snippets[0]).map(\.sameKeyword), [false])
        XCTAssertFalse(lib.isActive(lib.snippets[2]))
        lib.folders[0].enabled = false
        XCTAssertFalse(lib.isActive(lib.snippets[0]))
        let back = try! SnippetLibrary.decode(lib.encoded())
        XCTAssertEqual(back, lib)
        XCTAssertEqual(try SnippetLibrary.decode(Data(#"{"snippets":[{"text":"t"}]}"#.utf8)).snippets.first?.enabled, true)
    }

    func testMatcher() {
        let lib = SnippetLibrary(snippets: [Snippet(name: "a", keyword: "sig", text: "x"), Snippet(name: "b", keyword: "@@", text: "y")])
        var m = ExpansionMatcher(mode: .afterDelimiter, keepDelimiter: true, insideWords: false)
        m.load(lib)
        XCTAssertNil(m.type("xsig "))
        let hit = m.type("sig ")
        XCTAssertEqual(hit?.deleteCount, 4); XCTAssertEqual(hit?.delimiter, " ")
        XCTAssertNil(m.type("si")); m.backspace(); XCTAssertNil(m.type("ig"))   // "sig" typed as s, i, ⌫, i, g → "sig"? no: "s"+"ig"
        m.reset()
        var im = ExpansionMatcher(mode: .immediately, keepDelimiter: false, insideWords: true)
        im.load(lib)
        XCTAssertEqual(im.type("mail@@")?.deleteCount, 2)
        XCTAssertEqual(im.type("xsig")?.deleteCount, 3)
    }

    func testImports() throws {
        let plist = try PropertyListSerialization.data(fromPropertyList: [["phrase": "On my way!", "shortcut": "omw"]], format: .xml, options: 0)
        let tr = try SnippetImport.read(plist, fileName: "Text Substitutions.plist")
        XCTAssertEqual(tr.groups.first?.snippets.first?.keyword, "omw")
        let xml = "<folders><folder><title>Work</title><snippets><snippet><title>Hi</title><content>Hello\n  there</content></snippet></snippets></folder></folders>"
        let cy = try SnippetImport.read(Data(xml.utf8), fileName: "snippets.xml")
        XCTAssertEqual(cy.groups.first?.folder, "Work"); XCTAssertEqual(cy.groups.first?.snippets.first?.text, "Hello\n  there")
        let js = try SnippetImport.read(Data(#"[{"name":"A","text":"aa","keyword":"!a"}]"#.utf8), fileName: "export.json")
        XCTAssertEqual(js.count, 1)
        let yml = "matches:\n  - trigger: \":hi\"\n    replace: \"Hello\"\n  - trigger: \":addr\"\n    replace: |\n      1 Main St\n      Town\n"
        let es = try SnippetImport.read(Data(yml.utf8), fileName: "base.yml")
        XCTAssertEqual(es.groups.first?.snippets.map(\.text), ["Hello", "1 Main St\nTown"])
        let alfred = SnippetImport.fromAlfredFolder([
            ("info.plist", try PropertyListSerialization.data(fromPropertyList: ["snippetkeywordprefix": "!"], format: .xml, options: 0)),
            ("x.json", Data(#"{"alfredsnippet":{"snippet":"Thanks","keyword":"ty","name":"Thanks"}}"#.utf8)),
        ], collection: "Replies")
        XCTAssertEqual(alfred.groups.first?.prefix, "!")

        var lib = SnippetLibrary(snippets: [Snippet(name: "x", keyword: "!ty", text: "old")])
        let r = lib.add(alfred)
        XCTAssertEqual(r.added, 1); XCTAssertEqual(r.keywordsDropped, 1)
        XCTAssertEqual(lib.add(alfred).skipped, 1)
        let out = SnippetImport.textReplacementsExport(SnippetLibrary(snippets: [Snippet(name: "a", keyword: "k", text: "t")]))
        XCTAssertEqual(try SnippetImport.read(out, fileName: "a.plist").count, 1)
    }
}
