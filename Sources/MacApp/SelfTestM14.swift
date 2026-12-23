import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M14: more text tools, filters (live result, keys on the selection, export and import), splitting into items,
    /// colours as a kind, pasting one stored format, items as files, the formats view and the storage window.
    static func runM14(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        model.refresh()
        model.undoSteps = []
        var now = Date()
        model.clock = { now = now.addingTimeInterval(3); return now }
        let saved = model.settings
        defer { model.clock = { Date() }; model.settings = saved }
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); _ = model.clock(); model.tick() }
        func find(_ text: String) -> ClipItem? { model.items.first { $0.plainText == text } }
        controller.popup.paste = { System.pressPaste() }
        model.settings.textFilters = TextFilter.examples()

        // Colours are a kind of their own (row 8.24).
        copy("#3478F6")
        copy("#123")
        check(find("#3478F6")?.category == .color && find("#123")?.category != .color, "a colour copy is a colour; an issue number isn't")
        check(TextTransform.colorRGB.apply("#3478F6") == "rgb(52, 120, 246)", "a colour converts to rgb()")

        // New text tools (row 8.14) appear in the Transform tab.
        check(TextTransform.allCases.count == 41, "41 text tools")
        copy("user first name")
        let words = find("user first name")!
        let tools = controller.toolsState
        tools.show(words, tab: .transform)
        tools.transform = .camel
        check(tools.result == "userFirstName", "camelCase in the Transform tab")

        // Filters (row 8.13): a live result in the Tools window.
        copy("b\na\n\nb")
        let list = find("b\na\n\nb")!
        tools.show(list, tab: .filters)
        let sql = model.settings.textFilters.first { $0.name == "SQL IN List" }!
        tools.filterID = sql.id
        check((try? tools.filterOutput?.get()) == "('b', 'a')", "a filter's result shows live")
        tools.addFilter()
        check(model.settings.textFilters.count == 5 && tools.filterIndex == 4, "a new filter is added and shown")
        model.settings.textFilters[4].steps = [.replace(find: "(", with: "", regex: true)]
        if case .failure(let e)? = tools.filterOutput { check(e.step == 0, "a step that can't run is named") } else { check(false, "a step that can't run is named") }
        tools.duplicateFilter()
        check(model.settings.textFilters.count == 6 && model.settings.textFilters[5].name.hasSuffix(L("Copy").components(separatedBy: " ").last ?? ""), "duplicating a filter")
        tools.deleteFilter(); tools.deleteFilter()
        check(model.settings.textFilters.count == 4, "deleting filters")

        // Export and import (row 8.16), into the scratch folder.
        let folder = AppPaths.supportDirectory.appendingPathComponent("selftest-filters", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = tools.exportFilters(into: folder)
        check(file.map { FileManager.default.fileExists(atPath: $0.path) } == true, "filters export to a file")
        let added = file.map { tools.importFilters(from: $0) } ?? 0
        check(added == 4 && model.settings.textFilters.count == 8 && Set(model.settings.textFilters.map(\.id)).count == 8,
              "importing them adds copies; nothing is replaced")
        model.settings.textFilters = TextFilter.examples()
        let md = model.settings.textFilters.first { $0.name == "Markdown Bullet List" }!

        // A filter from an item's menu makes a new item (row 8.13).
        model.runFilterOn(md, list)
        check(find("- b\n- a\n- b") != nil && pb.string(forType: .string) == "- b\n- a\n- b", "running a filter on an item makes a new item")

        // A filter's key runs it on the selection and pastes over it (row 8.15).
        System.resetRecorded()
        controller.perform(.filter(md.id))
        check(System.recorded.contains("run action \(md.name)") && System.recorded.contains("paste"), "a filter's key filters the selection and pastes")
        check(GlobalCommand.filter(md.id).title(model).contains(md.name), "the Shortcuts page names the filter")
        model.settings.keyBindings = [KeyBinding(.filter(md.id), nil)]
        model.settings.textFilters.removeAll { $0.id == md.id }
        check(model.settings.keyBindings.isEmpty, "deleting a filter drops its key")
        let act = AppModel.filterAction(sql, output: .clipboard)
        model.settings.customActions = [act]
        controller.runAction(act, on: list)
        check(pb.string(forType: .string) == "('b', 'a')", "a filter can be an action (for rules and the Actions menu)")

        // Split into items (row 8.25).
        copy("x, y,, z")
        let csv = find("x, y,, z")!
        tools.show(csv, tab: .split)
        model.settings.splitter = Splitter(by: .commas)
        check(tools.splitPieces == ["x", "y", "z"], "splitting at commas skips empty pieces")
        check(tools.splitIntoItems() == 3, "Make 3 Items")
        check(model.items.prefix(3).map(\.plainText) == ["x", "y", "z"], "…the first piece ends up at the top")

        // Paste one stored format, or the source of rich text (row 3.24).
        let rich = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("hi".utf8)),
                                       ClipContent(type: ClipType.html, data: Data("<b>hi</b>".utf8))])
        let r = try! model.history.add(rich)
        model.refresh()
        System.resetRecorded()
        controller.pasteFormat(r, ClipType.html, asSource: true)
        check(pb.string(forType: .string) == "<b>hi</b>" && System.recorded.contains("paste"), "Paste As › HTML Code as Text")
        controller.pasteFormat(r, ClipType.html, asSource: false)
        check(pb.types?.contains(.html) == true && pb.string(forType: .string) == nil, "Paste As › Web page pastes only that format")
        check(model.items.count == model.history.items.count && find("<b>hi</b>") == nil, "…and isn't kept as a new copy")

        // Copy and paste as a file (row 3.25), cleaned after a day.
        System.resetRecorded()
        controller.itemAsFile(words, paste: false)
        let url = (pb.propertyList(forType: .fileURL) as? String).flatMap(URL.init(string:))
        check(url?.lastPathComponent == "user first name.txt" && url.map { (try? String(contentsOf: $0, encoding: .utf8)) == "user first name" } == true,
              "Copy as File puts a file named from the text on the clipboard")
        controller.itemAsFile(words, paste: true)
        check(System.recorded.contains("paste") && System.recorded.contains { $0.hasPrefix("paste file") }, "Paste as File pastes it")
        check(model.cleanSharedFiles(now: Date()) == 0, "new files stay")
        check(model.cleanSharedFiles(now: Date().addingTimeInterval(25 * 3600)) == 2, "files go after a day")

        // The formats view (row 7.18).
        let fs = controller.formatsState
        fs.show(r)
        check(fs.contents.count == 2 && fs.mode == .text, "the formats view lists two formats")
        fs.type = ClipType.html; fs.mode = .hex
        check(fs.shownText.hasPrefix("00000000  3c 62 3e"), "…shows one as hex")
        fs.removeCurrent()
        check(model.history.item(r.id)?.types == [ClipType.plainText], "Remove This Format")
        fs.removeCurrent()
        check(model.history.item(r.id)?.types == [ClipType.plainText], "…the last format stays")
        _ = model.undo()
        check(model.history.complete(model.history.item(r.id)!).types.count == 2, "Undo puts the format back")

        // The storage window (row 16.10).
        let ss = controller.storageState
        ss.reload()
        check(ss.rows.count == model.history.items.count && ss.rows.map(\.bytes) == ss.rows.map(\.bytes).sorted(by: >), "storage lists every item, largest first")
        ss.format = ClipType.html
        check(ss.shown.map(\.id) == [r.id], "…filtered by format")
        System.resetRecorded()
        check(ss.removeFormatFromShown() == 1 && System.recorded.contains { $0.hasPrefix("ask") }, "removing a format from the shown items asks first")
        ss.format = ""
        ss.selection = [find("x")!.id]
        ss.delete()
        check(find("x") == nil, "deleting from the storage window")

        // Every window fits its minimum size.
        for tab in [ToolsTab.filters, .split] {
            tools.show(list, tab: tab)
            let h = NSHostingController(rootView: ToolsView(state: tools)).sizeThatFits(in: CGSize(width: 680, height: 440))
            check(h.width <= 680, "the Tools window's \(tab.rawValue) tab fits 680 pt (\(Int(h.width)))")
        }
        fs.show(r)
        let f = NSHostingController(rootView: FormatsView(state: fs)).sizeThatFits(in: CGSize(width: 560, height: 360))
        check(f.width <= 560, "the formats view fits 560 pt (\(Int(f.width)))")
        let s = NSHostingController(rootView: StorageView(state: ss)).sizeThatFits(in: CGSize(width: 640, height: 380))
        check(s.width <= 640, "the storage window fits 640 pt (\(Int(s.width)))")
        System.resetRecorded()
        controller.showStorage()
        controller.showFormats(r)
        check(System.recorded.contains("show \(L("Storage"))") && System.recorded.contains("show \(L("Formats"))"), "both windows open (recorded)")
    }
}
