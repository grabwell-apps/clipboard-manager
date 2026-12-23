import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M13: rules on new copies (every copy, ⌘C twice, on demand), their steps and timers, custom actions on items
    /// and on the selection, the action log, keeping on purpose, Save Anyway and the marks on our own writes.
    static func runM13(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        model.refresh()
        model.undoSteps = []
        model.actionLog.clear()
        var now = Date()
        model.clock = { now = now.addingTimeInterval(3); return now }
        let saved = model.settings
        defer { model.clock = { Date() }; model.settings = saved; System.testActionRunner = nil; System.testCopy = nil }
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); _ = model.clock(); model.tick() }
        func find(_ text: String) -> ClipItem? { model.items.first { $0.plainText == text } }
        func pastes() -> Int { System.recorded.filter { $0 == "paste" }.count }
        controller.popup.paste = { System.pressPaste() }
        let me = AppModel.frontmostBundleID()

        // A rule on every copy (rows 18.1, 18.2).
        var colour = CopyRule(name: "Spelling", steps: [.replace(find: "colour", with: "color", regex: false), .tag("work")])
        colour.test = .contains; colour.pattern = "colour"
        model.settings.copyRules = [colour]
        copy("the colour red")
        check(find("the color red")?.tags == ["work"] && find("the colour red") == nil, "a rule changes and tags a new copy")
        check(pb.string(forType: .string) == "the color red", "…and puts the changed text back on the clipboard")
        check(model.actionLog.entries.first?.source == .rule && model.actionLog.entries.first?.name == "Spelling", "the log shows the rule")
        model.settings.rulesOn = false
        copy("another colour")
        check(find("another colour") != nil, "with rules off, nothing changes")
        model.settings.rulesOn = true

        // Per-app, per-kind skipping (row 9.20).
        var noPictures = CopyRule(name: "No pictures here", steps: [.skip])
        noPictures.apps = [me ?? ""]; noPictures.kinds = [.image]
        model.settings.copyRules = [noPictures]
        let before = model.items.count
        pb.clearContents(); pb.setData(Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]), forType: .png); _ = model.clock(); model.tick()
        check(model.items.count == before, "a rule can refuse pictures from one app")
        copy("text from the same app")
        check(find("text from the same app") != nil, "…while its text is still kept")

        // Steps with timers, pins, notices (rows 9.22, 15.28).
        var codes = CopyRule(name: "Codes", steps: [.pin, .notify(""), .sound("Glass"), .rename("Code {text}"), .clearClipboardAfter(30), .deleteAfter(5)])
        codes.test = .regex; codes.pattern = "^\\d{6}$"
        model.settings.copyRules = [codes]
        System.resetRecorded()
        copy("123456")
        let code = find("123456")
        check(code?.isPinned == true && code?.customTitle == "Code 123456", "steps pin and name the copy")
        check(System.recorded.contains("notify Rule: Codes") && System.recorded.contains("sound Glass"), "…show a notification and play a sound")
        check(System.recorded.contains("clipboard cleared by a rule") && pb.string(forType: .string) == nil, "…and clear the clipboard after the delay")
        check(code?.expiresAt != nil, "“Forget it after” sets when it goes")
        if let c = code { try? model.history.togglePin(c.id) }
        try? model.history.trim(now: Date().addingTimeInterval(400))
        model.refresh()
        check(find("123456") == nil, "…and it goes then")

        // ⌘C twice runs the double-copy rules (row 18.2).
        var dbl = CopyRule(name: "Brackets", steps: [.setText("<{text}>")])
        dbl.trigger = .doubleCopy
        model.settings.copyRules = [dbl]
        model.settings.appendOnDoubleCopy = false
        copy("dbl")
        check(find("dbl") != nil, "a double-copy rule leaves a single copy alone")
        let tc = Date()
        controller.copyPressed(at: tc)
        controller.copyPressed(at: tc.addingTimeInterval(0.2))
        check(find("<dbl>") != nil && pb.string(forType: .string) == "<dbl>", "⌘C twice runs it on that copy")

        // On demand (rows 18.2): the key, and an item's menu.
        var loud = CopyRule(name: "Loud", steps: [.transform("upper")])
        loud.trigger = .onDemand
        model.settings.copyRules = [loud]
        copy("make it loud")
        check(find("make it loud") != nil, "an on-demand rule doesn't run by itself")
        System.resetRecorded()
        controller.perform(GlobalCommand.runRules)
        check(find("MAKE IT LOUD") != nil && pb.string(forType: .string) == "MAKE IT LOUD", "Run Rules runs it on the newest copy")
        model.undo()
        check(find("make it loud") != nil, "…and Undo takes it back")
        model.runRulesOn(find("make it loud")!)
        check(find("MAKE IT LOUD") != nil, "an item's Run Rules")
        controller.perform(GlobalCommand.runRulesPaste)
        check(pastes() == 1, "Run Rules and Paste pastes the result")

        // Custom actions (rows 18.3, 18.4, 8.26).
        System.testActionRunner = { a, s in a.command == "fail" ? .failure(.failed(2, "no such thing")) : .success(s.uppercased() + "!") }
        let newItem = CustomAction(name: "Shout", kind: .shell, command: "shout", output: .newItem)
        var replace = newItem; replace.id = UUID(); replace.name = "Shout here"; replace.output = .replace
        var broken = newItem; broken.id = UUID(); broken.name = "Broken"; broken.command = "fail"
        model.settings.customActions = [newItem, replace, broken]
        copy("hello")
        System.resetRecorded()
        model.runActionOn(newItem, find("hello")!)
        check(System.recorded.contains("run action Shout") && find("HELLO!") != nil, "an action's result can become a new item")
        model.runActionOn(replace, find("hello")!)
        check(find("hello") == nil && model.items.filter { $0.plainText == "HELLO!" }.count >= 1, "…or replace the item")
        model.runActionOn(broken, find("HELLO!")!)
        check(model.actionLog.entries.first.map { !$0.ok && $0.message.contains("no such thing") } == true
              && System.recorded.contains { $0.hasPrefix("hint “Broken” failed") }, "a failing action says why, and the log keeps it")
        copy("on the clipboard")
        System.resetRecorded()
        controller.perform(GlobalCommand.action(replace.id))
        check(System.recorded.contains("run action Shout here") && pastes() == 1 && pb.string(forType: .string) == "on the clipboard",
              "an action's key works on the selection, pastes over it, and puts the clipboard back")
        var chained = CopyRule(name: "Chain", steps: [.action(newItem.id)])
        chained.test = .beginsWith; chained.pattern = "chain"
        model.settings.copyRules = [chained]
        copy("chain me")
        check(find("CHAIN ME!") != nil, "a rule can run an action")
        model.settings.keyBindings = [KeyBinding(.action(broken.id), Shortcut(keyCode: 0, modifiers: Shortcut.control | Shortcut.option, keyLabel: "A"))]
        model.settings.customActions.removeAll { $0.id == broken.id }
        check(model.settings.keyBindings.isEmpty, "removing an action removes its key")

        // Keeping on purpose (row 1.23).
        model.settings.copyRules = []
        model.pause(for: nil)
        pb.clearContents(); pb.setString("kept while paused", forType: .string)
        controller.perform(GlobalCommand.keepClipboard)
        check(find("kept while paused") != nil, "Keep the clipboard now works while paused")
        controller.perform(GlobalCommand.keepSelection)
        check(find("selected words") != nil, "Keep the selected text")
        model.resume()

        // Save Anyway (row 1.25).
        model.settings.maxCopyMB = 1
        System.resetRecorded()
        let big = String(repeating: "x", count: 1_200_000)
        copy(big)
        check(find(big) == nil && System.recorded.contains { $0.hasPrefix("offer save anyway") }, "a copy over the limit isn't kept, and Save Anyway is offered")
        check(model.refusals.first?.reason.contains("1 MB") == true, "the reason names the limit set")
        controller.saveAnyway()
        check(find(big) != nil, "Save Anyway keeps it")
        model.settings.maxCopyMB = saved.maxCopyMB

        // Marks on our own clipboard writes (row 9.23).
        let item = find("hello") ?? model.items[0]
        model.pick(item, action: .copy)
        check(pb.data(forType: .init(ClipType.source)).map { String(decoding: $0, as: UTF8.self) } == AppModel.ownBundleID,
              "what we put on the clipboard says it comes from us")
        model.settings.restoreAfterPick = true
        var atPaste: [NSPasteboard.PasteboardType] = []
        model.pick(item, action: .paste) { atPaste = pb.types ?? [] }
        check(atPaste.contains(.init("org.nspasteboard.TransientType")), "a paste that puts the clipboard back is marked as passing")
        check(pb.types?.contains(.init("org.nspasteboard.TransientType")) == false, "…the clipboard put back isn't")
        model.settings.restoreAfterPick = saved.restoreAfterPick
        model.settings.markOwnWrites = false
        model.pick(item, action: .copy)
        check(pb.data(forType: .init(ClipType.source)) == nil, "…unless that's switched off")

        // The Rules and Actions window.
        let rs = controller.rulesState
        rs.addRule(Rules.templates()[0])
        check(model.settings.copyRules.count == 1 && rs.place == .rule(model.settings.copyRules[0].id), "a rule from a template")
        rs.addAction()
        check(model.settings.customActions.count == 3, "a new action")
        rs.tryAction = { a, s, done in done(System.runAction(a, s)) }
        rs.actionInput = "try"
        rs.runTest(model.settings.customActions[0])
        check(rs.actionResult == "TRY!", "the action editor's Run shows the result")
        rs.deleteSelected()
        check(model.settings.customActions.count == 2, "deleting it")
        rs.place = .rule(model.settings.copyRules[0].id)
        let host = NSHostingController(rootView: RulesView(state: rs, model: model))
        let size = host.sizeThatFits(in: CGSize(width: RulesView.minSize.width, height: RulesView.minSize.height))
        check(size.width <= RulesView.minSize.width, "the Rules window fits its minimum width (\(Int(size.width)) pt)")
        controller.showRules()
        check(System.recorded.contains("show \(L("Rules and Actions"))"), "the Rules window opens (recorded)")
    }
}
