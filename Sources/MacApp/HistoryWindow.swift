import AppKit
import ClipCore
import SwiftUI
import UniformTypeIdentifiers

/// The history window: sidebar of places, the list grouped by day, and an inspector for the selected item.
@Observable
final class HistoryWindowState {
    var place: Place = .all { didSet { if place != oldValue { selection = [] } } }
    var query = "" { didSet { if query != oldValue { selection = []; scheduleSearch() } } }
    /// What the list is filtered by: the query, once the search delay has passed (row 15.16).
    var searchText = ""
    @ObservationIgnored private var searchWork: DispatchWorkItem?
    /// An item to bring into view (row 5.15).
    var scrollTarget: Int64?
    var pickingDates = false
    var selection: Set<Int64> = []
    var peeking: Int64?
    var editingCollection: ClipCollection?
    /// The tag manager sheet (row 6.17).
    var managingTags = false
    var newItem = false
    @ObservationIgnored let model: AppModel
    /// Runs "use": copy, go back to the previous app, paste there when allowed.
    @ObservationIgnored var use: (ClipItem, PickAction) -> Void = { _, _ in }
    /// Paste All and Paste One by One into the previous app.
    @ObservationIgnored var pasteAll: ([ClipItem], Bool) -> Void = { _, _ in }
    @ObservationIgnored var oneByOne: ([ClipItem]) -> Void = { _ in }
    /// Adds items to the paste queue (rows 4.7, 16.8).
    @ObservationIgnored var addToQueue: ([ClipItem]) -> Void = { _ in }

    /// Items of a selection in list order (newest first, as shown).
    func ordered(_ ids: Set<Int64>) -> [ClipItem] { results.map(\.item).filter { ids.contains($0.id) } }

    /// Select all: every result except saved items and items in a collection (so a bulk delete can't take them).
    func selectAllResults() { selection = Set(results.map(\.item).filter { !$0.saved && $0.collections.isEmpty }.map(\.id)) }

    func copyAsOne(_ ids: Set<Int64>) {
        guard let text = Joining.joined(ordered(ids)) else { return }
        _ = model.saveSearchText(text)
    }

    func deleteWithCount(_ ids: Set<Int64>) {
        if ids.count > 1, System.ask(String(format: L("Delete %d items?"), ids.count), info: L("Undo (⌘Z) brings them back."),
                                     buttons: [L("Delete"), L("Cancel")]) != 0 { return }
        if ids.count == 1, model.settings.askBeforeDelete, let it = model.history.item(ids.first!),
           System.ask(String(format: L("Delete “%@”?"), String(model.shownTitle(it).prefix(60))), info: L("Undo (⌘Z) brings it back."),
                      buttons: [L("Delete"), L("Cancel")], suppression: L("Don't ask again"),
                      suppressed: { [model] off in if off { model.settings.askBeforeDelete = false } }) != 0 { return }
        model.delete(Array(ids))
        selection.subtract(ids)
    }

    init(model: AppModel) { self.model = model }

    var results: [SearchResult] { Browse.results(model, place: place, query: searchText, searchAll: model.settings.searchAllTabs) }

    private func scheduleSearch() {
        searchWork?.cancel()
        let delay = model.settings.searchDelay
        guard delay > 0, !query.isEmpty, !System.selfTest else { searchText = query; return }
        let w = DispatchWorkItem { [weak self] in self?.searchText = self?.query ?? "" }
        searchWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    /// Row 5.15: leaves the search and the place but keeps the item selected, among what was copied around it.
    func showInContext(_ id: Int64) {
        place = .all
        query = ""
        selection = [id]
        scrollTarget = id
    }

    /// Row 5.17: puts one typed filter in the search (replacing one with the same key), or takes it out.
    func setFilter(_ key: String, _ value: String?) {
        var words = query.split(separator: " ").map(String.init).filter { !$0.lowercased().hasPrefix(key + ":") }
        if let value { words.append(key + ":" + value) }
        query = words.isEmpty ? "" : words.joined(separator: " ") + " "
    }

    func clearFilters() {
        query = QueryFilter.parse(query).text
    }

    var selectedItem: ClipItem? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return model.history.item(id)
    }

