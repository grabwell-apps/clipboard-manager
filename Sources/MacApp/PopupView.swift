import AppKit
import ClipCore
import SwiftUI

struct PopupView: View {
    @Bindable var state: PopupState
    let controller: PopupController
    @FocusState private var searchFocused: Bool

    private var settings: ClipCore.Settings { state.model.settings }

    var body: some View {
        VStack(spacing: 0) {
            header
            if state.model.settings.paused || !state.model.settings.keepHistory { pauseBar }
            if state.tabs.count > 1 { tabStrip }
            Divider()
            if state.model.isLocked(state.tab) {
                LockedView(model: state.model, compact: true) { state.refreshResults(keepSelection: false) }
            } else if state.model.settings.popupLayout == .cards { cards } else { list }
            if !state.marked.isEmpty { markBar }
            if !state.footer.isEmpty && state.model.settings.popupLayout == .list {
                Divider()
                footer
            }
        }
        .popupTheme(state.model.settings)
        .onAppear { searchFocused = true }
        .onChange(of: state.focusRequest) { searchFocused = true }
    }

    // MARK: Search

    private var searchVisible: Bool {
        switch settings.searchField {
        case .always: return true
        case .duringSearch: return !state.query.isEmpty
        case .never: return false
        }
    }

    /// The search field is always there to take typing; "During search" and "Never" only hide it.
    private var header: some View {
        HStack(spacing: 6) {
            if settings.showTitle && searchVisible {
                Text(L("Clipboard")).font(.headline).foregroundStyle(.secondary)
            }
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).opacity(searchVisible ? 1 : 0)
            TextField(L("Type to search"), text: $state.query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .accessibilityLabel(L("Search the clipboard history"))
                .opacity(searchVisible ? 1 : 0)
            if settings.pasteAutomatically {
                Text(state.target.map { "→ " + $0 } ?? L("No target"))
                    .font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: 120, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
                    .help(state.target.map { String(format: L("Picking pastes into %@"), $0) } ?? L("No app to paste into; picking only copies"))
                    .opacity(searchVisible ? 1 : 0)
            }
            Button { state.keptOpen.toggle() } label: {
                Image(systemName: state.keptOpen ? "pin.fill" : "pin").foregroundStyle(state.keptOpen ? Color.accentColor : .secondary)
            }
            .buttonStyle(.borderless)
            .help(state.keptOpen ? L("Kept open while you switch apps (⌥⌘P)") : L("Keep open while switching apps (⌥⌘P)"))
            .accessibilityLabel(L("Keep open"))
            .opacity(searchVisible ? 1 : 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, searchVisible ? 26 : 0)
        .padding(.bottom, searchVisible ? 8 : 0)
        .frame(height: searchVisible ? nil : 1)
        .clipped()
    }

    /// Tabs: Recent, Saved, each kind present, collections. Tab / ⇧Tab or ⌘] / ⌘[ switch them.
    private var tabStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(state.tabs, id: \.self) { place in
                        let on = state.tab == place
                        Button { state.tab = place } label: {
                            Label(place == .all ? L("Recent") : place.title(state.model), systemImage: place.symbol)
                                .labelStyle(.titleAndIcon).font(.caption)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(on ? Palette(state.model.settings).accent.opacity(0.25) : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(place)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 5)
            }
            .onChange(of: state.tab) { proxy.scrollTo(state.tab) }
            .onAppear { if state.tab != .all { proxy.scrollTo(state.tab) } }
        }
    }

