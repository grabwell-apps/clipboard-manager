import XCTest
@testable import ClipCore

private func item(_ s: String, app: String? = nil, at: Date = Date()) -> ClipItem {
    ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(s.utf8))], application: app, firstCopiedAt: at)
}

final class M15AutomationTests: XCTestCase {
    func testPasteLogAndSuggestions() throws {
        let store = try Store(url: nil)
        let h = try History(store: store, settings: Settings())
        let now = Date()
        let a = try h.add(item("alpha", at: now.addingTimeInterval(-300)))
        let b = try h.add(item("beta", app: "com.apple.mail", at: now.addingTimeInterval(-200)))
        let c = try h.add(item("gamma", at: now.addingTimeInterval(-100)))
        var secret = item("ghp_0123456789abcdefghijklmnopqrstuvwxyzAB", at: now); secret.secret = "github"
        let s = try h.add(secret)
        try store.recordPaste(item: a.id, app: "com.apple.mail", at: now.addingTimeInterval(-10 * 86_400))
        try store.recordPaste(item: a.id, app: "com.apple.mail", at: now.addingTimeInterval(-9 * 86_400))
        try store.recordPaste(item: c.id, app: "com.apple.mail", at: now.addingTimeInterval(-60))
        try store.recordPaste(item: c.id, app: "com.apple.Terminal", at: now)
        try store.recordPaste(item: s.id, app: "com.apple.mail", at: now)
        let stats = try store.pasteStats(app: "com.apple.mail")
        XCTAssertEqual(stats[a.id]?.count, 2)
        XCTAssertEqual(stats[c.id]?.count, 1)
        let ranked = Suggestions.rank(h.items, stats: stats, app: "com.apple.mail", now: now)
        XCTAssertEqual(ranked.map(\.id), [c.id, a.id, b.id], "recent pastes, then frequent ones, then copies from that app; never secrets")
        XCTAssertTrue(Suggestions.rank(h.items, stats: stats, app: nil, now: now).isEmpty)
        XCTAssertEqual(Suggestions.rank(h.items, stats: try store.pasteStats(app: "com.apple.Terminal"), app: "com.apple.Terminal", now: now).map(\.id), [c.id])
        try h.delete([c.id])
        XCTAssertNil(try store.pasteStats(app: "com.apple.mail")[c.id], "deleting an item drops its pastes")
        try store.clearPastes()
        XCTAssertTrue(try store.pasteStats(app: "com.apple.mail").isEmpty)
    }

    func testCLIService() throws {
        let h = try History(store: Store(url: nil), settings: Settings())
        let now = Date()
        _ = try h.add(item("first line\nsecond", at: now.addingTimeInterval(-30)))
        let link = try h.add(item("https://example.com/a", app: "com.apple.Safari", at: now.addingTimeInterval(-20)))
        var secret = item("hunter2-secret", at: now.addingTimeInterval(-10)); secret.secret = "password"
        let sec = try h.add(secret)
        let settings = Settings()
        func run(_ r: CLIRequest) -> (CLIResponse, CLIEffect) { CLIService.handle(r, history: h, settings: settings) }

        let (list, _) = run(CLIRequest("list"))
        XCTAssertEqual(list.items?.map(\.index), [1, 2, 3])
        XCTAssertEqual(list.items?.first?.id, sec.id)
        XCTAssertNil(list.items?.first?.text, "secrets never carry their text")
        XCTAssertEqual(list.items?[1].text, "https://example.com/a")
        XCTAssertEqual(run(CLIRequest("list", limit: 1)).0.items?.count, 1)

        let (found, _) = run(CLIRequest("search", query: "type:link example"))
        XCTAssertEqual(found.items?.map(\.id), [link.id])

        XCTAssertEqual(run(CLIRequest("get", item: "2")).0.text, "https://example.com/a")
        XCTAssertEqual(run(CLIRequest("get", item: "#\(link.id)")).0.text, "https://example.com/a")
        XCTAssertFalse(run(CLIRequest("get", item: "1")).0.ok, "a secret is refused")
        XCTAssertFalse(run(CLIRequest("get", item: "99")).0.ok)

        let (added, eff) = run(CLIRequest("add", text: "from the terminal"))
        XCTAssertEqual(added.items?.first?.index, 1); XCTAssertEqual(eff, .changed)
        XCTAssertEqual(run(CLIRequest("copy", item: "3")).1, .copy(link.id))
        XCTAssertEqual(run(CLIRequest("copy", text: "x")).1, .copyText("x"))
        XCTAssertEqual(run(CLIRequest("paste", item: "#\(link.id)")).1, .paste(link.id))
        XCTAssertEqual(run(CLIRequest("delete", item: "3")).1, .delete([link.id]))
        XCTAssertFalse(run(CLIRequest("delete")).0.ok, "delete needs an item")

        XCTAssertEqual(run(CLIRequest("pin", item: "#\(link.id)")).0.text, "pinned")
        XCTAssertTrue(h.item(link.id)!.isPinned)
        XCTAssertEqual(run(CLIRequest("unpin", item: "#\(link.id)")).0.text, "unpinned")
        XCTAssertEqual(run(CLIRequest("save", item: "#\(link.id)")).0.text, "saved")
        XCTAssertTrue(h.item(link.id)!.saved)

        XCTAssertEqual(run(CLIRequest("transform", text: "hello world", name: "snake")).0.text, "hello_world")
        XCTAssertEqual(run(CLIRequest("transform", text: "Hello", name: "UPPERCASE")).0.ok, TextTransform.allCases.contains { $0.title.caseInsensitiveCompare("UPPERCASE") == .orderedSame })
        XCTAssertFalse(run(CLIRequest("transform", text: "x", name: "nope")).0.ok)
        XCTAssertEqual(run(CLIRequest("filter", text: "a\nb", name: "sql in list")).0.text, "('a', 'b')")
        XCTAssertTrue(run(CLIRequest("tools")).0.text!.contains("snake\tsnake_case"))
        XCTAssertTrue(run(CLIRequest("status")).0.text!.hasPrefix("items: 4"))
        XCTAssertFalse(run(CLIRequest("dance")).0.ok)

        let text = CLIService.format(list, json: false)
        XCTAssertTrue(text.contains("2\t#\(link.id)\thttps://example.com/a"))
        XCTAssertEqual(CLIService.format(.fail("x"), json: false), "gwclip: x")
        let json = CLIService.format(list, json: true)
        XCTAssertEqual(try JSONDecoder().decode(CLIResponse.self, from: Data(json.utf8)), list)
        // Requests survive a round trip as one line.
        let req = CLIRequest("search", client: "mcp", query: "a b", limit: 3)
        XCTAssertEqual(try JSONDecoder().decode(CLIRequest.self, from: JSONEncoder().encode(req)), req)
    }

