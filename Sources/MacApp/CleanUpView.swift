import AppKit
import ClipCore
import SwiftUI

// MARK: Filter menu (row 5.17)

/// Browse by type, app, collection, date or device without typing the filters; each choice goes into the
/// search field as a typed filter, so it can be seen and changed there.
struct FilterMenu: View {
    let state: HistoryWindowState
    private var model: AppModel { state.model }

    static let typeWords = ["text", "link", "email", "phone", "address", "code", "image", "file"]

    var body: some View {
        let f = QueryFilter.parse(state.query)
        Menu {
            Menu(L("Type")) {
                ForEach(Self.typeWords, id: \.self) { w in
                    if let c = QueryFilter.parse("type:" + w).categories.first {
                        Button(L(c.title)) { state.setFilter("type", w) }
                    }
                }
            }
            Menu(L("App")) {
                ForEach(apps, id: \.id) { a in
                    Button("\(a.name) (\(a.count))") { state.setFilter("app", a.id.lowercased()) }
                }
            }
            if !model.collections.isEmpty {
                Menu(L("Collection")) {
                    ForEach(model.collections) { c in
                        Button(c.name) { state.setFilter("in", c.name.lowercased().replacingOccurrences(of: " ", with: "-")) }
                    }
                }
            }
            Menu(L("Date")) {
                Button(L("Today")) { state.setFilter("date", "today") }
                Button(L("Yesterday")) { state.setFilter("date", "yesterday") }
                Button(L("Last 7 Days")) { state.setFilter("date", "week") }
                Button(L("Last Month")) { state.setFilter("date", "month") }
                Button(L("Between Two Dates…")) { state.pickingDates = true }
            }
            Menu(L("Device")) {
                Button(L("This Mac")) { state.setFilter("device", "mac") }
                Button(L("iPhone or iPad")) { state.setFilter("device", "iphone") }
            }
            Divider()
            Button(L("Clear Filters")) { state.clearFilters() }.disabled(!f.hasFilters)
        } label: {
            Label(L("Filter"), systemImage: f.hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .help(L("Filter by type, app, collection, date or device"))
    }

    /// Apps in the history, most copies first.
    private var apps: [(id: String, name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for it in model.items { if let a = it.application { counts[a, default: 0] += 1 } }
        return counts.sorted { $0.value > $1.value }.prefix(20).map { ($0.key, AppIcons.name($0.key) ?? $0.key, $0.value) }
    }
}

struct DateRangeSheet: View {
    let state: HistoryWindowState
    @State private var from = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var to = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Copied between")).font(.headline)
            DatePicker(L("From:"), selection: $from, displayedComponents: .date)
            DatePicker(L("To:"), selection: $to, in: from..., displayedComponents: .date)
            HStack {
                Spacer()
                Button(L("Cancel")) { state.pickingDates = false }.keyboardShortcut(.cancelAction)
                Button(L("Filter")) {
                    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
                    state.setFilter("date", f.string(from: from) + ".." + f.string(from: to))
                    state.pickingDates = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}

// MARK: The query read back in plain words (row 5.19)

enum SearchWords {
    static func explain(_ text: String) -> String? {
        guard QuerySyntax.uses(text) else { return nil }
        let q = QuerySyntax.parse(text)
        func word(_ t: QuerySyntax.Term) -> String {
            var s = "“" + t.text + "”"
            if t.lineStart { s = String(format: L("%@ at the start of a line"), s) }
            if t.lineEnd { s = String(format: L("%@ at the end of a line"), s) }
            return s
        }
        let or = " " + L("or") + " ", and = " " + L("and") + " "
        let with = q.must.map { $0.map(word).joined(separator: or) }.joined(separator: and)
        let without = q.not.map(word).joined(separator: or)
        switch (with.isEmpty, without.isEmpty) {
        case (false, true): return String(format: L("Finds items with %@."), with)
        case (false, false): return String(format: L("Finds items with %@, but not %@."), with, without)
        case (true, false): return String(format: L("Finds items without %@."), without)
        default: return nil
        }
    }
}

// MARK: Clean Up window (row 10.18)

@Observable
final class CleanUpState {
    let model: AppModel
    var criteria = CleanUpCriteria()
    var kindWord = ""
    var lastCompact: String?
    init(model: AppModel) { self.model = model }

    var found: [ClipItem] {
        var c = criteria
        c.kind = kindWord.isEmpty ? nil : QueryFilter.parse("type:" + kindWord).categories.first
        _ = model.items.count
        return CleanUp.find(model.items, sizes: sizes, c)
    }

    var sizes: [Int64: Int] { (try? model.history.store.contentBytes()) ?? [:] }

    func deleteFound() {
        let ids = found.map(\.id)
        guard !ids.isEmpty else { return }
        if System.ask(String(format: L("Delete %d items?"), ids.count), info: L("Undo (⌘Z) brings them back."),
                      buttons: [L("Delete"), L("Cancel")]) != 0 { return }
        model.delete(ids)
    }

    func compact() {
        let store = model.history.store
        let before = store.fileSize
        do { try store.compact() } catch { model.report(error); return }
        lastCompact = String(format: L("The history file went from %@ to %@."), Browse.size(before), Browse.size(store.fileSize))
    }
}

struct CleanUpView: View {
    @Bindable var state: CleanUpState
    private var model: AppModel { state.model }

    var body: some View {
        let found = state.found
        let sizes = state.sizes
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Find items to delete. Every condition you set must be met.")).foregroundStyle(.secondary)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(L("Kind:")).gridColumnAlignment(.trailing)
                    Picker("", selection: $state.kindWord) {
                        Text(L("Any")).tag("")
                        ForEach(FilterMenu.typeWords, id: \.self) { w in
                            if let c = QueryFilter.parse("type:" + w).categories.first { Text(L(c.title)).tag(w) }
                        }
                    }
                    .labelsHidden().frame(maxWidth: 200)
                }
                GridRow {
                    Text(L("Larger than:"))
                    HStack { number($state.criteria.largerThanKB); Text(L("KB (0 = any size)")) }
                }
                GridRow {
                    Text(L("Shorter than:"))
                    HStack { number($state.criteria.shorterThan); Text(L("characters (0 = any length)")) }
                }
                GridRow {
                    Text(L("Older than:"))
                    HStack { number($state.criteria.olderThanDays); Text(L("days (0 = any age)")) }
                }
                GridRow {
                    Text(L("From app:"))
                    Picker("", selection: $state.criteria.app) {
                        Text(L("Any")).tag(String?.none)
                        ForEach(appIDs, id: \.self) { id in Text(AppIcons.name(id) ?? id).tag(Optional(id)) }
                    }
                    .labelsHidden().frame(maxWidth: 200)
                }
                GridRow {
                    Text("")
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(L("Only older copies of the same text (the newest stays)"), isOn: $state.criteria.duplicates)
                        Toggle(L("Include pinned and saved items"), isOn: $state.criteria.includeKept)
                    }
                }
            }
            Divider()
            HStack {
                Text(String(format: L("%d items, %@"), found.count, Browse.size(found.reduce(0) { $0 + (sizes[$1.id] ?? 0) })))
                    .font(.headline)
                Spacer()
                Button(String(format: L("Delete %d Items…"), found.count), role: .destructive) { state.deleteFound() }
                    .disabled(found.isEmpty)
            }
            List(found.prefix(500), id: \.id) { it in
                HStack {
                    Text(RowText.make(model.shownTitle(it), specialSymbols: true, limit: 80)).lineLimit(1)
                    Spacer()
                    Text(Browse.size(sizes[it.id] ?? 0)).foregroundStyle(.secondary).monospacedDigit()
                    Text(Browse.age(it.lastCopiedAt)).foregroundStyle(.secondary)
                }
                .font(.callout)
            }
            .frame(minHeight: 120)
            HStack {
                Button(L("Compact History File")) { state.compact() }
                    .help(L("Rewrite the history file without the space deleted items left behind"))
                if let c = state.lastCompact { Text(c).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(20)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 480, idealHeight: 600)
    }

    private var appIDs: [String] {
        Array(Set(model.items.compactMap(\.application))).sorted { (AppIcons.name($0) ?? $0) < (AppIcons.name($1) ?? $1) }
    }

    private func number(_ value: Binding<Int>) -> some View {
        TextField("", value: value, format: .number).frame(width: 70).multilineTextAlignment(.trailing)
    }
}

extension AppController {
    func showCleanUp() {
        present(window("cleanup", title: L("Clean Up History"), content: CleanUpView(state: cleanUpState)))
    }

    /// Archive, timed clear and their settings (M11).
    func setUpSafetyNets() {
        model.history.onTrim = { [weak self] items in
            guard let self, self.model.settings.archiveTrimmed else { return }
            Archive.write(items, settings: self.model.settings)
        }
        model.onSettingsChange.append { [weak self] old, new in
            if old.wipeEveryMinutes != new.wipeEveryMinutes { self?.updateWipeTimer() }
        }
        historyState.use = { [weak self] item, action in
            guard let self else { return }
            if !self.historyState.query.isEmpty { self.model.rememberSearch(self.historyState.query) }
            self.use(item, action)
        }
    }
}