    /// Shown while items are marked (⌘-click or ⇧↑/⇧↓): what Return does with them, and buttons.
    private var markBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            HStack(spacing: 6) {
                Text(String(format: L("%d marked"), state.marked.count)).font(.callout.bold())
                Spacer()
                Button(L("Paste All")) { controller.pasteAll(plain: state.model.settings.pasteWithoutFormatting, remove: false) }
                    .help(L("Return. ⌥Return: as plain text. ⇧Return: then remove them."))
                Button(L("One by One")) { controller.pasteOneByOne() }.help(L("⌘Return: each ⌘V pastes the next one"))
                Button(L("Copy as One")) { controller.copyAsOne() }.help(L("Joins the texts, one per line, into a new item"))
                Button { state.marked = [] } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).help(L("Unmark all (Esc)")).accessibilityLabel(L("Unmark all"))
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.bottom, 6)
    }

    /// The card strip along the bottom of the screen.
    private var cards: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    if state.results.isEmpty { emptyState.frame(width: 320) }
                    ForEach(Array(state.results.enumerated()), id: \.element.item.id) { index, result in
                        Card(result: result, index: index, state: state, controller: controller).id(result.item.id)
                    }
                }
                .padding(10)
            }
            .onChange(of: state.scrollRequest) { if let item = state.selectedItem { proxy.scrollTo(item.id) } }
        }
    }

    private var pauseBar: some View {
        HStack {
            Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
            Text(pauseText).font(.callout)
            Spacer()
            if state.model.settings.paused {
                Button(L("Resume now")) { state.model.resume() }.controlSize(.small)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color.orange.opacity(0.12))
        .padding(.top, searchVisible ? 0 : 26)
    }

    private var pauseText: String {
        if !state.model.settings.keepHistory { return L("History is switched off in Settings › Storage") }
        if let until = state.model.pausedUntil {
            return String(format: L("Recording paused until %@"), DateFormatter.localizedString(from: until, dateStyle: .none, timeStyle: .short))
        }
        return L("Recording paused")
    }

    // MARK: List

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if state.results.isEmpty { emptyState }
                    ForEach(Array(state.results.enumerated()), id: \.element.item.id) { index, result in
                        ItemRow(result: result, index: index, state: state, controller: controller)
                            .id(result.item.id)
                    }
                }
                .padding(.vertical, 4)
            }
            .onChange(of: state.scrollRequest) {
                if let item = state.selectedItem { proxy.scrollTo(item.id) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            if state.query.isEmpty {
                Text(L("Nothing copied yet")).font(.headline)
                Text(L("Copy something in any app and it appears here.")).foregroundStyle(.secondary)
                if state.model.items.isEmpty {
                    Button(L("Try It")) { controller.tryIt() }
                        .help(L("Copies a sample text, picture, link, file and test card number, so you see each land"))
                }
            } else {
                Text(L("Try another search")).font(.headline)
                Text(L("Press Return to save the search text as a new item.")).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 0) {
            ForEach(Array(state.footer.enumerated()), id: \.element) { offset, row in
                let index = state.results.count + offset
                FooterRowView(row: row, selected: state.selected == index, shift: state.heldModifiers & Shortcut.shift != 0, settings: state.model.settings)
                    .contentShape(Rectangle())
                    .onHover { if $0 { state.selected = index } }
                    .onTapGesture { controller.runFooter(row) }
            }
        }
        .padding(.vertical, 4)
    }
}

struct FooterRowView: View {
    let row: FooterRow
    let selected: Bool
    let shift: Bool
    var settings = ClipCore.Settings()

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(keys).foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 3)
        .background(selected ? Palette(settings).selection : .clear)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var title: String {
        switch row {
        case .clear: return shift ? L("Clear all") : L("Clear")
        case .window: return L("History Window…")
        case .emoji: return L("Emoji & Symbols…")
        case .settings: return L("Settings…")
        case .about: return L("About Grabwell Clipboard")
        case .quit: return L("Quit")
        }
    }

    private var keys: String {
        switch row {
        case .clear: return shift ? "⇧⌥⌘⌫" : "⌥⌘⌫"
        case .window: return "⌘O"
        case .emoji: return "⌃⌘Space"
        case .settings: return "⌘,"
        case .about: return ""
        case .quit: return "⌘Q"
        }
    }
}

struct ItemRow: View {
    let result: SearchResult
    let index: Int
    @Bindable var state: PopupState
    let controller: PopupController

    private var item: ClipItem { result.item }
    private var settings: ClipCore.Settings { state.model.settings }
    private var selected: Bool { state.selected == index }

