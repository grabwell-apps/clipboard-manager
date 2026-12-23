import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M11: where a copy came from, undo, delete recent, timed clear, archive, the lower-limit warning, search
    /// operators, wrong keyboard layout, search history, Find Similar, Show in Context, filters and Clean Up.
    static func runM11(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        model.undoSteps = []
        var now = Date()
        model.clock = { now = now.addingTimeInterval(3); return now }
        defer { model.clock = { Date() } }
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); model.tick() }
        func find(_ text: String) -> ClipItem? { model.items.first { $0.plainText == text } }

        // Where a copy came from (row 1.22).
        System.testWindowTitle = "Release notes — Example"
        pb.clearContents()
        pb.setString("from the web", forType: .string)
        pb.setData(Data("https://www.example.com/notes".utf8), forType: .init("org.chromium.source-url"))
        model.tick()
        System.testWindowTitle = nil
        let web = find("from the web")
        check(web?.sourceURL == "https://www.example.com/notes" && web?.windowTitle == "Release notes — Example",
              "a copy keeps its page address and window title")
        let archive = try? PropertyListSerialization.data(fromPropertyList: ["WebMainResource": ["WebResourceURL": "https://www.apple.com/mac/"]], format: .binary, options: 0)
        check(SourceDetails.url(from: [ClipContent(type: "com.apple.webarchive", data: archive ?? Data())]) == "https://www.apple.com/mac/",
              "Safari's web archive gives the page address too")
        check(Browse.results(model, place: .all, query: "site:example.com", searchAll: false).count == 1
              && Browse.results(model, place: .all, query: "Release notes", searchAll: false).count == 1,
              "site: and the window title find it")

        // Undo (row 10.13).
        for t in ["apple pie", "apple crumble", "tea time"] { copy(t) }
        let pie = find("apple pie")!
        model.delete(pie)
        check(find("apple pie") == nil && model.canUndo, "a delete can be undone")
        let popup = controller.popup
        popup.open(byShortcut: false)
        _ = popup.handleKey(keyCode: 6, modifiers: Shortcut.command, characters: "z")
        check(find("apple pie") != nil, "⌘Z in the popup brings it back")
        popup.close()
        let count = model.items.count
        model.clear(includingPinned: false, confirm: false)
        check(model.items.isEmpty, "Clear empties the history")
        model.undo()
        check(model.items.count == count, "…and Undo puts it all back")
        let tea = find("tea time")!
        model.edit(tea, title: "Renamed", pin: nil, text: nil)
        check(model.history.item(tea.id)?.customTitle == "Renamed", "an edit is saved")
        model.undo()
        check(model.history.item(tea.id)?.customTitle == nil, "…and can be undone")

        // Delete recent (row 10.15) and timed clear (rows 10.16, 15.24).
        let keep = find("apple crumble")!
        model.toggleSaved(keep)
        let deleted = model.deleteRecent(minutes: 5, now: now)
        check(deleted == count - 1 && find("apple crumble") != nil, "Delete Recent takes what was copied in the last minutes; saved items stay")
        model.undo()
        controller.wipeNow()
        check(model.items.map(\.id) == [keep.id], "the timed clear leaves saved items")
        model.undo()
        check(model.items.count == count, "…and can be undone too")

        // Archive what the limits remove (row 10.17).
        let folder = Archive.folder(model.settings)
        try? FileManager.default.removeItem(at: folder)
        model.settings.archiveTrimmed = true
        model.settings.historyLimit = 1
        let file = folder.appendingPathComponent(Archive.fileName(Date()))
        let archived = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        check(archived.contains("apple pie") && archived.contains("https://www.example.com/notes"),
              "items the limit removes are written to the day's archive file")
        check(folder.path.hasPrefix(AppPaths.supportDirectory.path), "the self-test's archive is a scratch folder")
        model.settings.archiveTrimmed = false
        model.settings.historyLimit = 0
        try? FileManager.default.removeItem(at: folder)

        // Lower limits ask first (row 10.14).
        for t in ["one", "two", "three", "four"] { copy(t) }
        let storage = StoragePane(model: model, app: controller)
        System.resetRecorded()
        storage.guarded(\.historyLimit).wrappedValue = 2
        check(System.recorded.contains { $0.hasPrefix("ask ") && $0.contains("items now?") }, "a lower limit that deletes items asks first")
        model.settings.historyLimit = 0

        // Search operators (row 5.19), wrong layout (5.16), search history (5.18).
        copy("apple pie")
        copy("apple crumble")
        let state = popup.state
        popup.open(byShortcut: false)
        state.query = "apple -pie"
        check(state.results.map { $0.item.plainText } == ["apple crumble"], "apple -pie leaves out the pie")
        check(SearchWords.explain("apple -pie") == String(format: L("Finds items with %@, but not %@."), "“apple”", "“pie”"),
              "the query is read back in plain words")
        KeyboardLayouts.testLayouts = [["q": 1, "w": 2, " ": 9], ["й": 1, "ц": 2, " ": 9]]
        copy("qw note")
        state.query = "йц"
        check(state.results.first?.item.plainText == "qw note", "text typed with the other keyboard layout still finds")
        KeyboardLayouts.testLayouts = nil
        popup.pick(state.results[0].item, .copy)
        check(model.settings.recentSearches.first == "йц", "a search that was used is remembered")
        popup.open(byShortcut: false)
        _ = popup.handleKey(keyCode: 37, modifiers: Shortcut.command, characters: "l")
        check(state.query == "йц", "⌘L brings back the last search")

        // Find Similar (5.18) and Show in Context (5.15).
        let crumble = find("apple crumble")!
        check(AppModel.similarQuery(crumble) == "apple crumble", "Find Similar searches with the item's first line")
        state.query = "crumble"
        popup.showInContext(crumble)
        check(state.query.isEmpty && state.selectedItem?.id == crumble.id, "Show in Context leaves the search with the item still selected")
        popup.close()
        let hs = controller.historyState
        hs.query = "crumble"
        check(hs.searchText == "crumble", "the history window searches (no delay set)")
        hs.showInContext(crumble.id)
        check(hs.query.isEmpty && hs.selection == [crumble.id] && hs.scrollTarget == crumble.id, "…and shows an item in context there too")

        // The filter menu writes typed filters (row 5.17).
        hs.setFilter("type", "link")
        hs.setFilter("type", "text")
        hs.setFilter("date", "2026-12-01..2026-12-10")
        check(hs.query == "type:text date:2026-12-01..2026-12-10 ", "filters replace one of their kind")
        hs.clearFilters()
        check(hs.query.isEmpty, "Clear Filters takes them out")

        // Clean Up (row 10.18).
        copy("Hello world")
        copy("hello   WORLD")
        let cu = controller.cleanUpState
        cu.criteria = CleanUpCriteria()
        cu.criteria.duplicates = true
        check(cu.found.map { $0.plainText } == ["Hello world"], "Clean Up finds the older copy of the same text")
        System.resetRecorded()
        cu.deleteFound()
        check(find("Hello world") == nil && System.recorded.contains { $0.hasPrefix("ask ") }, "…and deletes it after asking")
        cu.compact()
        check(cu.lastCompact != nil, "the history file can be compacted")
        let host = NSHostingController(rootView: CleanUpView(state: cu))
        check(host.sizeThatFits(in: CGSize(width: 520, height: 100_000)).width <= 520, "the Clean Up window fits its minimum width")
        cu.criteria = CleanUpCriteria()
    }
}