    /// Sections: pinned first (when not searching), then one per day of last copy; a search shows one list in
    /// the order of its matches.
    func sections(_ results: [SearchResult]) -> [(title: String, rows: [SearchResult])] {
        if !QueryFilter.parse(searchText).text.isEmpty { return [(L("Results"), results)] }
        // Row 6.13: a collection in its own order is one list, in that order.
        if let c = reorderable { return [(c.name, results)] }
        var out: [(String, [SearchResult])] = []
        let pinned = results.filter(\.item.isPinned)
        if !pinned.isEmpty { out.append((L("Pinned"), pinned)) }
        let cal = Calendar.current
        var current: (Date, [SearchResult])?
        for r in results.filter({ !$0.item.isPinned }).sorted(by: { $0.item.lastCopiedAt > $1.item.lastCopiedAt }) {
            let day = cal.startOfDay(for: r.item.lastCopiedAt)
            if current?.0 == day { current!.1.append(r) } else {
                if let c = current { out.append((Self.dayTitle(c.0), c.1)) }
                current = (day, [r])
            }
        }
        if let c = current { out.append((Self.dayTitle(c.0), c.1)) }
        return out
    }

    static func dayTitle(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return L("Today") }
        if Calendar.current.isDateInYesterday(d) { return L("Yesterday") }
        return DateFormatter.localizedString(from: d, dateStyle: .full, timeStyle: .none)
    }
}

struct HistoryWindowView: View {
    @Bindable var state: HistoryWindowState
    let app: AppController
    private var model: AppModel { state.model }

    var body: some View {
        let results = state.results
        NavigationSplitView {
            Sidebar(state: state)
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 280)
        } content: {
            VStack(spacing: 0) {
                SetupCardsView(model: model, app: app)
                Header(state: state, count: results.count)
                if model.isLocked(state.place), !model.historyLocked {
                    LockedView(model: model, compact: true)
                } else {
                    ItemList(state: state, results: results)
                }
            }
            .navigationSplitViewColumnWidth(min: 280, ideal: 420)
        } detail: {
            if let item = state.selectedItem, !model.historyLocked, !model.hiddenIDs.contains(item.id) {
                Inspector(state: state, item: model.history.complete(item)).id(item.id)
                    .navigationSplitViewColumnWidth(min: 320, ideal: 380)
            } else {
                Text(state.selection.count > 1 ? String(format: L("%d items selected"), state.selection.count) : L("Select an item"))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationSplitViewColumnWidth(min: 320, ideal: 380)
            }
        }
        .searchable(text: $state.query, placement: .toolbar, prompt: Text(L("Search, or type: app: date: is: tag: in:")))
        .searchSuggestions {
            // Row 5.18: earlier searches while the field is empty.
            if state.query.isEmpty {
                ForEach(model.settings.recentSearches, id: \.self) { s in
                    Label(s, systemImage: "clock.arrow.circlepath").searchCompletion(s)
                }
            }
            ForEach(QueryFilter.suggestions(for: state.query, tags: Array(Set(model.items.flatMap(\.tags))).sorted(),
                                            collections: model.collections.map(\.name)), id: \.self) { s in
                Text(s).searchCompletion(Self.complete(state.query, with: s))
            }
        }
        .toolbar {
            ToolbarItemGroup {
                FilterMenu(state: state)
                Button { model.undo() } label: { Label(L("Undo"), systemImage: "arrow.uturn.backward") }
                    .keyboardShortcut("z").help(L("Undo the last delete, clear or edit (⌘Z)")).disabled(!model.canUndo)
                Toggle(isOn: Bindable(model).settings.searchAllTabs) { Label(L("Search everything"), systemImage: "square.stack.3d.up") }
                    .help(L("Search the whole history, not only the place chosen in the sidebar"))
                Button { state.newItem = true } label: { Label(L("New Item"), systemImage: "square.and.pencil") }
                    .keyboardShortcut("n").help(L("New item (⌘N)"))
                Button { ContinuityImport.popUp(in: NSApp.keyWindow, model: model) } label: { Label(L("Import from iPhone or iPad"), systemImage: "iphone") }
                    .help(L("Take a photo, scan a document or draw a sketch on an iPhone or iPad nearby; it joins the history"))
                Button { toggleSaved() } label: { Label(L("Save"), systemImage: "star") }
                    .keyboardShortcut("s").help(L("Save or unsave the selection (⌘S)")).disabled(state.selection.isEmpty)
                Button { deleteSelection() } label: { Label(L("Delete"), systemImage: "trash") }
                    .keyboardShortcut(.delete).help(L("Delete the selection (⌘⌫)")).disabled(state.selection.isEmpty)
                Menu {
                    Button(L("Select All Results")) { state.selectAllResults() }
                    Button(L("Select None")) { state.selection = [] }
                    Divider()
                    Button(L("Paste All")) { state.pasteAll(state.ordered(state.selection), false) }.disabled(state.selection.isEmpty)
                    Button(L("Paste One by One")) { state.oneByOne(state.ordered(state.selection)) }.disabled(state.selection.isEmpty)
                    Button(L("Add to Queue")) { state.addToQueue(state.ordered(state.selection)) }.disabled(state.selection.isEmpty)
                    Button(L("Copy as One")) { state.copyAsOne(state.selection) }.disabled(state.selection.isEmpty)
                    Divider()
                    Menu(L("Delete Recent")) {
                        ForEach(AppModel.recentChoices, id: \.self) { m in
                            Button(AppModel.recentTitle(m)) { model.deleteRecent(minutes: m) }
                        }
                    }
                    Button(L("Clean Up…")) { app.showCleanUp() }
                } label: { Label(L("Select"), systemImage: "checklist") }
                .help(L("Select all results (saved and collected items are left out), and act on the selection"))
            }
        }
        .sheet(isPresented: $state.pickingDates) { DateRangeSheet(state: state) }
        .sheet(isPresented: $state.newItem) { NewItemSheet(model: model, place: state.place) { state.newItem = false } }
        .sheet(item: $state.editingCollection) { c in CollectionSheet(model: model, collection: c) { state.editingCollection = nil } }
        .sheet(isPresented: $state.managingTags) { TagManager(model: model) { state.managingTags = false } }
        .overlay { if let id = state.peeking, let it = model.history.item(id) { Peek(item: model.history.complete(it)) } }
        .overlay { if model.historyLocked { LockedView(model: model).background(Color(nsColor: .windowBackgroundColor)) } }
        .frame(minWidth: 820, minHeight: 440)
    }

    static func complete(_ query: String, with s: String) -> String {
        var words = query.split(separator: " ").map(String.init)
        if !words.isEmpty { words.removeLast() }
        return (words + [s]).joined(separator: " ") + (s.hasSuffix(":") ? "" : " ")
    }

    func toggleSaved() {
        let items = state.selection.compactMap { model.history.item($0) }
        let makeSaved = items.contains { !$0.saved }
        for it in items { model.change(it.id) { $0.saved = makeSaved } }
    }

    func deleteSelection() { state.deleteWithCount(state.selection) }
}

