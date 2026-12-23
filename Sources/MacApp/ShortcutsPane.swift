import AppKit
import ClipCore
import SwiftUI

// MARK: Settings › Shortcuts (M10, row 12.11)

/// Every global command with its keys (several per command), mouse triggers, the menu bar icon's clicks and the
/// apps that switch the keys off.
struct ShortcutsPane: View {
    @Bindable var model: AppModel
    let app: AppController
    @State private var selectedApp: String?
    @State private var showNumbers = false
    @State private var showSlots = false
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Note(L("These keys work in every app. A command can have several keys. ⌘/ in the popup, or Keyboard Shortcuts… in the menu bar icon's menu, lists them all."))
            group(L("Open:"), [.open, .openSaved, .openSnippets, .historyWindow, .settings, .cheatSheet])
            Divider()
            group(L("Without opening:"), [.pastePlain, .typeClipboard, .saveClipboard, .togglePause, .ignoreNext])
            SettingRow(label: L("Typing speed:")) {
                HStack {
                    Slider(value: $model.settings.typeInDelay, in: 0.003...0.1).frame(width: 160)
                    Text(String(format: L("%d ms between characters"), Int((model.settings.typeInDelay * 1000).rounded()))).monospacedDigit()
                }
                Note(L("Type In types an item as keystrokes, for fields that refuse a paste (password confirmations, remote desktops). Esc stops it."))
            }
            Divider()
            group(L("Quick Copy:"), [.quickPrevious, .quickNext])
            SettingRow(label: "") {
                Toggle(L("Paste when the keys are let go"), isOn: $model.settings.quickCopyPastes)
                Toggle(L("Show the item at the bottom of the screen"), isOn: $model.settings.quickCopyPreview)
                Picker(L("Lines of text:"), selection: $model.settings.quickCopyLines) {
                    ForEach(QuickCopyLines.choices, id: \.self) { n in Text("\(n)").tag(n) }
                }
                .fixedSize()
                Note(L("Each press puts the next older (or newer) item on the clipboard and shows it at the bottom of the screen (or, with that off, near the pointer); after 3 s it starts again from the newest."))
            }
            Divider()
            // M12: paste queue and sequences.
            group(L("Paste queue:"), [.collect, .showQueue])
            SettingRow(label: "") {
                Toggle(L("Paste the queue as plain text"), isOn: $model.settings.queuePlainText)
                Note(L("Collect copies the selection into the queue and keeps collecting: every copy joins it, and each ⌘V pastes the next one in order. Items can also be added from their menu or dropped on the queue."))
            }
            group(L("In sequence:"), [.pasteSequence, .resetSequence])
            SettingRow(label: "") {
                Picker(L("Start over after:"), selection: $model.settings.sequenceTimeout) {
                    ForEach(PasteSequence.timeoutChoices, id: \.self) { t in
                        Text(t == 0 ? L("Only a new copy") : t < 60 ? String(format: L("%d seconds"), t) : String(format: L("%d min"), t / 60)).tag(t)
                    }
                }
                .frame(maxWidth: 320)
                Toggle(L("Add a new line after each text"), isOn: $model.settings.sequenceNewline)
                Note(L("Each press pastes the next older item, starting from the newest. A new copy starts it over."))
            }
            group(L("Paste menu:"), [.pasteMenu])
            SettingRow(label: "") {
                Stepper(String(format: L("Lists the newest %d items"), model.settings.pasteMenuCount), value: $model.settings.pasteMenuCount, in: 3...30)
                Note(L("A plain menu at the pointer; type an item's number to paste it."))
            }
            group(L("One at a time:"), [.bezel])
            SettingRow(label: "") {
                Toggle(L("Paste when the keys are let go"), isOn: $model.settings.bezelPastesOnRelease)
                HStack {
                    Text(L("Size:"))
                    Picker("", selection: bezelSize) {
                        Text(L("Small")).tag(0)
                        Text(L("Medium")).tag(1)
                        Text(L("Large")).tag(2)
                    }
                    .labelsHidden().fixedSize()
                }
                Note(L("Shows one item at a time, large, in the middle of the screen. Press the key again (or ←/→) to step through; Return pastes, Esc closes."))
            }
            SettingRow(label: L("Extra clipboards:")) {
                DisclosureGroup(L("Clipboards 1 to 5"), isExpanded: $showSlots) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(1...ExtraClipboards.count, id: \.self) { n in
                            commandRow(.slotCopy(n))
                            commandRow(.slotPaste(n))
                        }
                    }
                    .padding(.top, 4)
                }
                Note(L("Five clipboards of your own, beside the normal one: copy into one and paste from it without changing what ⌘V pastes."))
            }
            SettingRow(label: L("⌘C twice:")) {
                Toggle(L("Add the copy to the item before it"), isOn: $model.settings.appendOnDoubleCopy)
                Picker(L("Between them:"), selection: $model.settings.appendSeparator) {
                    Text(L("New line")).tag(PasteSeparator.newline)
                    Text(L("Space")).tag(PasteSeparator.space)
                    Text(L("Tab")).tag(PasteSeparator.tab)
                    Text(L("Nothing")).tag(PasteSeparator.nothing)
                }
                .fixedSize().disabled(!model.settings.appendOnDoubleCopy)
                Note(String(format: L("Press ⌘C twice quickly to build one item out of several pieces of text. Needs the %@ permission."), PastePermission.name))
            }
            Divider()
            // M13: rules, keeping on purpose, actions on the selection.
            group(L("Rules:"), [.runRules, .runRulesPaste])
            group(L("Keep on purpose:"), [.keepClipboard, .keepSelection])
            SettingRow(label: L("Actions:")) {
                if model.settings.customActions.isEmpty { Note(L("No actions yet.")) }
                ForEach(model.settings.customActions) { a in commandRow(.action(a.id)) }
                Button(L("Rules and Actions…")) { model.openRules() }
                Note(L("An action's key runs it on the text selected in any app; “Replace” pastes the result over the selection."))
            }
            SettingRow(label: L("Filters:")) {
                if model.settings.textFilters.isEmpty { Note(L("No filters yet.")) }
                ForEach(model.settings.textFilters) { f in commandRow(.filter(f.id)) }
                Note(L("A filter's key runs it on the text selected in any app and pastes the result over the selection. Filters are made in the Tools window (Filters tab)."))
            }
            Divider()
            SettingRow(label: L("Paste by number:")) {
                DisclosureGroup(L("Items 1 to 10"), isExpanded: $showNumbers) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(1...10, id: \.self) { n in commandRow(.pasteNth(n)) }
                    }
                    .padding(.top, 4)
                }
                Toggle(L("Paste the item (off: only put it on the clipboard)"), isOn: $model.settings.nthKeysPaste)
                Note(L("Item 1 is the newest, in the popup's order."))
            }
            Divider()
            SettingRow(label: L("Collections:")) {
                if model.history.collections.isEmpty { Note(L("No collections yet.")) }
                ForEach(model.history.collections, id: \.id) { c in commandRow(.collection(c.id)) }
                Note(L("Opens the popup on the collection. Press it twice quickly to add the selected text to the collection."))
            }
            SettingRow(label: L("Items:")) {
                ForEach(itemIDs, id: \.self) { id in
                    HStack(alignment: .firstTextBaseline) {
                        commandRow(.item(id))
                        Button { model.settings.keyBindings.removeAll { $0.command == GlobalCommand.item(id).id } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless).help(L("Remove")).accessibilityLabel(L("Remove"))
                    }
                }
                Menu(L("Add Item…")) {
                    ForEach(addable, id: \.id) { item in
                        Button(RowText.make(item.displayTitle, specialSymbols: false, limit: 50)) {
                            model.settings.keyBindings.append(KeyBinding(.item(item.id), nil))
                        }
                    }
                }
                .disabled(addable.isEmpty)
                .fixedSize()
                Note(L("Pastes the item from any app. Pinned and saved items can be added here; any item from its menu: Global Shortcut…."))
            }
            Divider()
            SettingRow(label: L("Mouse:")) {
                Picker(L("Hold to open:"), selection: $model.settings.mouseHoldButton) {
                    Text(L("Off")).tag(0)
                    Text(L("Middle button")).tag(2)
                    Text(L("Back button")).tag(3)
                    Text(L("Forward button")).tag(4)
                }
                .frame(maxWidth: 320)
                delay($model.settings.mouseHoldDelay, 0.3...2.0).disabled(model.settings.mouseHoldButton == 0)
                Picker(L("Screen corner:"), selection: $model.settings.hotCorner) {
                    Text(L("Off")).tag(ScreenCorner.off)
                    Text(L("Top left")).tag(ScreenCorner.topLeft)
                    Text(L("Top right")).tag(ScreenCorner.topRight)
                    Text(L("Bottom left")).tag(ScreenCorner.bottomLeft)
                    Text(L("Bottom right")).tag(ScreenCorner.bottomRight)
                }
                .frame(maxWidth: 320)
                delay($model.settings.hotCornerDelay, 0.1...1.5).disabled(model.settings.hotCorner == .off)
                Note(L("Opens the popup when the button is held, or when the pointer rests in the corner. A corner that macOS's Hot Corners also uses does both."))
            }
            Divider()
            SettingRow(label: L("Menu bar icon:")) {
                iconPicker(L("Click:"), $model.settings.iconClick)
                iconPicker(L("⌥-click:"), $model.settings.iconOptionClick)
                iconPicker(L("Right-click:"), $model.settings.iconRightClick)
                Note(L("⌃-click always shows the menu; ⌥⇧-click skips the next copy."))
                Stepper(String(format: L("The menu lists the newest %d items"), model.settings.menuRecentCount), value: $model.settings.menuRecentCount, in: 0...20)
            }
            Divider()
            SettingRow(label: L("Turn off in:")) {
                ListBox(items: model.settings.shortcutsOffIn, selection: $selectedApp) { id in
                    HStack {
                        Text(AppIcons.name(id) ?? id)
                        Text(id).foregroundStyle(.secondary).font(.caption)
                    }
                }
                .frame(height: 80)
                HStack {
                    Button(L("Add App…")) { addApp() }
                    Button(L("Remove")) { model.settings.shortcutsOffIn.removeAll { $0 == selectedApp }; selectedApp = nil }
                        .disabled(selectedApp == nil)
                }
                Note(L("While one of these apps is in front, all of Grabwell Clipboard's global keys are off, so the app gets them (games, remote desktops)."))
            }
            Divider()
            SettingRow(label: "") {
                Button(L("Reset All Shortcuts…")) { confirmReset = true }
                    .confirmationDialog(L("Reset all global shortcuts?"), isPresented: $confirmReset) {
                        Button(L("Reset"), role: .destructive) { resetAll() }
                    } message: {
                        Text(L("The popup gets ⇧⌘C back; every other global key is removed."))
                    }
            }
        }
    }

    /// The bezel's three sizes (row 2.23).
    static let bezelSizes: [(Double, Double)] = [(400, 260), (500, 320), (680, 440)]

    private var bezelSize: Binding<Int> {
        Binding(get: {
            Self.bezelSizes.firstIndex { $0.0 == model.settings.bezelWidth } ?? 1
        }, set: { i in
            model.settings.bezelWidth = Self.bezelSizes[i].0
            model.settings.bezelHeight = Self.bezelSizes[i].1
        })
    }

    // MARK: Rows

    private func group(_ label: String, _ commands: [GlobalCommand]) -> some View {
        SettingRow(label: label) {
            ForEach(commands, id: \.self) { c in commandRow(c) }
        }
    }

    /// One command: its name, a field per key, "+" for another key, and what's wrong with any of the keys.
    @ViewBuilder func commandRow(_ cmd: GlobalCommand) -> some View {
        let rows = model.settings.keyBindings.indices.filter { model.settings.keyBindings[$0].command == cmd.id }
        let hasMain = cmd == .open || cmd == .openSnippets
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(cmd.title(model)).frame(width: 200, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                if cmd == .open { ShortcutField(shortcut: $model.settings.openShortcut, check: app.shortcutWarning) }
                if cmd == .openSnippets { ShortcutField(shortcut: $model.settings.snippetsShortcut, check: app.shortcutWarning) }
                ForEach(rows, id: \.self) { i in ShortcutField(shortcut: row(i, cmd), check: app.shortcutWarning) }
                if rows.isEmpty && !hasMain { ShortcutField(shortcut: newRow(cmd), check: app.shortcutWarning) }
                ForEach(problems(cmd), id: \.self) { p in
                    Text(p).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            // The key fields have no text baseline of their own; line the name up with the first one's middle.
            .alignmentGuide(.firstTextBaseline) { _ in 15 }
            let canAdd = (hasMain || !rows.isEmpty) && rows.allSatisfy { model.settings.keyBindings[$0].shortcut != nil }
            Button { model.settings.keyBindings.append(KeyBinding(cmd, nil)) } label: { Image(systemName: "plus.circle") }
                .buttonStyle(.borderless)
                .help(L("Add another key"))
                .accessibilityLabel(String(format: L("Add another key for %@"), cmd.title(model)))
                .opacity(canAdd ? 1 : 0).disabled(!canAdd)
        }
    }

    /// A key of the list; clearing it removes the row (an item's last row stays, waiting for a key).
    private func row(_ i: Int, _ cmd: GlobalCommand) -> Binding<Shortcut?> {
        Binding(get: {
            i < model.settings.keyBindings.count ? model.settings.keyBindings[i].shortcut : nil
        }, set: { v in
            guard i < model.settings.keyBindings.count else { return }
            if v == nil {
                let others = model.settings.keyBindings.filter { $0.command == cmd.id }.count - 1
                if case .item = cmd, others == 0 { model.settings.keyBindings[i].shortcut = nil } else { model.settings.keyBindings.remove(at: i) }
            } else {
                model.settings.keyBindings[i].shortcut = v
            }
        })
    }

    /// The empty field of a command with no key yet: recording adds a row.
    private func newRow(_ cmd: GlobalCommand) -> Binding<Shortcut?> {
        Binding(get: { nil }, set: { v in if let v { model.settings.keyBindings.append(KeyBinding(cmd, v)) } })
    }

    private func problems(_ cmd: GlobalCommand) -> [String] {
        let s = model.settings
        let keys = KeyBindings.all(s).filter { $0.command == cmd.id }.compactMap(\.shortcut)
        let clashes = KeyBindings.clashes(s), popupKeys = KeyBindings.popupKeys(s)
        var out: [String] = []
        for k in keys {
            let name = KeyLabel.refreshed(k)?.display ?? k.display
            if clashes.contains(k) { out.append(String(format: L("%@ is also set for another command; only one of them works."), name)) }
            if app.globalKeys.taken.contains(k) { out.append(String(format: L("%@ is already used by another app or macOS."), name)) }
            if popupKeys.contains(k) { out.append(String(format: L("%@ is also a key in the popup; there it does this instead."), name)) }
        }
        return out
    }

    private var itemIDs: [Int64] {
        var seen: [Int64] = []
        for b in model.settings.keyBindings {
            if case .item(let id)? = GlobalCommand(id: b.command), !seen.contains(id) { seen.append(id) }
        }
        return seen
    }

    private var addable: [ClipItem] {
        let have = Set(itemIDs)
        return Array(model.items.filter { ($0.isPinned || $0.saved) && !have.contains($0.id) }.prefix(30))
    }

    private func delay(_ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(L("After"))
            Slider(value: value, in: range, step: 0.1).frame(width: 140)
            Text(String(format: L("%.1f s"), value.wrappedValue)).monospacedDigit()
        }
    }

    private func iconPicker(_ label: String, _ value: Binding<IconAction>) -> some View {
        Picker(label, selection: value) {
            ForEach(IconAction.allCases, id: \.self) { a in Text(a.title).tag(a) }
        }
        .frame(maxWidth: 320)
    }

    private func resetAll() {
        model.settings.keyBindings = []
        model.settings.openShortcut = .defaultOpen
        model.settings.snippetsShortcut = nil
    }

    private func addApp() {
        if System.selfTest { return System.record("choose app") }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !model.settings.shortcutsOffIn.contains(id) { model.settings.shortcutsOffIn.append(id) }
        }
    }
}

