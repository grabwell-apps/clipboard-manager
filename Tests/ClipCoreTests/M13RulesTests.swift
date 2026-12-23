import XCTest
@testable import ClipCore

private func item(_ s: String, at: Date = Date(), app: String? = nil) -> ClipItem {
    ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(s.utf8))], application: app, firstCopiedAt: at)
}

final class M13RulesTests: XCTestCase {
    func testConditions() {
        func input(_ t: String, app: String? = "com.apple.Safari", title: String? = "Inbox", kind: ClipKind = .text) -> RuleInput {
            RuleInput(text: t, application: app, windowTitle: title, kind: kind)
        }
        var r = CopyRule(name: "r", steps: [.tag("x")])
        r.test = .contains; r.pattern = "invoice"
        XCTAssertTrue(Rules.matches(r, input("Your INVOICE 42")))
        r.matchCase = true
        XCTAssertFalse(Rules.matches(r, input("Your INVOICE 42")))
        r.matchCase = false; r.test = .notContains
        XCTAssertFalse(Rules.matches(r, input("invoice")))
        r.test = .beginsWith; r.pattern = "http"
        XCTAssertTrue(Rules.matches(r, input("https://x")))
        XCTAssertFalse(Rules.matches(r, input("see https://x")))
        r.test = .endsWith; r.pattern = ".pdf"
        XCTAssertTrue(Rules.matches(r, input("report.PDF")))
        r.test = .wildcard; r.pattern = "ab*-?"
        XCTAssertTrue(Rules.matches(r, input("abXYZ-9")))
        XCTAssertFalse(Rules.matches(r, input("xabXYZ-9")), "a wildcard matches the whole text")
        r.test = .regex; r.pattern = "^\\d{6}$"
        XCTAssertTrue(Rules.matches(r, input("123456")))
        r.pattern = "("
        XCTAssertFalse(Rules.matches(r, input("(")))
        XCTAssertEqual(Rules.problem(r), "pattern")
        r.test = .equals; r.pattern = "Yes"
        XCTAssertTrue(Rules.matches(r, input("yes")))
        r.test = .isEmpty
        XCTAssertTrue(Rules.matches(r, input("  \n")))
        r.test = .any; r.apps = ["com.microsoft.Word"]
        XCTAssertFalse(Rules.matches(r, input("x")))
        XCTAssertTrue(Rules.matches(r, input("x", app: "com.microsoft.Word")))
        r.apps = []; r.windowTitle = "inbox"; r.kinds = [.text]
        XCTAssertTrue(Rules.matches(r, input("x")))
        XCTAssertFalse(Rules.matches(r, input("x", title: "Drafts")))
        XCTAssertFalse(Rules.matches(r, input("x", kind: .image)))
    }

    func testStepsInOrder() {
        var clean = CopyRule(name: "clean", steps: [.transform("trim"), .replace(find: "colour", with: "color", regex: false), .tag("work")])
        clean.test = .contains; clean.pattern = "colour"
        var shout = CopyRule(name: "shout", steps: [.setText("<{text}>"), .rename("Item: {text}"), .notify(""), .deleteAfter(5), .clearClipboardAfter(30)])
        shout.test = .contains; shout.pattern = "color"   // sees the text the first rule left
        var never = CopyRule(name: "never", steps: [.skip]); never.trigger = .doubleCopy
        let out = Rules.run([clean, shout, never], on: RuleInput(text: "  the colour  ", application: nil, windowTitle: nil, kind: .text), trigger: .everyCopy)
        XCTAssertEqual(out.matched, ["clean", "shout"])
        XCTAssertEqual(out.text, "<the color>")
        XCTAssertEqual(out.title, "Item: <the color>")
        XCTAssertEqual(out.notices, ["<the color>"])
        XCTAssertEqual(out.tags, ["work"])
        XCTAssertEqual(out.deleteAfter, 5)
        XCTAssertEqual(out.clearAfter, 30)
        XCTAssertFalse(out.skip)
        let double = Rules.run([clean, shout, never], on: RuleInput(text: "x", application: nil, windowTitle: nil, kind: .text), trigger: .doubleCopy)
        XCTAssertTrue(double.skip && double.matched == ["never"], "double-copy rules run only on a double copy")
        let all = Rules.run([clean, never], on: RuleInput(text: "x", application: nil, windowTitle: nil, kind: .text), trigger: nil)
        XCTAssertTrue(all.skip, "Run Rules runs every rule")
        var stop = CopyRule(name: "stop", steps: [.tag("a")]); stop.stopAfter = true
        let stopped = Rules.run([stop, never], on: RuleInput(text: "x", application: nil, windowTitle: nil, kind: .text), trigger: nil)
        XCTAssertEqual(stopped.matched, ["stop"])
        var off = clean; off.enabled = false
        XCTAssertTrue(Rules.run([off], on: RuleInput(text: "colour", application: nil, windowTitle: nil, kind: .text), trigger: .everyCopy).isEmpty)
        var regex = CopyRule(name: "re", steps: [.replace(find: "(\\d+)-(\\d+)", with: "$2-$1", regex: true)])
        regex.test = .any
        XCTAssertEqual(Rules.run([regex], on: RuleInput(text: "12-34", application: nil, windowTitle: nil, kind: .text), trigger: .everyCopy).text, "34-12")
        XCTAssertEqual(Rules.templates().count, 6)
    }