// MARK: Sidebar

private struct Sidebar: View {
    @Bindable var state: HistoryWindowState
    private var model: AppModel { state.model }

    var body: some View {
        let present = Set(model.items.map(\.category))
        let tags = Array(Set(model.items.flatMap(\.tags))).sorted()
        List(selection: Binding(get: { state.place }, set: { if let p = $0 { state.place = p } })) {
            Section(L("Library")) {
                row(.all, count: model.items.count)
                row(.saved, count: model.items.filter(\.saved).count)
                row(.pinned, count: model.items.filter(\.isPinned).count)
            }
            Section(L("Kinds")) {
                ForEach(ClipCore.Category.allCases.filter(present.contains), id: \.self) { c in
                    row(.kind(c), count: model.items.filter { $0.category == c }.count)
                }
            }
            Section {
                ForEach(model.history.collectionTree(), id: \.collection.id) { entry in
                    let c = entry.collection
                    Label { Text(c.name) } icon: {
                        Image(systemName: model.isLocked(.collection(c.id)) ? "lock.fill" : c.isSmart ? "gearshape" : c.symbol)
                            .foregroundStyle(Color(hex: c.color))
                    }
                        .padding(.leading, CGFloat(entry.depth) * 14)
                        .badge(model.isLocked(.collection(c.id)) ? 0 : model.history.members(of: c.id, appName: model.appName).count)
                        .tag(Place.collection(c.id))
                        .help(c.isSmart ? String(format: L("Smart: %@"), c.smartQuery ?? "") : (c.note ?? ""))
                        .contextMenu {
                            let members = model.history.members(of: c.id, appName: model.appName)
                            Button(L("Paste All")) { state.pasteAll(members, false) }.disabled(members.isEmpty)
                            Button(L("Paste One by One")) { state.oneByOne(members) }.disabled(members.isEmpty)
                            Divider()
                            Button(L("Edit Collection…")) {
                                if model.isLocked(.collection(c.id)) { model.unlock { state.editingCollection = c } } else { state.editingCollection = c }
                            }
                            if !c.isSmart {
                                Button(L("New Collection Inside…")) { var n = ClipCollection(name: L("New Collection")); n.parent = c.id; state.editingCollection = n }
                            }
                            if c.manualOrder != nil {
                                Button(L("Back to History Order")) { var x = c; x.manualOrder = nil; _ = model.saveCollection(x) }
                            }
                            Button(L("Delete Collection"), role: .destructive) {
                                if System.ask(String(format: L("Delete the collection “%@”?"), c.name), info: L("Its items stay in the history."),
                                              buttons: [L("Delete"), L("Cancel")]) == 0 { model.deleteCollection(c); state.place = .all }
                            }
                        }
                        .onDrop(of: [ItemDrag.idType], isTargeted: nil) { providers in
                            guard !c.isSmart else { return false }
                            for p in providers {
                                p.loadDataRepresentation(forTypeIdentifier: ItemDrag.idType) { data, _ in
                                    guard let data, let id = Int64(String(decoding: data, as: UTF8.self)) else { return }
                                    DispatchQueue.main.async { if let it = model.history.item(id) { model.setCollection(it, c.id, member: true) } }
                                }
                            }
                            return true
                        }
                }
                .onMove { from, to in
                    let tree = model.history.collectionTree().map(\.collection.id)
                    guard let f = from.first, tree.indices.contains(f) else { return }
                    let target = to < tree.count ? model.collections.firstIndex { $0.id == tree[to] } ?? model.collections.count : model.collections.count
                    let source = model.collections.firstIndex { $0.id == tree[f] } ?? 0
                    try? model.history.moveCollection(tree[f], to: target > source ? target - 1 : target)
                }
                Menu {
                    Button(L("New Collection…")) { state.editingCollection = ClipCollection(name: L("New Collection")) }
                    Button(L("New Smart Collection…")) {
                        var n = ClipCollection(name: L("New Smart Collection"), symbol: "gearshape")
                        n.smartQuery = state.query.isEmpty ? "type:link" : state.query
                        state.editingCollection = n
                    }
                } label: {
                    Label(L("New Collection…"), systemImage: "plus")
                }
                .menuStyle(.borderlessButton).foregroundStyle(.secondary).fixedSize()
            } header: { Text(L("Collections")) }
            if !tags.isEmpty {
                Section {
                    ForEach(tags, id: \.self) { t in
                        Label { Text("#" + t) } icon: { Image(systemName: "number").foregroundStyle(TagStyle.color(t, model) ?? .secondary) }
                            .badge(model.items.filter { $0.tags.contains(t) }.count).tag(Place.tag(t))
                    }
                    Button { state.managingTags = true } label: { Label(L("Manage Tags…"), systemImage: "slider.horizontal.3") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                } header: { Text(L("Tags")) }
            }
        }
        .listStyle(.sidebar)
    }

    func row(_ p: Place, count: Int) -> some View {
        Label(p.title(model), systemImage: p.symbol).badge(count).tag(p)
    }
}

// MARK: Header (usage meter and refusals)

private struct Header: View {
    let state: HistoryWindowState
    let count: Int
    private var model: AppModel { state.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(state.place.title(model)).font(.title3.bold())
                Spacer()
                Text(String(format: L("%d items"), count)).foregroundStyle(.secondary)
            }
            if let kind = state.place.ruleKind {
                let usage = model.history.usage(of: kind)
                let rule = model.settings.rule(for: kind)
                HStack(spacing: 6) {
                    if rule.maxItems > 0 {
                        ProgressView(value: Double(min(usage.count, rule.maxItems)), total: Double(rule.maxItems)).frame(width: 80)
                    }
                    Text("\(usage.count) · \(Browse.size(usage.bytes)) — " + Browse.ruleLine(rule, globalLimit: model.settings.historyLimit))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let c = collection, let note = c.note, !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            if let r = model.refusals.first, Date().timeIntervalSince(r.at) < 3600 {
                Label(r.reason + " · " + Browse.age(r.at), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            PrivacyCounters(model: model)
            if let explained = SearchWords.explain(QueryFilter.parse(state.query).text) {
                Text(explained).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if !state.query.isEmpty, let id = state.selection.first, state.selection.count == 1 {
                    Button(L("Show in Context")) { state.showInContext(id) }
                        .controlSize(.small).help(L("Leave the search and show the item among what was copied around it"))
                }
                Spacer()
                Button { model.openAsk() } label: { Label(L("Ask Your Clips…"), systemImage: "sparkles") }
                    .controlSize(.small).help(L("Ask in plain words and get an answer from your clips"))
            }
            if let why = model.memoryOnlyReason {
                Label(why, systemImage: "memorychip").font(.caption).foregroundStyle(.orange)
            }
            if model.contentHidden {
                Label(L("Contents hidden while your screen is shared"), systemImage: "eye.slash").font(.caption).foregroundStyle(.orange)
            }
            if model.settings.paused {
                HStack {
                    Label(L("Recording paused"), systemImage: "pause.circle.fill").foregroundStyle(.orange)
                    Button(L("Resume now")) { model.resume() }.controlSize(.small)
                }.font(.caption)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    var collection: ClipCollection? {
        if case .collection(let id) = state.place { return model.collections.first { $0.id == id } }
        return nil
    }
}

// MARK: List

private struct ItemList: View {
    @Bindable var state: HistoryWindowState
    let results: [SearchResult]
    private var model: AppModel { state.model }

    var body: some View {
        ScrollViewReader { proxy in
        List(selection: $state.selection) {
            if results.isEmpty {
                Text(state.query.isEmpty ? L("Nothing here yet") : L("Try another search")).foregroundStyle(.secondary)
            }
            ForEach(state.sections(results), id: \.title) { section in
                Section {
                    ForEach(section.rows, id: \.item.id) { r in
                        HistoryRow(result: r, settings: model.settings, model: model)
                            .tag(r.item.id)
                            .onDrag { ItemDrag.provider(r.item, model: model) }
                    }
                    .onMove(perform: state.reorderable == nil ? nil : { from, to in state.moveRows(section.rows, from: from, to: to) })
                } header: {
                    HStack {
                        Text(section.title)
                        Spacer()
                        Button(L("Select")) { state.selection = Set(section.rows.map(\.item.id)) }
                            .buttonStyle(.borderless).font(.caption)
                            .help(L("Select every item in this group"))
                    }
                }
            }
        }
        .contextMenu(forSelectionType: Int64.self) { ids in
            ItemMenu(state: state, ids: ids)
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first, let it = model.history.item(id) {
                state.use(it, PickAction.forModifiers(0, settings: model.settings) ?? .copy)
            }
        }
        .onKeyPress(.return) {
            guard let it = state.selectedItem else { return .ignored }
            state.use(it, PickAction.forModifiers(0, settings: model.settings) ?? .copy)
            return .handled
        }
        .onKeyPress(.space, phases: [.down, .up]) { press in
            // Hold Space to see a picture full size; for other kinds Space opens Quick Look (row 7.12).
            guard let it = state.selectedItem else { return .ignored }
            if it.category == .image {
                state.peeking = press.phase == .up ? nil : it.id
            } else if press.phase == .down {
                model.itemTool(.quickLook, [it])
            }
            return .handled
        }
        .onKeyPress(characters: ["y"], phases: .down) { press in
            guard press.modifiers == .command, let it = state.selectedItem else { return .ignored }
            model.itemTool(.quickLook, [it])
            return .handled
        }
        .onCopyCommand {
            guard let it = state.selectedItem else { return [] }
            model.pick(it, action: .copy)
            return []
        }
        // Row 6.19: ⌘V or a drop adds a new item (into the collection shown).
        .onPasteCommand(of: [.utf8PlainText, .plainText, .fileURL, .png, .tiff]) { _ in state.pasteIn() }
        .onDrop(of: [.fileURL, .image, .utf8PlainText, .plainText], isTargeted: nil) { providers in
            // Items dragged from this window carry their id; those aren't new.
            guard !providers.contains(where: { $0.hasItemConformingToTypeIdentifier(ItemDrag.idType) }) else { return false }
            QueueDrop.read(providers) { contents in state.addContents(contents) }
            return true
        }
        .onChange(of: state.scrollTarget) {
            if let id = state.scrollTarget { withAnimation { proxy.scrollTo(id, anchor: .center) }; state.scrollTarget = nil }
        }
        }
    }
}

struct ItemMenu: View {
    let state: HistoryWindowState
    let ids: Set<Int64>
    private var model: AppModel { state.model }
    private var items: [ClipItem] { ids.compactMap { model.history.item($0) } }

    var body: some View {
        if items.count == 1, let it = items.first {
            Button(L("Paste")) { state.use(it, .paste) }
            Button(L("Paste as Plain Text")) { state.use(it, .pastePlain) }
            Button(L("Copy")) { model.pick(it, action: .copy) }
            Button(L("Add to Queue")) { state.addToQueue([it]) }
            Divider()
            Button(it.saved ? L("Unsave") : L("Save")) { model.toggleSaved(it) }
            Button(it.isPinned ? L("Unpin") : L("Pin")) { model.togglePin(it) }
            ToolsMenuItems(item: it, model: model, findSimilar: { state.query = AppModel.similarQuery($0) },
                           showInContext: state.query.isEmpty && state.place == .all ? nil : { state.showInContext($0.id) })
        } else {
            Button(String(format: L("Paste All (%d)"), items.count)) { state.pasteAll(state.ordered(ids), false) }
            Button(L("Paste One by One")) { state.oneByOne(state.ordered(ids)) }
            Button(L("Add to Queue")) { state.addToQueue(state.ordered(ids)) }
            Button(L("Copy as One")) { state.copyAsOne(ids) }
            if items.count == 2 { Button(L("Compare")) { model.itemTool(.compare, state.ordered(ids)) } }
            if items.allSatisfy({ $0.kind == .image }) {
                Menu(L("Join Pictures")) {
                    Button(L("Side by Side")) { model.itemTool(.joinSideBySide, state.ordered(ids)) }
                    Button(L("Stacked")) { model.itemTool(.joinStacked, state.ordered(ids)) }
                }
            }
            Divider()
            Button(L("Save")) { for it in items { model.change(it.id) { $0.saved = true } } }
        }
        if !model.fileableCollections.isEmpty {
            Menu(L("Collections")) {
                ForEach(model.fileableCollections) { c in
                    let member = items.allSatisfy { $0.collections.contains(c.id) }
                    Button { for it in items { model.setCollection(it, c.id, member: !member) } } label: {
                        if member { Label(model.history.path(of: c.id), systemImage: "checkmark") } else { Text(model.history.path(of: c.id)) }
                    }
                }
            }
        }
        if items.count == 1, let it = items.first {
            Button(L("Duplicate")) { state.selection = model.duplicate(it).map { [$0.id] } ?? state.selection }
        }
        if items.count == 1, let it = items.first {
            Button(L("Export…")) { Export.item(it, model: model) }
        }
        Divider()
        Button(ids.count > 1 ? String(format: L("Delete %d Items…"), ids.count) : L("Delete"), role: .destructive) { state.deleteWithCount(ids) }
    }
}

struct HistoryRow: View {
    let result: SearchResult
    let settings: ClipCore.Settings
    let model: AppModel
    private var item: ClipItem { result.item }

    var body: some View {
        HStack(spacing: 8) {
            if settings.showThumbnails, model.showsPictures, item.category == .image, let t = item.thumbnail, let img = NSImage(data: t) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill).frame(width: 40, height: 30).clipShape(RoundedRectangle(cornerRadius: 4))
            } else if settings.showKindIcons {
                Image(systemName: item.category.symbol).foregroundStyle(.secondary).frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if item.saved { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption) }
                    if item.isSecret { Image(systemName: "lock.fill").foregroundStyle(.secondary).font(.caption) }
                    if settings.markPasted, item.pastedAt != nil { PastedMark() }
                    if let p = item.pin { Text(p.uppercased()).font(.caption.monospaced()).padding(.horizontal, 3).background(.quaternary, in: RoundedRectangle(cornerRadius: 3)) }
                    if item.category != .image, result.ranges.isEmpty, settings.richRows, !model.contentHidden,
                       let rich = RichRows.firstLine(item, limit: settings.rowTitleLength) {
                        Text(rich).font(Appearance.font(settings)).lineLimit(2)
                    } else {
                        Text(title).font(Appearance.font(settings)).lineLimit(2)
                            .foregroundStyle(item.kind == .file && model.filesGone(item) ? .secondary : .primary)
                    }
                    if item.kind == .file, model.filesGone(item) { MissingFilesMark(kept: model.hasKeptFiles(item)) }
                }
                HStack(spacing: 6) {
                    if settings.showAppIcons, let icon = AppIcons.icon(item.application) { Image(nsImage: icon).resizable().frame(width: 12, height: 12) }
                    if let name = AppIcons.name(item.application) { Text(name) }
                    if settings.showTimestamps { Text(Browse.age(item.lastCopiedAt)) }
                    if settings.showSizes { Text(Browse.size(item.byteCount)) }
                    if let l = item.linkTitle, !model.contentHidden { Text(l).lineLimit(1) }
                    if let s = item.summary, !model.contentHidden { Text("TL;DR " + s).lineLimit(1) }
                    if !item.isSecret, !model.contentHidden, let t = item.plainText, t.count <= 200, let s = Solver.solve(t, rates: model.rates), s.confident {
                        Text("= " + s.answer)
                    }
                    if let n = item.note, !n.isEmpty { Image(systemName: "note.text") }
                    ForEach(item.tags, id: \.self) { t in Text("#" + t).foregroundStyle(TagStyle.color(t, model) ?? .secondary) }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var title: AttributedString {
        let t = model.rowTitle(item)
        let shown = item.category == .image && t.isEmpty ? L("Picture") : RowText.make(t, specialSymbols: settings.showSpecialSymbols, limit: 400)
        var a = AttributedString(shown)
        for r in result.ranges where r.location + r.length <= (shown as NSString).length {
            if let range = Range(r, in: shown), let ar = Range(range, in: a) { a[ar].inlinePresentationIntent = .stronglyEmphasized }
        }
        return a
    }
}

// MARK: Inspector

private struct Inspector: View {
    let state: HistoryWindowState
    let item: ClipItem
    private var model: AppModel { state.model }
    @State private var name = ""
    @State private var note = ""
    @State private var tags = ""
    static let shownLength = 50_000

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SummaryRow(item: model.history.item(item.id) ?? item, model: model)
                if let app = model.outsideEditing[item.id] {
                    HStack {
                        Label(String(format: L("Open in %@: each save there updates this item."), app), systemImage: "arrow.up.forward.app").font(.callout)
                        Spacer()
                        Button(L("Stop")) { model.outsideEdit(item, false) }
                    }
                }
                GuardedContent(item: item, model: model) { content }
                Divider()
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        Text(L("Name:")).gridColumnAlignment(.trailing)
                        TextField(L("Shown instead of the content; the content still pastes"), text: $name)
                            .onSubmit(saveDetails)
                    }
                    GridRow {
                        Text(L("Tags:"))
                        TextField(L("Separated by commas"), text: $tags).onSubmit(saveDetails)
                    }
                    GridRow(alignment: .top) {
                        Text(L("Note:"))
                        TextEditor(text: $note).frame(minHeight: 60).border(Color.secondary.opacity(0.3))
                    }
                }
                HStack {
                    Button(L("Save Details")) { saveDetails() }.help(L("Saves the name, tags and note (also saved when you press Return or pick another item)"))
                    Spacer()
                }
                if !model.fileableCollections.isEmpty {
                    Text(L("Collections")).font(.headline)
                    ForEach(model.fileableCollections) { c in
                        Toggle(model.history.path(of: c.id), isOn: Binding(get: { model.history.item(item.id)?.collections.contains(c.id) ?? false },
                                                     set: { model.setCollection(item, c.id, member: $0) }))
                    }
                }
                Divider()
                details
                HStack {
                    Button(L("Paste")) { state.use(item, PickAction.forModifiers(0, settings: model.settings) ?? .copy) }
                    Button(L("Copy")) { model.pick(item, action: .copy) }
                    Button(model.history.item(item.id)?.saved == true ? L("Unsave") : L("Save")) { model.toggleSaved(item) }
                }
                HStack {
                    Button(L("Export…")) { Export.item(item, model: model) }
                    Spacer()
                    Button(L("Delete"), role: .destructive) { state.deleteWithCount([item.id]) }
                }
            }
            .padding(14)
        }
        .onAppear {
            name = item.customTitle ?? ""
            note = item.note ?? ""
            tags = item.tags.joined(separator: ", ")
        }
        .onDisappear(perform: saveDetails)
    }