extension IconAction {
    var title: String {
        switch self {
        case .popup: return L("Open the popup")
        case .menu: return L("Show the menu")
        case .historyWindow: return L("Open the history window")
        case .saved: return L("Open on Saved")
        case .snippets: return L("Open on Snippets")
        case .togglePause: return L("Pause or resume recording")
        case .ignoreNext: return L("Don't keep the next copy")
        case .settings: return L("Open Settings")
        case .nothing: return L("Nothing")
        }
    }
}

// MARK: Keyboard Shortcuts window (row 12.11)

/// Every global key, the other ways to open the popup, and the popup's own keys.
struct CheatSheetView: View {
    let model: AppModel

    var body: some View {
        let s = model.settings
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Anywhere")).font(.headline)
                let global = Self.sorted(KeyBindings.all(s))
                if global.isEmpty && s.doubleTapModifier.isEmpty && s.mouseHoldButton == 0 && s.hotCorner == .off {
                    Text(L("No global shortcuts yet. Add them in Settings › Shortcuts.")).foregroundStyle(.secondary)
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(global.indices, id: \.self) { i in
                        GridRow {
                            Text(KeyLabel.refreshed(global[i].shortcut)?.display ?? "").font(.body.monospaced())
                            Text(GlobalCommand(id: global[i].command)?.title(model) ?? "")
                        }
                    }
                    if let sym = Self.modifierSymbols[s.doubleTapModifier] {
                        GridRow { Text(sym + " " + sym).font(.body.monospaced()); Text(L("Open the popup")) }
                    }
                    if s.mouseHoldButton > 0 {
                        GridRow { Text(L("Hold the mouse button")); Text(L("Open the popup")) }
                    }
                    if s.hotCorner != .off {
                        GridRow { Text(L("Pointer in the corner")); Text(L("Open the popup")) }
                    }
                }
                Divider()
                Text(L("In the popup")).font(.headline)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(Self.popupKeys(s), id: \.0) { k in
                        GridRow { Text(k.0).font(.body.monospaced()); Text(k.1) }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 440, idealWidth: 480, minHeight: 300, idealHeight: 560)
    }