    var body: some View {
        HStack(spacing: 8) {
            if settings.showAppIcons {
                Group {
                    if let icon = AppIcons.icon(item.application) { Image(nsImage: icon).resizable() } else { Color.clear }
                }
                .frame(width: 16, height: 16)
            }
            if (settings.showKindIcons && item.category != .image) || item.isSecret {
                Image(systemName: item.isSecret ? "lock.fill" : item.category.symbol).foregroundStyle(.secondary).frame(width: 14)
            }
            if let n = state.marked.firstIndex(of: item.id) {
                Text("\(n + 1)").font(.caption.bold()).foregroundStyle(.white)
                    .frame(width: 18, height: 18).background(Circle().fill(Color.accentColor))
                    .accessibilityLabel(String(format: L("marked %d"), n + 1))
            }
            if item.saved { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
            if settings.markPasted, item.pastedAt != nil { PastedMark() }
            content.font(Appearance.font(settings))
            Spacer(minLength: 4)
            if (settings.showTimestamps || settings.showSizes) && item.id >= 0 {  // snippets have no copy time
                Text([settings.showTimestamps ? Browse.age(item.lastCopiedAt) : nil,
                      settings.showSizes ? Browse.size(item.byteCount) : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.tertiary).lineLimit(1)
            }
            if let answer = solved {
                Text("= " + answer).font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            if let swatch = swatch {
                Circle().fill(swatch).frame(width: 12, height: 12).overlay(Circle().stroke(.secondary.opacity(0.5), lineWidth: 0.5))
            }
            Text(hint).font(.callout.monospaced()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, settings.rowDensity.padding)
        .frame(minHeight: settings.rowDensity == .compact ? 18 : 22)
        .background(RowHighlight(selected: selected, flashing: state.flashing == item.id, settings: settings))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside, state.selected != index { state.selected = index; controller.hoverChanged() }
        }
        .onTapGesture {
            let m = UInt(NSEvent.modifierFlags.rawValue) & Shortcut.mask
            if m == Shortcut.command {
                // ⌘-click marks the item for Paste All / One by One / Copy as one.
                state.toggleMark(item.id)
            } else if m == Shortcut.shift {
                // ⇧-click pastes and then removes the item.
                controller.pick(item, (PickAction.forModifiers(0, settings: settings)?.plain ?? false) ? .pastePlain : .paste, removeAfter: true)
            } else if let action = PickAction.forModifiers(m, settings: settings) ?? PickAction.forModifiers(0, settings: settings) {
                controller.pick(item, action)
            }
        }
        .contextMenu {
            Button(item.isPinned ? L("Unpin") : L("Pin")) { state.model.togglePin(item) }
            Button(L("Edit…")) { controller.edit(item) }
            Button(L("Copy")) { controller.pick(item, .copy) }
            Button(L("Paste without formatting")) { controller.pick(item, .pastePlain) }
            Button(item.saved ? L("Unsave") : L("Save")) { state.model.toggleSaved(item) }
            Button(L("Add to Queue")) { controller.multi.add([item]) }
            if !state.model.fileableCollections.isEmpty {
                Menu(L("Collections")) {
                    ForEach(state.model.fileableCollections) { c in
                        let member = item.collections.contains(c.id)
                        Button { state.model.setCollection(item, c.id, member: !member) } label: {
                            if member { Label(state.model.history.path(of: c.id), systemImage: "checkmark") } else { Text(state.model.history.path(of: c.id)) }
                        }
                    }
                }
            }
            Button(L("Duplicate")) { state.model.duplicate(item) }
            ToolsMenuItems(item: item, model: state.model, before: { controller.close() },
                           findSimilar: { state.query = AppModel.similarQuery($0) },
                           showInContext: state.query.isEmpty && state.tab == .all ? nil : { controller.showInContext($0) })
            Button(L("Export…")) { controller.close(); Export.item(item, model: state.model) }
            Divider()
            Button(L("Delete"), role: .destructive) { state.model.delete(item) }
        }
        .modifier(PinDrag(item: item, state: state))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(named: item.isPinned ? L("Unpin") : L("Pin")) { state.model.togglePin(item) }
        .accessibilityAction(named: L("Delete")) { state.model.delete(item) }
    }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .image:
            if settings.showThumbnails, state.model.showsPictures, let t = item.thumbnail ?? item.imageData, let img = NSImage(data: t) {
                let h = CGFloat(max(16, settings.imageMaxHeight))
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: h, alignment: .leading)
            } else {
                Text(state.model.shownTitle(item).isEmpty ? L("Image") : state.model.shownTitle(item)).italic().lineLimit(1)
            }
        case .file:
            HStack(spacing: 4) {
                if let first = item.fileURLs.first, first.isFileURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: first.path)).resizable().frame(width: 14, height: 14)
                }
                let gone = state.model.filesGone(item)
                highlighted.lineLimit(1).truncationMode(.middle).foregroundStyle(gone ? .secondary : .primary)
                if gone { MissingFilesMark(kept: state.model.hasKeptFiles(item)) }
            }
        case .text:
            if result.ranges.isEmpty, settings.richRows, !state.model.contentHidden,
               let rich = RichRows.firstLine(item, limit: settings.rowTitleLength) {
                Text(rich).lineLimit(1).truncationMode(.tail)
            } else {
                highlighted.lineLimit(max(1, min(3, settings.rowLines))).truncationMode(.tail)
            }
        }
    }

    private var highlighted: Text {
        let shown = RowText.make(state.model.rowTitle(item), specialSymbols: settings.showSpecialSymbols)
        var a = AttributedString(shown)
        let length = (shown as NSString).length
        for r in result.ranges where r.location + r.length <= length {
            guard let range = Range(r, in: shown), let ar = Range(range, in: a) else { continue }
            switch settings.highlightStyle {
            case .bold: a[ar].inlinePresentationIntent = .stronglyEmphasized
            case .italic: a[ar].inlinePresentationIntent = .emphasized
            case .underline: a[ar].underlineStyle = .single
            case .color: a[ar].foregroundColor = Palette(settings).accent
            }
        }
        return Text(a)
    }

    /// A copied sum's answer, shown at the end of its row.
    private var solved: String? {
        guard item.kind == .text, !item.isSecret, !state.model.contentHidden, let t = item.plainText, t.count <= 200,
              let s = Solver.solve(t, rates: state.model.rates), s.confident else { return nil }
        return s.answer
    }

    private var swatch: Color? {
        guard settings.showColorSwatch, item.kind == .text, let c = ColorCode.parse(item.plainText ?? "") else { return nil }
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }

    /// ⌘1…⌘9 for the first nine unpinned rows, ⌘ + letter for pins; the symbol follows the modifiers held
    /// (copy, paste, or the other formatting).
    private var hint: String {
        let hints = PickAction.hints(settings)
        let held = state.heldModifiers
        let symbol: String
        if held & Shortcut.shift != 0 { symbol = hints.flipped }
        else if held == Shortcut.option { symbol = "⌥" }
        else { symbol = "⌘" }
        if let pin = item.pin { return symbol + pin.uppercased() }
        if settings.showItemNumbers, let n = state.number(of: item) { return symbol + "\(n)" }
        return ""
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if let pin = item.pin { parts.append(String(format: L("Pinned, key %@"), pin.uppercased())) }
        switch item.kind {
        case .image: parts.append(L("Image"))
        case .file: parts.append(L("Files") + ": " + state.model.shownTitle(item))
        case .text: parts.append(String(state.model.shownTitle(item).prefix(200)))
        }
        if let app = AppIcons.name(item.application) { parts.append(String(format: L("from %@"), app)) }
        return parts.joined(separator: ", ")
    }
}