    func saveDetails() {
        let newTags = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "-") }.filter { !$0.isEmpty }
        guard let current = model.history.item(item.id) else { return }
        let n = name.trimmingCharacters(in: .whitespaces)
        if (current.customTitle ?? "") == n && (current.note ?? "") == note && current.tags == newTags { return }
        model.change(item.id) {
            $0.customTitle = n.isEmpty ? nil : n
            $0.note = note.isEmpty ? nil : note
            $0.tags = Array(NSOrderedSet(array: newTags)) as? [String] ?? newTags
        }
    }

    @ViewBuilder var content: some View {
        switch item.category {
        case .image:
            if let gif = item.data(ClipType.gif) {
                AnimatedPicture(data: gif).frame(maxWidth: .infinity, minHeight: 120, maxHeight: 320)
            } else if let d = item.imageData, let img = NSImage(data: d) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 320)
            }
            if let t = item.imageText { PictureText(text: t, model: model).id(item.id) }
        case .file:
            if model.filesGone(item) {
                let kept = model.hasKeptFiles(item)
                HStack(alignment: .top) {
                    MissingFilesMark(kept: kept)
                    Text(kept ? L("The files were moved or deleted; the copies kept with this item will be pasted.") : L("The files were moved or deleted."))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            } else if model.hasKeptFiles(item) {
                Label(L("Copies of these files are kept with the item."), systemImage: "doc.on.doc").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(item.fileURLs, id: \.self) { url in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
                    Text(url.path).textSelection(.enabled)
                    Button { if !System.selfTest { NSWorkspace.shared.activateFileViewerSelecting([url]) } } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.borderless).help(L("Show in Finder"))
                }
            }
        default:
            let text = item.plainText ?? item.title
            let ns = text as NSString
            Text(ns.length > Self.shownLength ? ns.substring(to: Self.shownLength) : text)
                .font(.system(.body, design: item.category == .code ? .monospaced : .default))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if ns.length > Self.shownLength {
                Text(String(format: L("%d more characters, all of them paste."), ns.length - Self.shownLength))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let l = item.linkTitle { Label(l, systemImage: "globe").font(.callout) }
            if !item.isSecret {
                SolveRow(text: text, model: model).id(item.id)
                if item.category == .text, let lines = Checklist.lines(text) { ChecklistView(item: model.history.item(item.id) ?? item, lines: lines, model: model) }
                ChipsView(text: String(text.prefix(20_000)), model: model)
            }
            ToolButtons(item: item, model: model, text: text)
        }
    }

    var details: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
            GridRow { Text(L("Kind")).foregroundStyle(.secondary); Text(L(item.category.title)) }
            if item.isSecret {
                GridRow { Text(L("Secret")).foregroundStyle(.secondary); Text(model.secretKindName(item)) }
            }
            GridRow { Text(L("Application")).foregroundStyle(.secondary); Text(AppIcons.name(item.application) ?? "—") }
            GridRow { Text(L("First copy")).foregroundStyle(.secondary); Text(item.firstCopiedAt.formatted(date: .abbreviated, time: .shortened)) }
            GridRow { Text(L("Last copy")).foregroundStyle(.secondary); Text(item.lastCopiedAt.formatted(date: .abbreviated, time: .shortened)) }
            GridRow { Text(L("Copies")).foregroundStyle(.secondary); Text("\(item.numberOfCopies)") }
            GridRow { Text(L("Size")).foregroundStyle(.secondary); Text(Browse.size(item.byteCount)) }
            if !item.isSecret, let s = model.stats(item) {
                GridRow { Text(L("Counts")).foregroundStyle(.secondary); Text(countsText(s)) }
            }
            if let d = item.imageData, let (w, h) = Thumbnail.pixelSize(d) {
                GridRow { Text(L("Dimensions")).foregroundStyle(.secondary); Text("\(w) × \(h)") }
            }
        }
        .font(.caption)
    }
}