    func testOutcomeApplyAndExpiry() throws {
        var it = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("hi".utf8)), ClipContent(type: ClipType.rtf, data: Data("{\\rtf1 hi}".utf8))])
        var out = RuleOutcome()
        out.plainOnly = true; out.tags = ["t"]; out.save = true; out.collections = [3]; out.title = "Name"; out.deleteAfter = 10
        let now = Date()
        out.apply(to: &it, now: now)
        XCTAssertEqual(it.contents.map(\.type), [ClipType.plainText])
        XCTAssertEqual(it.tags, ["t"]); XCTAssertTrue(it.saved); XCTAssertEqual(it.collections, [3]); XCTAssertEqual(it.customTitle, "Name")
        XCTAssertEqual(it.expiresAt, now.addingTimeInterval(600))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-m13-\(UUID().uuidString).sqlite")
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + s) } }
        var archived: [ClipItem] = []
        do {
            let h = try History(store: Store(url: url), settings: Settings())
            h.onTrim = { archived += $0 }
            var a = item("forget me", at: now); a.expiresAt = now.addingTimeInterval(60); a.saved = true
            try h.add(a)
            try h.add(item("keep me", at: now))
            try h.trim(now: now)
            XCTAssertEqual(h.items.count, 2, "not yet")
        }
        let h = try History(store: Store(url: url), settings: Settings())
        h.onTrim = { archived += $0 }
        XCTAssertNotNil(h.items.first { $0.plainText == "forget me" }?.expiresAt, "the expiry is kept in the file")
        try h.trim(now: now.addingTimeInterval(61))
        XCTAssertEqual(h.items.map(\.plainText), ["keep me"], "an expired item goes, even saved")
        XCTAssertTrue(archived.isEmpty, "…and isn't archived")
    }

    func testActionsAndCommands() throws {
        let up = CustomAction(name: "Upper", kind: .shell, command: "tr a-z A-Z", output: .replace)
        XCTAssertEqual(try ActionRunner.run(up, input: "abc\n").get(), "ABC")
        let curly = CustomAction(name: "Curly", kind: .shell, command: "tr \u{2018}a-z\u{2019} \u{201C}A-Z\u{201D}")
        XCTAssertEqual(try ActionRunner.run(curly, input: "abc").get(), "ABC", "typographic quotes from the editor still work")
        XCTAssertEqual(ActionRunner.straightened("ls \u{2014}all"), "ls --all")
        let fail = CustomAction(name: "Fail", kind: .shell, command: "echo nope >&2; exit 3")
        guard case .failure(.failed(3, "nope")) = ActionRunner.run(fail, input: "") else { return XCTFail("exit code and message") }
        var slow = CustomAction(name: "Slow", kind: .shell, command: "sleep 5")
        slow.timeout = 0.5
        XCTAssertEqual(ActionRunner.run(slow, input: ""), .failure(.timedOut))
        XCTAssertEqual(ActionRunner.run(CustomAction(name: "x", kind: .shell, command: " "), input: ""), .failure(.empty))
        XCTAssertEqual(try ActionRunner.run(CustomAction(name: "t", kind: .transform, command: "upper"), input: "a").get(), "A")
        var log = ActionLog()
        for i in 0..<(ActionLog.limit + 5) { log.add(ActionLogEntry(date: Date(), source: .action, name: "\(i)", ok: true, message: "")) }
        XCTAssertEqual(log.entries.count, ActionLog.limit)
        XCTAssertEqual(log.entries.first?.name, "\(ActionLog.limit + 4)")
        let id = UUID()
        XCTAssertEqual(GlobalCommand(id: GlobalCommand.action(id).id), .action(id))
        let kept = KeyBindings.pruned([KeyBinding(.action(id), nil), KeyBinding(.action(UUID()), nil)], items: [], collections: [], actions: [id])
        XCTAssertEqual(kept.count, 1)
        // Settings with rules survive saving.
        var s = Settings()
        var r = CopyRule(name: "r", steps: [.replace(find: "a", with: "b", regex: false), .collection(4), .action(id)])
        r.kinds = [.text]
        s.copyRules = [r]; s.customActions = [up]
        let back = Settings.decode(s.encoded())
        XCTAssertEqual(back.copyRules, [r]); XCTAssertEqual(back.customActions, [up])
        let guardian = CaptureGuard()
        guardian.maxBytes = 10
        XCTAssertEqual(guardian.check(bytes: 11, freeDisk: nil, application: nil), .tooLarge(11))
    }
}
