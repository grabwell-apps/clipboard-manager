import AppKit
import ClipCore
import NaturalLanguage
import SwiftUI
#if canImport(Translation)
import Translation
#endif

enum ToolsTab: String, CaseIterable, Identifiable {
    case transform, filters, split, words, translate, rewrite
    var id: String { rawValue }
    var title: String {
        switch self {
        case .transform: return L("Transform")
        case .filters: return L("Filters")
        case .split: return L("Split")
        case .words: return L("Pick Words")
        case .translate: return L("Translate")
        case .rewrite: return L("Rewrite")
        }
    }
}

/// The Tools window's state: which item, which tab, and the chosen transform.
@Observable
final class ToolsState {
    var item: ClipItem?
    var tab: ToolsTab = .transform
    var transform: TextTransform = .upper
    var picked: [Int] = []
    var separator = " "
    /// The filter shown in the Filters tab (M14).
    var filterID: UUID?
    /// A message from the last import or export.
    var filterNote: String?
    @ObservationIgnored let model: AppModel
    /// Pastes text into the app that was in front (set by the controller).
    @ObservationIgnored var paste: (String) -> Void = { _ in }

    init(model: AppModel) { self.model = model }

    var text: String { item.map { model.history.complete($0) }.flatMap { $0.plainText ?? $0.imageText } ?? "" }

    func show(_ item: ClipItem, tab: ToolsTab) {
        self.item = item
        self.tab = tab
        picked = []
        if let first = TextTransform.useful(for: text).first { transform = first }
    }

    var result: String? { transform.apply(text) }

    var pieces: [String] { WordSplit.pieces(text) }
    var pickedText: String { WordSplit.joined(picked.sorted().compactMap { pieces.indices.contains($0) ? pieces[$0] : nil }, separator: separator) }

    func togglePiece(_ i: Int) { if let at = picked.firstIndex(of: i) { picked.remove(at: at) } else { picked.append(i) } }

    /// Copies a result: it goes on the clipboard and into the history as a new item.
    func copy(_ s: String) { _ = model.saveSearchText(s) }

    func saveAsItem(_ s: String) { _ = model.newItem(text: s, name: nil, saved: false, collection: nil) }
}