private struct Peek: View {
    let item: ClipItem
    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
            if let d = item.imageData, let img = NSImage(data: d) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).padding(30)
            }
        }
        .accessibilityLabel(L("Picture, full size"))
    }
}

// MARK: Sheets

struct NewItemSheet: View {
    let model: AppModel
    let place: Place
    let done: () -> Void
    @State private var text = ""
    @State private var name = ""
    @State private var saved = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("New Item")).font(.headline)
            TextField(L("Name (optional)"), text: $name)
            TextEditor(text: $text).font(.body).frame(minHeight: 140).border(Color.secondary.opacity(0.3))
                .accessibilityLabel(L("Text"))
            Toggle(L("Save it (kept forever)"), isOn: $saved)
            if case .collection(let id) = place { Note(String(format: L("It goes into “%@”."), model.collectionName(id) ?? "")) }
            HStack {
                Spacer()
                Button(L("Cancel")) { done() }.keyboardShortcut(.cancelAction)
                Button(L("Add")) {
                    var collection: Int64?
                    if case .collection(let id) = place { collection = id }
                    model.newItem(text: text, name: name, saved: saved, collection: collection)
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(minWidth: 420, minHeight: 300)
    }
}

struct CollectionSheet: View {
    let model: AppModel
    @State var collection: ClipCollection
    let done: () -> Void
    static let symbols = ["folder", "star", "heart", "bookmark", "tag", "briefcase", "house", "cart", "book", "graduationcap",
                          "hammer", "paintbrush", "terminal", "envelope", "link", "photo", "music.note", "gamecontroller", "leaf", "airplane"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(collection.id == 0 ? L("New Collection") : L("Edit Collection")).font(.headline)
            TextField(L("Name"), text: $collection.name)
            HStack {
                Picker(L("Symbol:"), selection: $collection.symbol) {
                    ForEach(Self.symbols.contains(collection.symbol) ? Self.symbols : [collection.symbol] + Self.symbols, id: \.self) { Image(systemName: $0).tag($0) }
                }
                .fixedSize()
                ColorPicker(L("Colour:"), selection: Binding(get: { Color(hex: collection.color) },
                                                             set: { collection.color = $0.hex }))
            }
            CollectionOptions(model: model, collection: $collection)
            Text(L("Note:"))
            TextEditor(text: Binding(get: { collection.note ?? "" }, set: { collection.note = $0.isEmpty ? nil : $0 }))
                .frame(minHeight: 50).border(Color.secondary.opacity(0.3))
            HStack {
                Spacer()
                Button(L("Cancel")) { done() }.keyboardShortcut(.cancelAction)
                Button(L("Save")) { _ = model.saveCollection(collection); done() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(collection.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(minWidth: 460, minHeight: 440)
    }
}

extension Color {
    init(hex: String) {
        let c = ColorCode.parse(hex.hasPrefix("#") ? hex : "#" + hex) ?? ColorCode.RGBA(r: 0.2, g: 0.47, b: 0.96, a: 1)
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }

    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#3478F6" }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}