    static let modifierSymbols = ["command": "⌘", "option": "⌥", "control": "⌃", "shift": "⇧"]

    /// The Shortcuts page's order: fixed commands, then collections, then items.
    static func sorted(_ list: [KeyBinding]) -> [KeyBinding] {
        func rank(_ b: KeyBinding) -> Int {
            guard let c = GlobalCommand(id: b.command) else { return 999 }
            if let i = GlobalCommand.fixed.firstIndex(of: c) { return i }
            if case .collection = c { return 100 }
            return 200
        }
        return list.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    static func popupKeys(_ s: ClipCore.Settings) -> [(String, String)] {
        var out: [(String, String)] = [
            ("↩", L("Paste or copy the selected item")),
            ("⌘1 – ⌘9", L("Pick by position")),
            ("↑ ↓", L("Move")),
            ("⇧↑ ⇧↓", L("Mark several items")),
            ("⇥ ⇧⇥", L("Next or previous tab")),
        ]
        if let k = KeyLabel.refreshed(s.pinShortcut) { out.append((k.display, L("Pin or unpin"))) }
        if let k = KeyLabel.refreshed(s.deleteShortcut) { out.append((k.display, L("Delete"))) }
        if let k = KeyLabel.refreshed(s.previewShortcut) { out.append((k.display, L("Preview"))) }
        out += [
            ("⌥⌘P", L("Keep the popup open")),
            ("⌥⌘⌫", L("Clear the history (pins stay)")),
            ("⌘Z", L("Undo a delete, clear or edit")),
            ("⌘L", L("Search again for the last search")),
            ("⌘O", L("History window")),
            ("⌘,", L("Settings")),
            ("⌘/", L("This list")),
            ("⎋", L("Close")),
        ]
        return out
    }
}