struct ToolsView: View {
    @Bindable var state: ToolsState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $state.tab) {
                ForEach(ToolsTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            if state.text.isEmpty {
                Text(L("This item has no text to work with.")).foregroundStyle(.secondary)
                Spacer()
            } else {
                switch state.tab {
                case .transform: TransformPane(state: state)
                case .filters: FiltersPane(state: state)
                case .split: SplitPane(state: state)
                case .words: WordsPane(state: state)
                case .translate: TranslatePane(state: state)
                case .rewrite: RewritePane(state: state)
                }
            }
        }
        .padding(14)
        .frame(minWidth: 680, idealWidth: 720, maxWidth: .infinity, minHeight: 440, idealHeight: 500, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ResultButtons: View {
    let state: ToolsState
    let text: String?
    var body: some View {
        HStack {
            Spacer()
            Button(L("Save as New Item")) { if let text { state.saveAsItem(text) } }.disabled(text?.isEmpty ?? true)
            Button(L("Copy")) { if let text { state.copy(text) } }.disabled(text?.isEmpty ?? true)
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Button(L("Paste")) { if let text { state.paste(text) } }.disabled(text?.isEmpty ?? true)
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct TransformPane: View {
    @Bindable var state: ToolsState

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            List(TextTransform.allCases, selection: Binding(get: { state.transform }, set: { if let t = $0 { state.transform = t } })) { t in
                let ok = t.apply(state.text) != nil
                Text(L(t.title)).foregroundStyle(ok ? .primary : .tertiary).tag(t)
            }
            .frame(width: 200)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Result")).font(.headline)
                ScrollView {
                    Text(state.result ?? unavailable)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(state.result == nil ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(6)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .border(Color.secondary.opacity(0.3))
                ResultButtons(state: state, text: state.result)
            }
        }
    }

    var unavailable: String {
        switch state.transform {
        case .formatJSON, .compactJSON: return L("This text isn't valid JSON.")
        case .removeTracking: return L("No tracking parameters found in this text's links.")
        default: return L("Not available for this text.")
        }
    }
}

private struct WordsPane: View {
    @Bindable var state: ToolsState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Note(L("Click the pieces you want, in any order; they're joined in the order they appear."))
            ScrollView {
                FlowLayout(spacing: 6) {
                    ForEach(Array(state.pieces.enumerated()), id: \.offset) { i, p in
                        let on = state.picked.contains(i)
                        Button { state.togglePiece(i) } label: {
                            Text(p).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor : Color.secondary.opacity(0.15)))
                                .foregroundStyle(on ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 120)
            HStack {
                Picker(L("Join with:"), selection: $state.separator) {
                    Text(L("Space")).tag(" ")
                    Text(L("Nothing")).tag("")
                    Text(L("New line")).tag("\n")
                    Text(L("Comma")).tag(", ")
                }
                .fixedSize()
                Button(L("Select All")) { state.picked = Array(state.pieces.indices) }
                Button(L("Clear")) { state.picked = [] }.disabled(state.picked.isEmpty)
            }
            Text(state.pickedText.isEmpty ? L("Nothing picked yet") : state.pickedText)
                .lineLimit(3).foregroundStyle(state.pickedText.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6).background(Color(nsColor: .textBackgroundColor)).border(Color.secondary.opacity(0.3))
            ResultButtons(state: state, text: state.pickedText)
        }
    }
}

// MARK: Translation

enum Languages {
    /// The language a text is written in, when sure enough.
    static func detect(_ text: String) -> Locale.Language? {
        let r = NLLanguageRecognizer()
        r.processString(String(text.prefix(2000)))
        guard let (lang, p) = r.languageHypotheses(withMaximum: 1).first, p > 0.6 else { return nil }
        return Locale.Language(identifier: lang.rawValue)
    }

    /// The user's languages, from System Settings › Language & Region.
    static var mine: [Locale.Language] {
        var seen = Set<String>()
        return Locale.preferredLanguages.map { Locale.Language(identifier: $0) }
            .filter { seen.insert($0.languageCode?.identifier ?? "").inserted }
    }

    /// True when the text is in a language that isn't one of the user's.
    static func isForeign(_ text: String) -> Bool {
        guard text.count >= 12, let l = detect(text)?.languageCode else { return false }
        return !mine.contains { $0.languageCode == l }
    }

    static func name(_ l: Locale.Language) -> String {
        Locale.current.localizedString(forLanguageCode: l.languageCode?.identifier ?? "") ?? l.minimalIdentifier
    }

    static let targets: [Locale.Language] = {
        var list = mine
        for id in ["en", "es", "fr", "de", "it", "pt", "zh", "ja", "ko", "ar", "ru", "hi", "tr", "nl", "pl", "uk", "vi", "th", "id"] {
            let l = Locale.Language(identifier: id)
            if !list.contains(where: { $0.languageCode == l.languageCode }) { list.append(l) }
        }
        return list
    }()
}

private struct TranslatePane: View {
    @Bindable var state: ToolsState

    var body: some View {
        if #available(macOS 15, *) {
            TranslateView(state: state)
        } else {
            Text(L("Translation needs macOS 15 or later.")).foregroundStyle(.secondary)
        }
    }
}

@available(macOS 15, *)
private struct TranslateView: View {
    let state: ToolsState
    @State private var target: Locale.Language = Languages.mine.first ?? Locale.Language(identifier: "en")
    @State private var translated: String?
    @State private var failed: String?
    @State private var config: TranslationSession.Configuration?

    var body: some View {
        let source = Languages.detect(state.text)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(source.map { String(format: L("From %@"), Languages.name($0)) } ?? L("Language not recognised"))
                Picker(L("to"), selection: $target) {
                    ForEach(Languages.targets, id: \.minimalIdentifier) { Text(Languages.name($0)).tag($0) }
                }
                .fixedSize()
                Button(L("Translate")) { run(source) }.disabled(System.selfTest)
            }
            HStack(alignment: .top, spacing: 8) {
                box(state.text)
                box(translated ?? failed ?? L("Press Translate. It runs on this Mac with Apple's translation; a language may need a one-time download, which macOS asks about."),
                    dim: translated == nil)
            }
            ResultButtons(state: state, text: translated)
        }
        .onAppear {
            // Never offer the text's own language as the first choice.
            if let src = source?.languageCode, target.languageCode == src,
               let other = Languages.targets.first(where: { $0.languageCode != src }) { target = other }
        }
        .translationTask(config) { session in
            do {
                let r = try await session.translate(state.text)
                await MainActor.run { translated = r.targetText; failed = nil }
            } catch {
                await MainActor.run { failed = String(format: L("Couldn't translate: %@"), error.localizedDescription) }
            }
        }
    }

    func run(_ source: Locale.Language?) {
        translated = nil
        if config?.source == source && config?.target == target { config?.invalidate() } else {
            config = TranslationSession.Configuration(source: source, target: target)
        }
    }

    func box(_ s: String, dim: Bool = false) -> some View {
        ScrollView {
            Text(s).textSelection(.enabled).foregroundStyle(dim ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .topLeading).padding(6)
        }
        .background(Color(nsColor: .textBackgroundColor)).border(Color.secondary.opacity(0.3))
    }
}

// MARK: Chips and smart actions

/// A wrapping row of views (chips, word pieces).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing
            widest = max(widest, min(x - spacing, width))
            row = max(row, s.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(s.width, bounds.width), height: s.height))
            x += s.width + spacing
            row = max(row, s.height)
        }
    }
}

