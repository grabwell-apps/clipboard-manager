import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M16: nested and smart collections, their own order, limits, memory only, app-aware places, tag styles and the
    /// tag manager, duplicate, pasting or dropping into the history window, profiles.
    static func runM16(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        for c in model.collections { model.deleteCollection(c) }
        model.refresh()
        model.undoSteps = []
        var now = Date()
        model.clock = { now = now.addingTimeInterval(3); return now }
        let saved = model.settings
        defer { model.clock = { Date() }; model.settings = saved }
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); _ = model.clock(); model.tick() }
        func find(_ text: String) -> ClipItem? { model.items.first { $0.plainText == text } }
        for t in ["https://apple.com", "notes for later", "https://example.org/a", "invoice 42"] { copy(t) }
        let hs = controller.historyState
        hs.query = ""; hs.searchText = ""

        // Nested collections (6.14).
        let work = model.saveCollection(ClipCollection(name: "Work"))!
        var sub = ClipCollection(name: "Invoices"); sub.parent = work.id
        let invoices = model.saveCollection(sub)!
        check(model.history.collectionTree().map(\.depth) == [0, 1], "a collection can sit inside another")
        check(model.fileableCollections.map(\.id) == [work.id, invoices.id] && model.history.path(of: invoices.id) == "Work › Invoices",
              "menus name it with its path")

        // Smart collections (6.12).
        var s = ClipCollection(name: "Links"); s.smartQuery = "type:link"
        let smart = model.saveCollection(s)!
        hs.place = .collection(smart.id)
        check(hs.results.map(\.item.plainText) == ["https://example.org/a", "https://apple.com"], "a smart collection shows every matching item")
        check(!model.fileableCollections.contains { $0.id == smart.id }, "…and isn't offered for filing by hand")
        copy("https://new.example.com")
        check(hs.results.first?.item.plainText == "https://new.example.com", "…new matches appear by themselves")

        // Own order (6.13).
        for t in ["https://apple.com", "notes for later", "invoice 42"] { model.setCollection(find(t)!, work.id, member: true) }
        var w = model.history.collection(work.id)!; w.manualOrder = []
        _ = model.saveCollection(w)
        hs.place = .collection(work.id)
        check(hs.reorderable != nil && hs.sections(hs.results).count == 1, "a collection in its own order is one list")
        let rows = hs.results
        hs.moveRows(rows, from: [2], to: 0)
        check(hs.results.map(\.item.plainText) == ["https://apple.com", "invoice 42", "notes for later"], "dragging a row reorders the collection")

        // Limits and memory only (6.16).
        w = model.history.collection(work.id)!; w.limit = 2
        _ = model.saveCollection(w)
        model.setCollection(find("https://example.org/a")!, work.id, member: true)
        check(model.history.members(of: work.id).count == 2 && find("https://apple.com") != nil, "a limit keeps the newest members; the rest stay in the history")
        var m = ClipCollection(name: "Scratch"); m.memoryOnly = true
        let scratch = model.saveCollection(m)!
        copy("throwaway")
        model.setCollection(find("throwaway")!, scratch.id, member: true)
        check((try? model.history.dropMemoryOnlyItems()) == 1, "a memory-only collection's items go when the app starts again")

        // App-aware places (6.22).
        var a = model.history.collection(invoices.id)!; a.apps = ["com.example.books"]
        _ = model.saveCollection(a)
        check(model.collection(forApp: "com.example.books")?.id == invoices.id && model.collection(forApp: "com.example.other") == nil,
              "a collection can name the apps it opens for")
        if let front = AppModel.frontmostBundleID() {
            a.apps = [front]; _ = model.saveCollection(a)
            controller.popup.open(byShortcut: false)
            check(controller.popup.state.tab == .collection(invoices.id), "the popup opens on it when that app is in front")
            controller.popup.close()
            a.apps = []; _ = model.saveCollection(a)
        }

        // Duplicate (6.20).
        let before = model.items.count
        let dup = model.duplicate(find("notes for later")!)
        check(model.items.count == before + 1 && dup?.plainText == "notes for later" && dup?.customTitle == "notes for later copy", "Duplicate makes a second item")

        // Paste or drop into the window (6.19).
        hs.place = .collection(invoices.id)
        pb.clearContents(); pb.setString("pasted into the window", forType: .string)
        hs.pasteIn()
        let pasted = find("pasted into the window")
        check(pasted?.collections.contains(invoices.id) == true && hs.selection == [pasted!.id], "⌘V in the window adds an item to the collection shown")
        hs.addContents([ClipContent(type: ClipType.plainText, data: Data("dropped in".utf8))])
        check(find("dropped in")?.collections.contains(invoices.id) == true, "dropping text adds it too")

        // Tags (6.17).
        model.change(find("invoice 42")!.id) { $0.tags = ["money", "todo"] }
        model.change(find("dropped in")!.id) { $0.tags = ["to-do"] }
        model.settings.tagColors["money"] = "#00AA00"
        check(TagStyle.color("money", model) != nil && TagStyle.color("todo", model) == nil, "a tag can have a colour")
        _ = try? model.history.renameTag("to-do", to: "todo")
        check(model.history.tagCounts().map(\.tag) == ["money", "todo"] && model.history.tagCounts().last?.count == 2, "renaming to an existing tag merges them")
        let tm = NSHostingController(rootView: TagManager(model: model) {}).sizeThatFits(in: CGSize(width: 420, height: 360))
        check(tm.width <= 420, "the tag manager fits 420 pt (\(Int(tm.width)))")
        let cs = NSHostingController(rootView: CollectionSheet(model: model, collection: model.history.collection(work.id)!) {})
            .sizeThatFits(in: CGSize(width: 460, height: 440))
        check(cs.width <= 460, "the collection sheet fits 460 pt (\(Int(cs.width)))")

        // Profiles (10.20).
        check(model.addProfile("Work Stuff") && !model.addProfile("work stuff") && !model.addProfile("!!"), "profiles need a new, usable name")
        System.resetRecorded()
        model.switchProfile(to: "Work Stuff")
        check(System.recorded == ["relaunch"] && model.settings.activeProfile == "Work Stuff", "switching profile starts the app again on it")
        model.settings.activeProfile = ""
        let file = AppPaths.supportDirectory.appendingPathComponent(Profiles.fileName(for: "Work Stuff"))
        FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8))
        model.deleteProfile("Work Stuff")
        check(!model.settings.profiles.contains("Work Stuff") && !FileManager.default.fileExists(atPath: file.path), "deleting a profile removes its history file")
        hs.place = .all
    }
}
