import AppKit
import ClipCore
import SwiftUI

// MARK: Ask window

@Observable
final class AskState {
    var question = ""
    var asking = false
    var result: AskAnswer?
    var sortNewest = false
    var shown = 10
    @ObservationIgnored let model: AppModel
    init(model: AppModel) { self.model = model }

    func ask() {
        let q = question.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        asking = true
        shown = 10
        Ask.run(q, model: model) { [weak self] r in self?.result = r; self?.asking = false }
    }

    var clips: [ClipItem] {
        guard let r = result else { return [] }
        return sortNewest ? r.clips.sorted { $0.lastCopiedAt > $1.lastCopiedAt } : r.clips
    }

    var allText: String { clips.prefix(shown).compactMap { $0.plainText ?? $0.imageText }.joined(separator: "\n") }
}

struct AskView: View {
    @Bindable var state: AskState
    private var model: AppModel { state.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.secondary)
                TextField(L("Ask in plain words, e.g. “the wifi password”"), text: $state.question)
                    .textFieldStyle(.roundedBorder).onSubmit { state.ask() }
                Button(L("Ask")) { state.ask() }.keyboardShortcut(.defaultAction).disabled(state.question.isEmpty || state.asking)
            }
            if let why = Intelligence.engine.unavailableReason {
                Label(why + " " + L("Matching clips are still listed."), systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if state.asking { ProgressView().controlSize(.small) }
            if let r = state.result {
                if let a = r.answer, !a.isEmpty {
                    Text(a).font(.title3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Note(L("Answered on this Mac by Apple Intelligence, from your clips only."))
                } else if let f = r.failure, Intelligence.available {
                    Text(f).foregroundStyle(.orange).font(.caption)
                }
                HStack {
                    Picker("", selection: $state.sortNewest) {
                        Text(L("Best Match")).tag(false)
                        Text(L("Newest")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    Button(L("Copy All")) { _ = model.saveSearchText(state.allText) }.disabled(state.clips.isEmpty)
                    ShareLink(item: state.allText) { Label(L("Share"), systemImage: "square.and.arrow.up") }.disabled(state.clips.isEmpty)
                }
                List {
                    ForEach(state.clips.prefix(state.shown), id: \.id) { it in
                        HStack {
                            if r.used.contains(it.id) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.shownTitle(it)).lineLimit(2)
                                Text(Browse.age(it.lastCopiedAt) + (AppIcons.name(it.application).map { " · " + $0 } ?? "")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(L("Copy")) { model.pick(it, action: .copy) }.controlSize(.small)
                        }
                    }
                    if state.clips.count > state.shown {
                        Button(L("Show More")) { state.shown += 10 }.buttonStyle(.link)
                    }
                    if state.clips.isEmpty { Text(L("No clips match.")).foregroundStyle(.secondary) }
                }
            } else {
                Spacer()
            }
        }
        .padding(14)
        .frame(minWidth: 520, idealWidth: 600, maxWidth: .infinity, minHeight: 360, idealHeight: 480, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: Inspector parts: summary, solve, checklist

struct SummaryRow: View {
    let item: ClipItem
    let model: AppModel
    @State private var working = false

    var body: some View {
        if Summaries.wanted(item), !model.contentHidden {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let s = item.summary {
                    Text("TL;DR").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(s).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if Intelligence.available {
                    if working { ProgressView().controlSize(.small) }
                    Button(item.summary == nil ? "TL;DR" : L("Update Summary")) {
                        working = true
                        model.summarize(item) { _ in working = false }
                    }
                    .controlSize(.small).disabled(working)
                    .help(L("A one-line summary, made on this Mac by Apple Intelligence"))
                }
            }
        }
    }
}

struct SolveRow: View {
    let text: String
    let model: AppModel
    @State private var forced = false

    var body: some View {
        if let s = Solver.solve(text, rates: model.rates) {
            if s.confident || forced {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("= " + s.answer).font(.title3.monospacedDigit()).textSelection(.enabled)
                        Button(L("Copy")) { _ = model.saveSearchText(s.answer) }.controlSize(.small)
                    }
                    ForEach(s.details, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                }
            } else {
                Button(L("Solve")) { forced = true }.controlSize(.small)
                    .help(L("This could be a sum, a date or a range; Solve works it out as a sum"))
            }
        }
    }
}

struct ChecklistView: View {
    let item: ClipItem
    let lines: [Checklist.Line]
    let model: AppModel

    func ticked(_ i: Int) -> Bool { lines[i].tickedInText != item.checked.contains(i) }

    var body: some View {
        let done = lines.indices.filter(ticked).count
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("Checklist")).font(.headline)
                ProgressView(value: Double(done), total: Double(lines.count)).frame(width: 80)
                Text(String(format: L("%d of %d done"), done, lines.count)).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(lines.indices, id: \.self) { i in
                Toggle(isOn: Binding(get: { ticked(i) }, set: { _ in
                    model.change(item.id) { if $0.checked.contains(i) { $0.checked.remove(i) } else { $0.checked.insert(i) } }
                })) {
                    Text(lines[i].text).strikethrough(ticked(i)).foregroundStyle(ticked(i) ? .secondary : .primary)
                }
            }
        }
    }
}

// MARK: Tools › Rewrite

struct RewritePane: View {
    let state: ToolsState
    @State private var kind: Rewrite = .proofread
    @State private var result: String?
    @State private var failure: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let why = Intelligence.engine.unavailableReason {
                Label(why, systemImage: "info.circle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            FlowLayout(spacing: 6) {
                ForEach(Rewrite.allCases) { r in
                    Button(r.title) { run(r) }.disabled(!Intelligence.available || working)
                }
            }
            if working { ProgressView().controlSize(.small) }
            ScrollView {
                Text(result ?? failure ?? L("Pick a rewrite. It runs on this Mac with Apple Intelligence; nothing leaves the Mac."))
                    .foregroundStyle(result == nil ? .secondary : .primary)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading).padding(6)
            }
            .background(Color(nsColor: .textBackgroundColor)).border(Color.secondary.opacity(0.3))
            ResultButtons(state: state, text: result)
        }
        .onChange(of: state.item?.id) { _, _ in result = nil; failure = nil }
    }

    func run(_ r: Rewrite) {
        kind = r; working = true; failure = nil
        r.run(state.text) { res in
            working = false
            switch res {
            case .success(let t): result = t
            case .failure(let e): result = nil; failure = e.localizedDescription
            }
        }
    }
}