/// What can be done with a link, phone number, email or address (chips and whole items).
enum SmartActions {
    struct Action { let title: String; let symbol: String; let run: () -> Void }

    static func actions(kind: Chip.Kind, text: String, settings: ClipCore.Settings) -> [Action] {
        switch kind {
        case .link:
            guard let url = SmartLink.web(text) else { return [] }
            return [Action(title: L("Open Link"), symbol: "safari") { open(url, app: settings.linkApp) },
                    Action(title: L("Add to Reading List"), symbol: "eyeglasses") { readingList(url) }]
        case .email:
            return SmartLink.mail(text).map { u in [Action(title: L("New Email"), symbol: "envelope") { System.open(u) }] } ?? []
        case .phone:
            return [(L("Call"), "phone", false, false), (L("FaceTime"), "video", true, false), (L("Message"), "message", false, true)].compactMap { t, s, ft, msg in
                SmartLink.phone(text, facetime: ft, message: msg).map { u in Action(title: t, symbol: s) { System.open(u) } }
            }
        case .address:
            return SmartLink.map(text, app: settings.mapsApp).map { u in [Action(title: L("Show in Maps"), symbol: "map") { System.open(u) }] } ?? []
        default: return []
        }
    }

    /// Actions for a whole item, from its kind.
    static func actions(for item: ClipItem, settings: ClipCore.Settings) -> [Action] {
        guard !item.isSecret, let text = item.plainText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return [] }
        switch item.category {
        case .link: return actions(kind: .link, text: text, settings: settings)
        case .email: return actions(kind: .email, text: text, settings: settings)
        case .phone: return actions(kind: .phone, text: text, settings: settings)
        case .address: return actions(kind: .address, text: text, settings: settings)
        default: return []
        }
    }

    static func open(_ url: URL, app: String?) {
        if System.selfTest { return System.record("open \(url.absoluteString)" + (app.map { " in \($0)" } ?? "")) }
        if let app, let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    static func readingList(_ url: URL) {
        if System.selfTest { return System.record("reading list \(url.absoluteString)") }
        NSSharingService(named: .addToSafariReadingList)?.perform(withItems: [url])
    }
}

/// Chips under a text: click to copy; right-click for Open, Call, Mail, Maps.
struct ChipsView: View {
    let text: String
    let model: AppModel

    var body: some View {
        let chips = Chips.find(in: text)
        if model.settings.showChips, !chips.isEmpty {
            FlowLayout(spacing: 5) {
                ForEach(chips, id: \.self) { c in
                    Button { _ = model.saveSearchText(c.text) } label: {
                        Label(c.text, systemImage: c.kind.symbol).lineLimit(1).truncationMode(.middle)
                            .font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .help(L(c.kind.title) + " · " + L("click to copy"))
                    .contextMenu {
                        Button(L("Copy")) { _ = model.saveSearchText(c.text) }
                        ForEach(SmartActions.actions(kind: c.kind, text: c.text, settings: model.settings), id: \.title) { a in
                            Button(a.title, action: a.run)
                        }
                    }
                }
            }
        }
        if let rows = Table.cells(text) {
            HStack {
                Label(String(format: L("Table: %d rows × %d columns"), rows.count, rows.first?.count ?? 0), systemImage: "tablecells")
                    .font(.caption).foregroundStyle(.secondary)
                Button(L("Copy as Markdown")) { _ = model.saveSearchText(Table.markdown(rows)) }.controlSize(.small)
            }
        }
    }
}

/// Read-only text whose selection can be saved as its own item (text read from a picture).
struct SelectableText: NSViewRepresentable {
    let text: String
    @Binding var selection: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.font = .systemFont(ofSize: NSFont.smallSystemFontSize + 1)
        tv.delegate = context.coordinator
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let tv = scroll.documentView as! NSTextView
        if tv.string != text { tv.string = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let parent: SelectableText
        init(_ p: SelectableText) { parent = p }
        func textViewDidChangeSelection(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            let r = tv.selectedRange()
            parent.selection = r.length > 0 ? (tv.string as NSString).substring(with: r) : ""
        }
    }
}

/// "Text in the picture": the text, chips, Copy All and Save Selection as Item.
struct PictureText: View {
    let text: String
    let model: AppModel
    @State private var selection = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Text in the picture")).font(.headline)
            SelectableText(text: text, selection: $selection).frame(minHeight: 60, idealHeight: 110, maxHeight: 180)
                .border(Color.secondary.opacity(0.3))
            HStack {
                Button(L("Copy All")) { _ = model.saveSearchText(text) }
                Button(L("Save Selection as Item")) { _ = model.newItem(text: selection, name: nil, saved: false, collection: nil) }
                    .disabled(selection.isEmpty)
            }
            .controlSize(.small)
            ChipsView(text: text, model: model)
        }
    }
}

