import AppKit
import ClipCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: M14: filters and splitting in the Tools window (rows 8.13, 8.15, 8.16, 8.25)

extension ToolsState {
    var filters: [TextFilter] {
        get { model.settings.textFilters }
        set { model.settings.textFilters = newValue }
    }

    var filterIndex: Int? { filters.firstIndex { $0.id == filterID } ?? (filters.isEmpty ? nil : 0) }

    var filterOutput: Result<String, FilterError>? { filterIndex.map { filters[$0].run(text) } }

    func addFilter() {
        let f = TextFilter(name: L("New Filter"), steps: [.transform(TextTransform.trim.rawValue)])
        filters.append(f)
        filterID = f.id
    }

    func duplicateFilter() {
        guard let i = filterIndex else { return }
        var f = filters[i]; f.id = UUID(); f.name = String(format: L("%@ Copy"), f.name)
        filters.insert(f, at: i + 1)
        filterID = f.id
    }

    func deleteFilter() {
        guard let i = filterIndex else { return }
        filters.remove(at: i)
        filterID = filters.indices.contains(i) ? filters[i].id : filters.last?.id
    }

    /// Row 8.16: filters saved as a file to share.
    @discardableResult
    func exportFilters(into folder: URL? = nil) -> URL? {
        guard !filters.isEmpty, let url = Export.chooseFile(name: L("Filters") + ".json", types: [.json], into: folder) else { return nil }
        do {
            try TextFilter.exportData(filters).write(to: url)
            filterNote = String(format: L("Exported %d filters."), filters.count)
            return url
        } catch {
            filterNote = L("The filters couldn't be saved.")
            return nil
        }
    }

    /// Adds the filters in a file; nothing already here is replaced.
    @discardableResult
    func importFilters(from given: URL? = nil) -> Int {
        var url = given
        if url == nil, !System.selfTest {
            let p = NSOpenPanel()
            p.allowedContentTypes = [.json]
            NSApp.activate(ignoringOtherApps: true)
            if p.runModal() == .OK { url = p.url }
        }
        guard let url else { return 0 }
        do {
            let new = try TextFilter.importData(Data(contentsOf: url), existing: filters)
            filters += new
            if let first = new.first { filterID = first.id }
            filterNote = String(format: L("Added %d filters."), new.count)
            return new.count
        } catch {
            filterNote = L("That file doesn't hold filters.")
            return 0
        }
    }

    // Row 8.25
    var splitPieces: [String] { model.settings.splitter.split(text) }

    /// Makes one item per piece; the first piece ends up at the top, so the list reads in the original order.
    @discardableResult
    func splitIntoItems() -> Int {
        let pieces = splitPieces
        guard pieces.count > 1 else { return 0 }
        model.addPieces(pieces)
        Hint.show(String(format: L("Made %d items"), pieces.count))
        return pieces.count
    }
}

extension AppModel {
    /// New items from pieces of text, the first piece newest.
    func addPieces(_ pieces: [String]) {
        let base = clock()
        for (n, p) in pieces.reversed().enumerated() {
            var item = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(p.utf8))], application: Bundle.main.bundleIdentifier,
                                firstCopiedAt: base.addingTimeInterval(Double(n) * 0.001))
            item.category = Category.detect(item)
            do { try history.add(item) } catch { report(error) }
        }
        refresh()
    }

    func filter(_ id: UUID) -> TextFilter? { settings.textFilters.first { $0.id == id } }

    /// A filter run as an action: the result replaces the selection (row 8.15) or becomes a new item.
    static func filterAction(_ f: TextFilter, output: CustomAction.Output) -> CustomAction {
        CustomAction(name: f.name, kind: .filter, command: f.id.uuidString, output: output)
    }
}

