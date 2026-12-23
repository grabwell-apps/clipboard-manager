import AppKit
import ClipCore
import Observation

/// The rows under the list: Clear (Clear all while ⇧ is held), History Window…, Emoji & Symbols…, Settings…,
/// About, Quit.
enum FooterRow: String, CaseIterable, Identifiable {
    case clear, window, emoji, settings, about, quit
    var id: String { rawValue }
}

/// What the popup shows right now: the search text, the results, the highlighted row and the held modifiers.
@Observable
final class PopupState {
    var query = "" { didSet { if query != oldValue { refreshResults(keepSelection: false) } } }
    /// The open tab (Recent, Saved, a kind or a collection).
    var tab: Place = .all { didSet { if tab != oldValue { refreshResults(keepSelection: false) } } }
    /// The row that flashes to confirm a pick.
    var flashing: Int64?
    /// Items picked for Paste All / One by One / Copy as one, in the order they were picked.
    var marked: [Int64] = []
    /// Kept open while switching apps (every new open starts unpinned).
    var keptOpen = false
    private(set) var results: [SearchResult] = []
    /// Highlighted row: an index into `results`, then the footer rows after them.
    var selected: Int?
    /// Modifier keys held now (for the row hints, and Clear → Clear all with ⇧).
    var heldModifiers: UInt = 0
    /// The app a paste will go to, named in the header (row 2.25); nil: none.
    var target: String?
    var showPreview = false
    /// Bumped to ask the list to scroll the highlighted row into view.
    var scrollRequest = 0
    /// Bumped on every open, to put the typing focus back in the search field.
    var focusRequest = 0

    @ObservationIgnored let model: AppModel

    init(model: AppModel) { self.model = model }

    var footer: [FooterRow] { model.settings.showFooter ? FooterRow.allCases : [] }
    var rowCount: Int { results.count + footer.count }

    var selectedItem: ClipItem? {
        guard let s = selected, s < results.count else { return nil }
        return results[s].item
    }

    var selectedFooter: FooterRow? {
        guard let s = selected, s >= results.count, s - results.count < footer.count else { return nil }
        return footer[s - results.count]
    }

    /// Results recomputed after a search change or a history change. A history change keeps the highlighted
    /// item when it is still there; otherwise the row in its place (so after a delete, the neighbour is highlighted).
    func refreshResults(keepSelection: Bool = true) {
        let previousID = selectedItem?.id
        let previousIndex = selected
        if !tabs.contains(tab) { tab = .all; return }
        results = Browse.results(model, place: tab, query: query, searchAll: model.settings.searchAllTabs)
        if keepSelection, let previousID, let i = results.firstIndex(where: { $0.item.id == previousID }) {
            selected = i
        } else if keepSelection, let previousIndex, previousIndex < rowCount, rowCount > 0 {
            selected = min(previousIndex, max(0, results.count - 1))
        } else {
            selectFirst()
        }
    }

    /// Row 2.24: the item kept for "after the last pasted" or "where I left it".
    var rememberedRow: Int64?

    /// On opening: highlights the row the setting asks for (the default is `selectFirst`).
    func applyOpenSelection() {
        let ids = results.map(\.item.id)
        let firstUnpinned = results.firstIndex { !$0.item.isPinned }
        if let i = model.settings.openSelection.index(in: ids, firstUnpinned: firstUnpinned, remembered: rememberedRow) {
            selected = i
            scrollRequest += 1
        }
    }

    /// Highlights the first match while searching; with an empty search, the first unpinned item (pins at the top
    /// are skipped, as the most recent copy is what one usually wants).
    func selectFirst() {
        if results.isEmpty { selected = nil; return }
        if query.isEmpty, let i = results.firstIndex(where: { !$0.item.isPinned }) { selected = i } else { selected = 0 }
        scrollRequest += 1
    }

    func move(by delta: Int) {
        guard rowCount > 0 else { return }
        let current = selected ?? (delta > 0 ? -1 : rowCount)
        selected = max(0, min(rowCount - 1, current + delta))
        scrollRequest += 1
    }

    func moveToStart() { if rowCount > 0 { selected = 0; scrollRequest += 1 } }
    func moveToEnd() { if !results.isEmpty { selected = results.count - 1; scrollRequest += 1 } }

    /// Hold-and-cycle: moves down through the items only (never onto the footer), wrapping to the top.
    func cycle() {
        guard !results.isEmpty else { return }
        if let s = selected, s < results.count - 1 { selected = s + 1 } else { selected = 0 }
        scrollRequest += 1
    }

    /// The n-th (1-based) unpinned result, which ⌘n picks.
    func numbered(_ n: Int) -> ClipItem? {
        let unpinned = results.filter { !$0.item.isPinned }
        return n >= 1 && n <= unpinned.count ? unpinned[n - 1].item : nil
    }

    /// The number shown on a row (1–9 for the first nine unpinned results).
    func number(of item: ClipItem) -> Int? {
        guard !item.isPinned else { return nil }
        var n = 0
        for r in results where !r.item.isPinned {
            n += 1
            if r.item.id == item.id { return n <= 9 ? n : nil }
            if n >= 9 { return nil }
        }
        return nil
    }

    var tabs: [Place] {
        // Snippets stay reachable when the other tabs are switched off.
        var t = model.settings.pickerTabs ? Browse.tabs(model) : (model.snippetStore?.items.isEmpty == false ? [.all, .snippets] : [.all])
        // A tab opened by its own key (Saved, a collection) shows even when it isn't in the strip.
        if !t.contains(tab) { t.append(tab) }
        return t
    }

    /// Next or previous tab, wrapping.
    func switchTab(by delta: Int) {
        let t = tabs
        guard t.count > 1, let i = t.firstIndex(of: tab) else { return }
        tab = t[(i + delta + t.count) % t.count]
    }

    func toggleMark(_ id: Int64) {
        if let i = marked.firstIndex(of: id) { marked.remove(at: i) } else { marked.append(id) }
    }

    func mark(_ id: Int64) { if !marked.contains(id) { marked.append(id) } }

    /// The marked items, in picking order.
    var markedItems: [ClipItem] { marked.compactMap { model.history.item($0) } }

    func pinned(letter: String) -> ClipItem? { results.first { $0.item.pin == letter }?.item }
}