/// Right-click menu entries: smart actions for the item's kind, then the Tools.
struct ToolsMenuItems: View {
    let item: ClipItem
    let model: AppModel
    var before: () -> Void = {}
    /// Row 5.18 "Filter on this item" and row 5.15 "Show in context", from the list the menu belongs to.
    var findSimilar: ((ClipItem) -> Void)? = nil
    var showInContext: ((ClipItem) -> Void)? = nil

    var body: some View {
        let actions = SmartActions.actions(for: item, settings: model.settings)
        if let findSimilar, item.id >= 0, !item.isSecret, !AppModel.similarQuery(item).isEmpty {
            Button(L("Find Similar")) { findSimilar(item) }
        }
        if let showInContext, item.id >= 0 { Button(L("Show in Context")) { showInContext(item) } }
        if let u = item.sourceURL, let url = URL(string: u) {
            Button(L("Open Original Page")) { before(); System.open(url) }
        }
        // M17: rows 7.12, 3.26, 8.18, 8.19, 8.21–8.23, 8.20.
        if item.id >= 0 {
            Button(L("Rename…")) { before(); model.itemTool(.rename, [item]) }
            Button(L("Quick Look")) { before(); model.itemTool(.quickLook, [item]) }
            if !item.isSecret { Button(L("Share…")) { before(); model.itemTool(.share, [item]) } }
            if item.kind == .text {
                if !item.isSecret { Button(L("Search the Web")) { before(); model.itemTool(.webSearch, [item]) } }
                Menu(L("Show")) {
                    Button(L("Large Type")) { before(); model.itemTool(.largeType, [item]) }
                    if QRLimits.fits(model.history.complete(item).plainText ?? "") {
                        Button(L("QR Code")) { before(); model.itemTool(.qrCode, [item]) }
                    }
                }
                if !item.isSecret { Button(L("Read Aloud")) { before(); model.itemTool(.readAloud, [item]) } }
            }
            if item.kind == .image { Button(L("Edit Picture…")) { before(); model.itemTool(.editPicture, [item]) } }
            if item.kind != .file, !item.isSecret {
                if model.outsideEditing[item.id] != nil {
                    Button(L("Stop Editing in Another App")) { model.outsideEdit(item, false) }
                } else {
                    Button(L("Open in Another App")) { before(); model.outsideEdit(item, true) }
                }
            }
            if model.clipboardItem(other: item) != nil {
                Button(L("Compare with Clipboard")) { before(); model.itemTool(.compareWithClipboard, [item]) }
            }
        }
        if !actions.isEmpty || item.plainText != nil || item.imageText != nil { Divider() }
        ForEach(actions, id: \.title) { a in Button(a.title) { before(); a.run() } }
        if item.plainText != nil || item.imageText != nil {
            Button(L("Transform…")) { before(); model.openTools(item, .transform) }
            if !model.settings.textFilters.isEmpty, !item.isSecret {
                Menu(L("Filters")) {
                    ForEach(model.settings.textFilters) { f in Button(f.name) { before(); model.runFilterOn(f, item) } }
                    Divider()
                    Button(L("Edit Filters…")) { before(); model.openTools(item, .filters) }
                }
            }
            Button(L("Split into Items…")) { before(); model.openTools(item, .split) }
            Button(L("Pick Words…")) { before(); model.openTools(item, .words) }
            Button(L("Translate…")) { before(); model.openTools(item, .translate) }
            Button(L("Rewrite…")) { before(); model.openTools(item, .rewrite) }
        }
        if item.id >= 0, !item.isSecret {
            // Rows 3.24, 3.25, 7.18: one stored format, the source of rich text, the item as a file.
            let types = item.isComplete ? item.types : ((try? model.history.store.types(of: item.id)) ?? item.types)
            let rich = types.filter { $0 == ClipType.html || $0 == ClipType.rtf }
            if types.count > 1 || !rich.isEmpty {
                Menu(L("Paste As")) {
                    ForEach(types, id: \.self) { t in
                        Button(L(Formats.name(t))) { before(); model.pasteFormat(item, t, false) }
                    }
                    if !rich.isEmpty { Divider() }
                    ForEach(rich, id: \.self) { t in
                        Button(t == ClipType.html ? L("HTML Code as Text") : L("RTF Code as Text")) { before(); model.pasteFormat(item, t, true) }
                    }
                }
            }
            if item.kind != .file {
                Button(L("Copy as File")) { before(); model.fileAction(item, false) }
                Button(L("Paste as File")) { before(); model.fileAction(item, true) }
            }
            Button(L("Formats…")) { before(); model.openFormats(item) }
        }
        if item.id >= 0, item.plainText != nil, !item.isSecret {
            Button(L("New Snippet from Item")) { before(); model.newSnippet([item]) }
        }
        if item.id >= 0, let text = model.history.complete(item).plainText, !text.isEmpty {
            // Row 3.18: for fields that refuse a paste. A secret asks for Touch ID first.
            Button(L("Type In")) {
                before()
                if item.isSecret, model.settings.requireAuthForSecrets {
                    Auth.run(L("type a secret from your clipboard history")) { ok in if ok { model.typeIn(text) } }
                } else {
                    model.typeIn(text)
                }
            }
        }
        if item.id >= 0 {
            Button(L("Global Shortcut…")) { before(); model.addItemKey(item) }
            // Rows 18.2, 18.3: rules and the user's actions on this item.
            if !model.settings.copyRules.isEmpty, !item.isSecret {
                Button(L("Run Rules")) { model.runRulesOn(item) }
            }
            if !model.settings.customActions.isEmpty, !item.isSecret {
                Menu(L("Actions")) {
                    ForEach(model.settings.customActions) { a in Button(a.name) { before(); model.runActionOn(a, item) } }
                    Divider()
                    Button(L("Edit Actions…")) { before(); model.openRules() }
                }
            }
            // Row 4.10: keep the item in one of the five extra clipboards.
            Menu(L("Put in Extra Clipboard")) {
                ForEach(1...ExtraClipboards.count, id: \.self) { n in
                    let current = model.extraClipboard(n)
                    Button(String(format: L("%d: %@"), n, current.map { RowText.make($0.displayTitle, specialSymbols: false, limit: 30) } ?? L("Empty"))) {
                        model.setExtraClipboard(n, item.id)
                    }
                }
                if ExtraClipboards.normalized(model.settings.extraClipboards).contains(item.id) {
                    Divider()
                    Button(L("Take Out")) {
                        for n in 1...ExtraClipboards.count where model.extraClipboard(n)?.id == item.id { model.setExtraClipboard(n, nil) }
                    }
                }
            }
        }
    }
}

/// The inspector's row of smart actions and tools for a text item.
struct ToolButtons: View {
    let item: ClipItem
    let model: AppModel
    let text: String

    var body: some View {
        let actions = SmartActions.actions(for: item, settings: model.settings)
        let foreign = model.settings.offerTranslation && !item.isSecret && Languages.isForeign(text)
        FlowLayout(spacing: 6) {
            ForEach(actions, id: \.title) { a in Button { a.run() } label: { Label(a.title, systemImage: a.symbol) } }
            Button(L("Transform…")) { model.openTools(item, .transform) }
            Button(L("Pick Words…")) { model.openTools(item, .words) }
            if Intelligence.available { Button { model.openTools(item, .rewrite) } label: { Label(L("Rewrite…"), systemImage: "sparkles") } }
            if foreign {
                Button { model.openTools(item, .translate) } label: { Label(L("Translate…"), systemImage: "translate") }
                    .help(L("This text seems to be in another language"))
            }
        }
        .controlSize(.small)
    }
}
