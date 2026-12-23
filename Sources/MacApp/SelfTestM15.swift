import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M15: the command line (answers, effects, the socket itself in the scratch folder), MCP through it, event hooks,
    /// Suggestions from the paste log, and settings forced by an organisation.
    static func runM15(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        model.refresh()
        model.undoSteps = []
        model.actionLog.clear()
        var now = Date()
        model.clock = { now = now.addingTimeInterval(3); return now }
        let saved = model.settings
        defer { model.clock = { Date() }; model.settings = saved; System.testManaged = nil }
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); _ = model.clock(); model.tick() }
        func find(_ text: String) -> ClipItem? { model.items.first { $0.plainText == text } }
        controller.popup.paste = { System.pressPaste() }
        copy("first"); copy("second"); copy("third")

        // The command line is off until switched on; AI tools need their own switch (rows 13.13, 13.14).
        model.settings.cliEnabled = false
        check(!controller.answer(CLIRequest("list")).ok, "the command line is refused while it's off")
        model.settings.cliEnabled = true
        let list = controller.answer(CLIRequest("list"))
        check(list.ok && list.items?.map(\.title) == ["third", "second", "first"], "gwclip list answers newest first")
        check(!controller.answer(CLIRequest("list", client: "mcp")).ok, "AI tools are refused until switched on")
        model.settings.mcpEnabled = true
        check(controller.answer(CLIRequest("search", client: "mcp", query: "sec")).items?.map(\.title) == ["second"], "an AI tool can search once allowed")
        check(model.actionLog.entries.first?.source == .ai && model.actionLog.entries.dropFirst().contains { $0.source == .commandLine },
              "every request shows in the log, AI tools marked as such")

        // Effects: the clipboard, new items, undoable deletes, secrets kept back.
        _ = controller.answer(CLIRequest("copy", item: "2"))
        check(pb.string(forType: .string) == "second", "gwclip copy 2 puts the second item on the clipboard")
        _ = controller.answer(CLIRequest("copy", text: "piped in"))
        check(find("piped in") != nil && pb.string(forType: .string) == "piped in", "copy - keeps piped text and copies it")
        System.resetRecorded()
        _ = controller.answer(CLIRequest("paste", item: "#\(find("first")!.id)"))
        check(System.recorded.contains("paste") && pb.string(forType: .string) == "first", "gwclip paste pastes")
        _ = controller.answer(CLIRequest("delete", item: "#\(find("first")!.id)"))
        check(find("first") == nil, "gwclip delete deletes")
        _ = model.undo()
        check(find("first") != nil, "…and Undo in the app brings it back")
        var secret = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("hunter2-hunter2".utf8))]); secret.secret = "password"
        let sec = try! model.history.add(secret)
        model.refresh()
        check(!controller.answer(CLIRequest("get", item: "#\(sec.id)")).ok && !controller.answer(CLIRequest("copy", item: "#\(sec.id)")).ok,
              "secrets are never read or copied through the command line")
        try? model.history.delete([sec.id]); model.refresh()

        // The socket itself, in the scratch folder (nothing on the network).
        let sock = AppPaths.supportDirectory.appendingPathComponent("selftest.sock")
        let server = CLIServer(url: sock)
        server.handle = { controller.answer($0) }
        server.start()
        check(FileManager.default.fileExists(atPath: sock.path), "the socket opens while the command line is on")
        let perms = (try? FileManager.default.attributesOfItem(atPath: sock.path)[.posixPermissions] as? Int) ?? 0
        check(perms == 0o600, "…and only this user can open it")
        func overSocket(_ r: CLIRequest) -> CLIResponse {
            nonisolated(unsafe) var result: CLIResponse?
            DispatchQueue.global().async { let r = CLIClient.send(r, socket: sock); DispatchQueue.main.async { result = r } }
            let until = Date().addingTimeInterval(5)
            while result == nil, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return result ?? .fail("timed out")
        }
        let status = overSocket(CLIRequest("status"))
        check(status.ok && status.text?.hasPrefix("items: 4") == true, "gwclip status over the socket")
        let mcp = MCPServer(version: "1") { req in
            // The MCP side runs off the main thread in real use; here it goes through the same socket.
            nonisolated(unsafe) var r: CLIResponse?
            let sem = DispatchSemaphore(value: 0)
            DispatchQueue.global().async { r = CLIClient.send(req, socket: sock); sem.signal() }
            while sem.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return r ?? .fail("timed out")
        }
        let reply = mcp.handle(line: #"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"get_clip","arguments":{"item":"1"}}}"#) ?? ""
        check(reply.contains("piped in") && reply.contains("\"isError\":false"), "an AI tool reads an item through gwclip mcp")
        model.settings.mcpEnabled = false
        let refused = mcp.handle(line: #"{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"list_recent_clips","arguments":{}}}"#) ?? ""
        check(refused.contains("\"isError\":true"), "…and is refused once AI tools are off again")
        server.stop()
        check(!FileManager.default.fileExists(atPath: sock.path), "switching off removes the socket")
        check(!CLIClient.send(CLIRequest("status"), socket: sock).ok, "with the app not listening, gwclip says so")

        // Event hooks (row 18.5).
        model.settings.eventHooks = HookEvent.allCases.map { EventHook(event: $0, command: "true") }
        System.resetRecorded()
        copy("hooked")
        _ = model.pick(find("hooked")!, action: .paste)
        model.delete([find("second")!.id])
        model.pause(for: nil); model.resume()
        for e in ["copied", "pasted", "deleted", "paused", "resumed"] { check(System.recorded.contains("hook \(e)"), "a hook runs when: \(e)") }
        System.resetRecorded()
        model.fire(.started)
        check(System.recorded.contains("hook started"), "a hook runs when the app starts")
        model.settings.eventHooks[0].enabled = false
        System.resetRecorded()
        model.fire(.started)
        check(!System.recorded.contains("hook started"), "a switched-off hook doesn't run")
        check(model.actionLog.entries.contains { $0.source == .hook }, "hooks show in the log")
        model.settings.eventHooks = []

        // Suggestions from the paste log (rows 5.20, 15.34).
        let mail = "com.example.mail"
        model.notePaste(find("third")!, into: mail)
        model.notePaste(find("third")!, into: mail)
        model.notePaste(find("hooked")!, into: "com.example.other")
        model.refreshSuggestions(for: mail)
        check(model.suggested.map(\.plainText) == ["third"], "Suggested lists what was pasted into that app")
        check(Browse.tabs(model).contains(.suggested), "…as a tab in the popup")
        check(Browse.results(model, place: .suggested, query: "", searchAll: false).map(\.item.plainText) == ["third"], "the tab shows them")
        model.refreshSuggestions(for: "com.example.other")
        check(model.suggested.map(\.plainText) == ["hooked"], "suggestions change with the app in front")
        model.settings.suggestions = false
        model.refreshSuggestions(for: mail)
        check(model.suggested.isEmpty && !Browse.tabs(model).contains(.suggested), "with Suggestions off, no tab")
        model.settings.suggestions = true

        // Managed settings (row 13.24): forced values win, even after a change.
        System.testManaged = ["historyLimit": 42, "cliEnabled": false, "theme": 7]
        let suite = "app.grabwell.clipboard.selftest-m15.\(ProcessInfo.processInfo.processIdentifier)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        if let managed = try? AppModel(store: Store(url: nil), clipboard: clip, defaults: defaults) {
            check(managed.settings.historyLimit == 42 && !managed.settings.cliEnabled, "an organisation's values apply at start")
            check(managed.managedKeys == ["historyLimit", "cliEnabled"], "…a value of the wrong type is ignored")
            managed.settings.historyLimit = 900
            managed.settings.soundOnCopy = true
            check(managed.settings.historyLimit == 42, "a forced setting can't be changed")
            let host = NSHostingController(rootView: ManagedBanner(model: managed)).sizeThatFits(in: CGSize(width: 600, height: 400))
            check(host.height > 10, "Settings shows a banner saying so")
        } else {
            check(false, "a second model opens")
        }

        // The hooks page fits the Rules window.
        let rs = controller.rulesState
        rs.place = .hooks
        model.settings.eventHooks = [EventHook(event: .copied, command: "say copied")]
        let size = NSHostingController(rootView: RulesView(state: rs, model: model)).sizeThatFits(in: RulesView.minSize)
        check(size.width <= RulesView.minSize.width, "the Event Hooks page fits the Rules window (\(Int(size.width)) pt)")
    }
}