struct FiltersPane: View {
    @Bindable var state: ToolsState

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 4) {
                List(selection: Binding(get: { state.filterIndex.map { state.filters[$0].id } }, set: { state.filterID = $0 })) {
                    ForEach(state.filters) { f in Text(f.name).tag(f.id) }
                }
                HStack(spacing: 2) {
                    Button { state.addFilter() } label: { Image(systemName: "plus") }.help(L("New Filter"))
                    Button { state.deleteFilter() } label: { Image(systemName: "minus") }.help(L("Delete Filter"))
                        .disabled(state.filterIndex == nil)
                    Spacer()
                    Menu {
                        Button(L("Duplicate")) { state.duplicateFilter() }.disabled(state.filterIndex == nil)
                        Divider()
                        Button(L("Import Filters…")) { state.importFilters() }
                        Button(L("Export Filters…")) { state.exportFilters() }.disabled(state.filters.isEmpty)
                        Divider()
                        Button(L("Add the Example Filters")) { state.filters += TextFilter.examples().filter { e in !state.filters.contains { $0.id == e.id } } }
                            .disabled(TextFilter.examples().allSatisfy { e in state.filters.contains { $0.id == e.id } })
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize()
                }
                .buttonStyle(.borderless)
                if let n = state.filterNote { Text(n).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .frame(width: 180)
            if let i = state.filterIndex {
                FilterEditor(filter: $state.filters[i], state: state)
            } else {
                VStack(spacing: 8) {
                    Text(L("No filters yet.")).foregroundStyle(.secondary)
                    Button(L("New Filter")) { state.addFilter() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct FilterEditor: View {
    @Binding var filter: TextFilter
    let state: ToolsState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(L("Name"), text: $filter.name).frame(maxWidth: 260)
                Spacer()
                Menu(L("Add Step")) {
                    ForEach(FilterStepKind.allCases, id: \.self) { k in Button(k.title) { filter.steps.append(k.make()) } }
                }
                .fixedSize()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if filter.steps.isEmpty { Note(L("Add steps; they run from top to bottom.")) }
                    ForEach(filter.steps.indices, id: \.self) { i in
                        FilterStepRow(step: $filter.steps[i], number: i + 1, failed: failedStep == i,
                                      move: { d in move(i, d) }, remove: { filter.steps.remove(at: i) }, count: filter.steps.count)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 110)
            HStack(alignment: .top, spacing: 8) {
                TextBox(title: L("Before"), text: state.text, dim: false)
                TextBox(title: L("Result"), text: afterText, dim: failedStep != nil)
            }
            .frame(minHeight: 110)
            HStack {
                Note(L("Run a filter from an item's menu, or give it a key in Settings › Shortcuts to run it on the text selected in any app."))
                Spacer()
            }
            ResultButtons(state: state, text: try? state.filterOutput?.get())
        }
    }

    var failedStep: Int? { if case .failure(let e)? = state.filterOutput { return e.step }; return nil }

    var afterText: String {
        switch state.filterOutput {
        case .success(let s)?: return s
        case .failure(let e)?: return String(format: L("Step %d: %@"), e.step + 1, L(e.message))
        case nil: return ""
        }
    }

    func move(_ i: Int, _ d: Int) {
        let j = i + d
        guard filter.steps.indices.contains(j) else { return }
        filter.steps.swapAt(i, j)
    }
}

struct TextBox: View {
    let title: String
    let text: String
    let dim: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ScrollView {
                Text(text.isEmpty ? " " : text).font(.system(.callout, design: .monospaced))
                    .foregroundStyle(dim ? .secondary : .primary)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading).padding(5)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color.secondary.opacity(0.3))
        }
    }
}

/// The kinds of step the Add Step menu offers.
enum FilterStepKind: CaseIterable {
    case transform, replace, extract, keepLines, prefix, suffix, wrapLines

    var title: String {
        switch self {
        case .transform: return L("Text tool")
        case .replace: return L("Replace")
        case .extract: return L("Keep only matches")
        case .keepLines: return L("Keep lines")
        case .prefix: return L("Add before")
        case .suffix: return L("Add after")
        case .wrapLines: return L("Wrap each line")
        }
    }

    func make() -> FilterStep {
        switch self {
        case .transform: return .transform(TextTransform.trim.rawValue)
        case .replace: return .replace(find: "", with: "", regex: false)
        case .extract: return .extract(pattern: #"\d+"#, template: "")
        case .keepLines: return .keepLines(containing: "", keep: true)
        case .prefix: return .prefix("")
        case .suffix: return .suffix("")
        case .wrapLines: return .wrapLines(before: "", after: "")
        }
    }
}

struct FilterStepRow: View {
    @Binding var step: FilterStep
    let number: Int
    let failed: Bool
    let move: (Int) -> Void
    let remove: () -> Void
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(number).").monospacedDigit().foregroundStyle(failed ? .red : .secondary).frame(width: 22, alignment: .trailing)
            Text(L(step.title)).frame(width: 120, alignment: .leading)
            fields
            Spacer(minLength: 0)
            Button { move(-1) } label: { Image(systemName: "chevron.up") }.disabled(number == 1).help(L("Move Up"))
            Button { move(1) } label: { Image(systemName: "chevron.down") }.disabled(number == count).help(L("Move Down"))
            Button { remove() } label: { Image(systemName: "xmark.circle.fill") }.foregroundStyle(.secondary).help(L("Remove Step"))
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
    }

    @ViewBuilder var fields: some View {
        switch step {
        case .transform(let raw):
            Picker("", selection: Binding(get: { raw }, set: { step = .transform($0) })) {
                ForEach(TextTransform.allCases) { Text(L($0.title)).tag($0.rawValue) }
            }
            .labelsHidden().frame(maxWidth: 240)
        case .replace(let f, let w, let re):
            TextField(L("Find"), text: Binding(get: { f }, set: { step = .replace(find: $0, with: w, regex: re) })).frame(minWidth: 90)
            TextField(L("Replace with"), text: Binding(get: { w }, set: { step = .replace(find: f, with: $0, regex: re) })).frame(minWidth: 90)
            Toggle(L("Regex"), isOn: Binding(get: { re }, set: { step = .replace(find: f, with: w, regex: $0) })).fixedSize()
        case .extract(let p, let t):
            TextField(L("Regular expression"), text: Binding(get: { p }, set: { step = .extract(pattern: $0, template: t) })).frame(minWidth: 110)
            TextField(L("Output ($1 …), optional"), text: Binding(get: { t }, set: { step = .extract(pattern: p, template: $0) })).frame(minWidth: 90)
        case .keepLines(let s, let keep):
            Picker("", selection: Binding(get: { keep }, set: { step = .keepLines(containing: s, keep: $0) })) {
                Text(L("containing")).tag(true)
                Text(L("not containing")).tag(false)
            }
            .labelsHidden().fixedSize()
            TextField(L("Text"), text: Binding(get: { s }, set: { step = .keepLines(containing: $0, keep: keep) })).frame(minWidth: 110)
        case .prefix(let s):
            TextField(L("Text"), text: Binding(get: { s }, set: { step = .prefix($0) })).frame(minWidth: 140)
        case .suffix(let s):
            TextField(L("Text"), text: Binding(get: { s }, set: { step = .suffix($0) })).frame(minWidth: 140)
        case .wrapLines(let a, let b):
            TextField(L("Text before"), text: Binding(get: { a }, set: { step = .wrapLines(before: $0, after: b) })).frame(minWidth: 80)
            TextField(L("Text after"), text: Binding(get: { b }, set: { step = .wrapLines(before: a, after: $0) })).frame(minWidth: 80)
        }
    }
}

struct SplitPane: View {
    @Bindable var state: ToolsState

    var body: some View {
        let pieces = state.splitPieces
        @Bindable var model = state.model
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Picker(L("Split at:"), selection: $model.settings.splitter.by) {
                    ForEach(Splitter.By.allCases, id: \.self) { Text(SplitPane.title($0)).tag($0) }
                }
                .fixedSize()
                if model.settings.splitter.by == .custom {
                    TextField(L("Separator (\\n for a new line)"), text: $model.settings.splitter.custom).frame(width: 200)
                }
                Spacer()
            }
            HStack(spacing: 16) {
                Toggle(L("Trim spaces"), isOn: $model.settings.splitter.trim)
                Toggle(L("Skip empty pieces"), isOn: $model.settings.splitter.skipEmpty)
            }
            Text(String(format: L("%d pieces"), pieces.count)).font(.headline)
            List(Array(pieces.enumerated()), id: \.offset) { p in
                HStack(alignment: .firstTextBaseline) {
                    Text("\(p.offset + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
                    Text(RowText.make(p.element, specialSymbols: true, limit: 200)).lineLimit(2)
                }
            }
            .listStyle(.bordered)
            HStack {
                Note(L("Each piece becomes an item of its own; the first piece ends up at the top."))
                Spacer()
                Button(String(format: L("Make %d Items"), pieces.count)) { state.splitIntoItems() }
                    .disabled(pieces.count < 2).keyboardShortcut(.defaultAction)
            }
        }
    }

    static func title(_ b: Splitter.By) -> String {
        switch b {
        case .lines: return L("Each line")
        case .paragraphs: return L("Blank lines (paragraphs)")
        case .commas: return L("Commas")
        case .tabs: return L("Tabs")
        case .semicolons: return L("Semicolons")
        case .spaces: return L("Spaces")
        case .custom: return L("Other…")
        }
    }
}