    func testMCP() throws {
        var sent: [CLIRequest] = []
        let server = MCPServer(version: "1.0") { r in
            sent.append(r)
            if r.command == "get" { return .fail("No such item.") }
            return CLIResponse(ok: true, items: [CLIItem(id: 7, index: 1, title: "hello", text: "hello", kind: "text", app: nil,
                                                          copied: "2026-12-19T10:00:00Z", pinned: false, saved: false, secret: false, tags: [])])
        }
        func call(_ s: String) -> [String: Any]? {
            server.handle(line: s).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        }
        let initR = call(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)
        XCTAssertEqual((initR?["result"] as? [String: Any])?["protocolVersion"] as? String, MCPServer.protocolVersion)
        XCTAssertNil(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        let tools = (call(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)?["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        XCTAssertEqual(tools?.compactMap { $0["name"] as? String }, ["list_recent_clips", "search_clips", "get_clip", "add_clip", "copy_to_clipboard"])
        let res = call(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search_clips","arguments":{"query":"hello","limit":5}}}"#)?["result"] as? [String: Any]
        XCTAssertEqual(sent.last, CLIRequest("search", client: "mcp", query: "hello", limit: 5))
        XCTAssertEqual(res?["isError"] as? Bool, false)
        XCTAssertTrue(((res?["content"] as? [[String: Any]])?.first?["text"] as? String)?.contains("\"title\" : \"hello\"") == true)
        let bad = call(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_clip","arguments":{"item":1}}}"#)?["result"] as? [String: Any]
        XCTAssertEqual(sent.last?.item, "1")
        XCTAssertEqual(bad?["isError"] as? Bool, true)
        XCTAssertNotNil(call(#"{"jsonrpc":"2.0","id":5,"method":"nope"}"#)?["error"])
        XCTAssertNotNil(call("not json")?["error"])
    }

    func testHooksAndManagedSettings() throws {
        var it = item("hello", app: "com.apple.TextEdit"); it.id = 4
        let env = EventHook.environment(.copied, item: it)
        XCTAssertEqual(env["GWCLIP_EVENT"], "copied"); XCTAssertEqual(env["GWCLIP_ITEM_ID"], "4"); XCTAssertEqual(env["GWCLIP_APP"], "com.apple.TextEdit")
        XCTAssertEqual(EventHook.input(item: it), "hello")
        it.secret = "password"
        XCTAssertEqual(EventHook.input(item: it), "", "a secret's text never goes to a hook")
        XCTAssertNil(EventHook.environment(.copied, item: it)["GWCLIP_TITLE"])
        XCTAssertEqual(EventHook.environment(.deleted, item: nil, count: 3)["GWCLIP_COUNT"], "3")

        XCTAssertTrue(Settings.keyNames.contains("historyLimit"))
        let (s, keys) = Settings().applyingManaged(["historyLimit": 50, "detectSecrets": true, "cliEnabled": "yes please", "unknownKey": 1,
                                                    "ignoredApps": ["com.example.vault"]])
        XCTAssertEqual(s.historyLimit, 50)
        XCTAssertEqual(s.ignoredApps, ["com.example.vault"])
        XCTAssertEqual(keys, ["historyLimit", "detectSecrets", "ignoredApps"], "a value of the wrong type is ignored")
        XCTAssertFalse(s.cliEnabled)
        var t = Settings(); t.cliEnabled = true; t.eventHooks = [EventHook(event: .pasted, command: "say hi")]
        let back = Settings.decode(t.encoded())
        XCTAssertTrue(back.cliEnabled); XCTAssertEqual(back.eventHooks, t.eventHooks)
        XCTAssertFalse(Settings().mcpEnabled)
    }
}
