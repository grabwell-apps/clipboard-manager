import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M2: kinds, saved, collections, tabs, typed filters, the history window, rules, refusals, export and backup.
    static func runM2(model: AppModel, controller: AppController, clip: Clipboard, setClock: (@escaping () -> Date) -> Void) {
        let pb = clip.pasteboard
        func copy(_ text: String) {
            pb.clearContents(); pb.setString(text, forType: .string); model.tick()
        }
        try? model.history.clear(includingPinned: true)
        copy("https://example.com/page")
        copy("someone@example.com")
        copy("+1 (555) 123-4567")
        copy("func add(a: Int) -> Int {\n    return a + 1;\n}")
        copy("plain words here")
        let kinds = Dictionary(uniqueKeysWithValues: model.items.map { ($0.displayTitle, $0.category) })
        check(kinds["https://example.com/page"] == .link && kinds["someone@example.com"] == .email && kinds["+1 (555) 123-4567"] == .phone
              && kinds["plain words here"] == .text && model.items.contains { $0.category == .code }, "copies are sorted into kinds")

        // Saved and collections
        let words = model.items.first { $0.displayTitle == "plain words here" }!
        model.toggleSaved(words)
        check(model.history.item(words.id)?.saved == true, "⌘S marks an item saved")
        let recipes = model.saveCollection(ClipCollection(name: "Recipes", symbol: "book", color: "#FF8800", note: "Food"))!
        model.setCollection(words, recipes.id, member: true)
        check(model.history.item(words.id)?.collections == [recipes.id], "an item joins a collection")
        model.change(words.id) { $0.note = "grandma's"; $0.tags = ["family"]; $0.customTitle = "Cake" }
        check(Browse.results(model, place: .all, query: "grandma", searchAll: false).map(\.item.id) == [words.id], "notes are searched")
        check(Browse.results(model, place: .all, query: "tag:family", searchAll: false).count == 1, "tag: filters")
        check(Browse.results(model, place: .all, query: "in:rec", searchAll: false).count == 1, "in: filters by collection")
        check(Browse.results(model, place: .all, query: "type:link", searchAll: false).count == 1, "type: filters")
        check(Browse.results(model, place: .all, query: "is:saved", searchAll: false).count == 1, "is:saved filters")
        check(Browse.results(model, place: .all, query: "date:today", searchAll: false).count == 5, "date:today filters")
        check(Browse.results(model, place: .kind(.email), query: "", searchAll: false).count == 1, "a place shows its kind")
        check(Browse.results(model, place: .kind(.email), query: "Cake", searchAll: true).count == 1, "search everything looks beyond the place")

        // Clear keeps saved items
        copy("temporary")
        model.clear(includingPinned: false)
        check(model.items.map(\.id) == [words.id], "Clear keeps saved items")

        // Popup tabs and the ⇧ / ⌃ picks
        copy("one"); copy("two"); copy("https://grabwell.app")
        let popup = PopupController(model: model)
        var pastes = 0
        popup.paste = { pastes += 1 }
        popup.open(byShortcut: false)
        let st = popup.state
        check(st.tabs.contains(.saved) && st.tabs.contains(.kind(.link)) && st.tabs.contains(.collection(recipes.id)), "picker tabs list saved, kinds and collections")
        popup.handleKey(keyCode: 48, modifiers: 0, characters: "\t")
        check(st.tab == st.tabs[1], "Tab moves to the next tab")
        popup.handleKey(keyCode: 30, modifiers: Shortcut.command, characters: "]")
        check(st.tab == st.tabs[2], "⌘] moves to the next tab")
        popup.handleKey(keyCode: 48, modifiers: Shortcut.shift, characters: "\t")
        popup.handleKey(keyCode: 48, modifiers: Shortcut.shift, characters: "\t")
        check(st.tab == .all, "⇧Tab goes back")
        st.query = "two"
        let two = st.selectedItem
        popup.handleKey(keyCode: 36, modifiers: Shortcut.shift, characters: "\r")
        check(pastes == 1 && pb.string(forType: .string) == "two" && model.history.item(two!.id) == nil, "⇧Return pastes and removes")
        popup.open(byShortcut: false)
        st.query = "one"
        let one = st.selectedItem
        popup.handleKey(keyCode: 36, modifiers: Shortcut.control, characters: "\r")
        check(pastes == 1 && model.history.item(one!.id) == nil, "⌃Return removes without pasting")
        popup.close()

        // History window
        let hs = controller.historyState
        hs.place = .all
        let sections = hs.sections(hs.results)
        check(sections.first?.title == L("Today") && sections.flatMap(\.rows).count == model.items.count, "the window groups items by day")
        hs.query = "grabwell"
        check(hs.sections(hs.results).first?.title == L("Results"), "a search shows results in match order")
        hs.query = ""
        hs.selection = [words.id]
        System.resetRecorded()
        hs.use(model.history.item(words.id)!, .paste)
        check(pb.string(forType: .string) == "plain words here" && System.recorded.contains("paste"), "use pastes from the window")
        let host = NSHostingController(rootView: HistoryWindowView(state: hs, app: controller))
        check(host.sizeThatFits(in: CGSize(width: 820, height: 440)).width <= 820, "the history window fits its minimum size")
        model.newItem(text: "typed by hand", name: "Typed", saved: true, collection: recipes.id)
        check(model.items.contains { $0.customTitle == "Typed" && $0.saved && $0.collections == [recipes.id] }, "New Item adds a saved item to a collection")

        // Kind rules, ageing, launch rules
        var s = model.settings
        s.setRule(KindRule(maxItems: 1), for: .text)
        model.settings = s
        check(model.items.filter { $0.category.ruleKind == .text && !$0.isKept }.count <= 1, "a kind's item limit applies")
        s.kindRules = [:]
        model.settings = s
        check(Browse.ruleLine(KindRule(maxItems: 5, keepForHours: 24), globalLimit: 500).contains("5"), "the header explains a kind's rule")

        // Refusals: one app copying over and over
        let fixed = Date()
        setClock { fixed }
        for n in 0..<7 { copy("loop \(n)") }
        check(model.refusals.first?.reason.contains("over and over") == true && !model.items.contains { $0.displayTitle == "loop 6" },
              "an app copying in a loop is refused, with the reason")
        var later = fixed.addingTimeInterval(100)
        setClock { later = later.addingTimeInterval(1); return later }

        // Export and backup
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grabwell-clipboard-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exported = Export.item(model.history.item(words.id)!, model: model, into: dir)
        check(exported.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == "plain words here", "Export writes one item")
        let json = Export.library(model, asCSV: false, into: dir).flatMap { try? Data(contentsOf: $0) }
        check(json.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] }?.count == model.items.count, "the library exports as JSON")
        let csv = Export.library(model, asCSV: true, into: dir).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        check(csv?.components(separatedBy: "\r\n").filter { !$0.isEmpty }.count == model.items.count + 1, "the library exports as CSV")
        let backup = Export.backup(model, into: dir)
        let count = model.items.count
        try? model.history.clear(includingPinned: true)
        try? model.history.deleteCollection(recipes.id)
        let restored = backup.flatMap { Export.restore(model, from: $0) }
        check(restored == count && model.items.count == count && model.collections.map(\.name) == ["Recipes"]
              && model.items.contains { $0.collections.count == 1 && $0.note == "grandma's" }, "a backup restores items, notes and collections")
        check(Export.restore(model, from: backup!) == 0, "restoring twice adds nothing")

        // Windows fit their minimum sizes
        let help = NSHostingController(rootView: HelpView(model: model, tryIt: {}))
        check(help.sizeThatFits(in: CGSize(width: 460, height: 100_000)).width <= 460, "Help fits its minimum width")
        for tab in SettingsTab.allCases {
            let h = NSHostingController(rootView: SettingsView(model: model, app: controller, tab: tab).page(tab).padding(20))
            let w = h.sizeThatFits(in: CGSize(width: SettingsView.minWidth, height: 100_000)).width
            check(w <= SettingsView.minWidth, "Settings › \(tab.title) still fits with M2 settings (\(Int(w)) pt)")
        }
    }
}