/// Pins can be dragged into a new order (not while searching).
struct PinDrag: ViewModifier {
    let item: ClipItem
    let state: PopupState

    func body(content: Content) -> some View {
        if item.isPinned && state.query.isEmpty {
            content
                .draggable("grabwell-pin:\(item.id)")
                .dropDestination(for: String.self) { values, _ in
                    guard let v = values.first, v.hasPrefix("grabwell-pin:"), let id = Int64(v.dropFirst(13)),
                          let moved = state.model.history.item(id) else { return false }
                    let target = state.model.history.pinned.firstIndex { $0.id == item.id } ?? 0
                    state.model.movePin(moved, to: target)
                    return true
                }
        } else {
            content
        }
    }
}

/// One card of the card strip.
struct Card: View {
    let result: SearchResult
    let index: Int
    @Bindable var state: PopupState
    let controller: PopupController
    private var item: ClipItem { result.item }
    private var settings: ClipCore.Settings { state.model.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                if let icon = AppIcons.icon(item.application) { Image(nsImage: icon).resizable().frame(width: 14, height: 14) }
                Text(L(item.category.title)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let n = state.marked.firstIndex(of: item.id) {
                    Text("\(n + 1)").font(.caption.bold()).foregroundStyle(.white).frame(width: 18, height: 18).background(Circle().fill(Color.accentColor))
                }
                if let p = item.pin { Text("⌘" + p.uppercased()).font(.caption.monospaced()).foregroundStyle(.secondary) }
                else if let n = state.number(of: item) { Text("⌘\(n)").font(.caption.monospaced()).foregroundStyle(.secondary) }
            }
            if item.category == .image, state.model.showsPictures, let t = item.thumbnail, let img = NSImage(data: t) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(String(state.model.shownTitle(item).prefix(400))).font(Appearance.font(settings, 12)).lineLimit(7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            Text(Browse.age(item.lastCopiedAt)).font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(width: 200)
        .frame(minHeight: 120, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(state.flashing == item.id ? Color.accentColor : state.selected == index ? Color.accentColor.opacity(0.8) : .clear, lineWidth: 3))
        .contentShape(Rectangle())
        .onHover { if $0 { state.selected = index } }
        .onTapGesture {
            let m = UInt(NSEvent.modifierFlags.rawValue) & Shortcut.mask
            if m == Shortcut.command { state.toggleMark(item.id) }
            else if let a = PickAction.forModifiers(m, settings: settings) ?? PickAction.forModifiers(0, settings: settings) { controller.pick(item, a) }
        }
        .onDrag { ItemDrag.provider(item, model: state.model) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
