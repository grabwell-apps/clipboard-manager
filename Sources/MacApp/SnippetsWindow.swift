import AppKit
import ClipCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: The Snippets window (rows 17.1, 17.2, 17.4, 17.5, 17.6, 6.21)

@Observable
final class SnippetsWindowState {
    /// nil: All Snippets.
    var folder: UUID?
    var selection: Set<UUID> = []
    var search = ""
    var testResult: String?
    var editingFolder: SnippetFolder?
    var confirmDeleteAll = false
    let store: SnippetStore
    let paster: SnippetPaster
    init(store: SnippetStore, paster: SnippetPaster) { self.store = store; self.paster = paster }

    var selected: Snippet? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return store.library.snippets.first { $0.id == id }
    }

    func list(sort: SnippetSort) -> [Snippet] {
        let all = store.library.list(in: folder, sort: sort)
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.keyword.localizedCaseInsensitiveContains(q) || $0.text.localizedCaseInsensitiveContains(q) }
    }

    @discardableResult
    func newSnippet(text: String = "", name: String = "") -> UUID {
        let s = Snippet(name: name.isEmpty ? L("New Snippet") : name, text: text, folder: folder)
        store.edit { $0.snippets.append(s) }
        selection = [s.id]
        return s.id
    }

    func newFolder() {
        let f = SnippetFolder(name: L("New Folder"))
        store.edit { $0.folders.append(f) }
        folder = f.id
        editingFolder = f
    }

    func duplicate(_ ids: Set<UUID>) {
        var made: Set<UUID> = []
        store.edit(undoable: true) { lib in
            for s in lib.snippets where ids.contains(s.id) {
                var c = s; c.id = UUID(); c.name = String(format: L("%@ copy"), s.title); c.keyword = ""; c.created = Date()
                lib.snippets.append(c); made.insert(c.id)
            }
        }
        selection = made
    }

    func delete(_ ids: Set<UUID>) {
        store.edit(undoable: true) { $0.snippets.removeAll { ids.contains($0.id) } }
        selection = []
    }

    func setEnabled(_ ids: Set<UUID>, _ on: Bool) {
        store.edit(undoable: true) { lib in for i in lib.snippets.indices where ids.contains(lib.snippets[i].id) { lib.snippets[i].enabled = on } }
    }

    func move(_ ids: Set<UUID>, to folder: UUID?) {
        store.edit(undoable: true) { lib in for i in lib.snippets.indices where ids.contains(lib.snippets[i].id) { lib.snippets[i].folder = folder } }
    }

    func deleteFolder(_ f: SnippetFolder) {
        store.edit(undoable: true) { lib in
            lib.snippets.removeAll { $0.folder == f.id }
            lib.folders.removeAll { $0.id == f.id }
        }
        if folder == f.id { folder = nil }
    }
}

struct SnippetsView: View {
    @Bindable var state: SnippetsWindowState
    @Bindable var model: AppModel

    var store: SnippetStore { state.store }

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 260)
        } content: {
            list.navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 400)
        } detail: {
            if let s = state.selected { SnippetEditor(state: state, id: s.id) }
            else if state.selection.count > 1 { multiPanel }
            else { emptyPanel }
        }
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { statusBar }
        .frame(minWidth: 780, idealWidth: 920, minHeight: 460, idealHeight: 580)
        .sheet(item: $state.editingFolder) { f in FolderEditor(state: state, folder: f) }
        .confirmationDialog(L("Delete every snippet and folder?"), isPresented: $state.confirmDeleteAll) {
            Button(L("Delete All"), role: .destructive) {
                store.edit(undoable: true) { $0 = SnippetLibrary() }
                state.selection = []; state.folder = nil
            }
        } message: { Text(L("Undo (⌘Z) brings them back while the window is open; a backup is made first.")) }
    }

    // MARK: Sidebar

    var sidebar: some View {
        let _ = store.version
        return List(selection: Binding<UUID??>(get: { .some(state.folder) },
                                               set: { state.folder = $0 ?? nil; state.selection = [] })) {
            Label(String(format: L("All Snippets (%d)"), store.library.snippets.count), systemImage: "text.quote")
                .tag(UUID?.none)
            Section(L("Folders")) {
                ForEach(store.library.folders) { f in
                    let count = store.library.snippets.filter { $0.folder == f.id }.count
                    HStack {
                        Label(f.name, systemImage: f.enabled ? "folder" : "folder.badge.minus")
                        Spacer()
                        if !f.prefix.isEmpty || !f.suffix.isEmpty { Text(f.prefix + "…" + f.suffix).font(.caption.monospaced()).foregroundStyle(.secondary) }
                        Text("\(count)").foregroundStyle(.secondary).font(.caption)
                    }
                    .foregroundStyle(f.enabled ? .primary : .secondary)
                    .tag(Optional(f.id))
                    .contextMenu { folderMenu(f) }
                    .dropDestination(for: String.self) { ids, _ in
                        let set = Set(ids.compactMap(UUID.init(uuidString:)))
                        state.move(set, to: f.id); return !set.isEmpty
                    }
                }
            }
        }
    }

    @ViewBuilder func folderMenu(_ f: SnippetFolder) -> some View {
        Button(L("Edit Folder…")) { state.editingFolder = f }
        Button(f.enabled ? L("Turn Off (Keep Snippets)") : L("Turn On")) {
            store.edit(undoable: true) { lib in if let i = lib.folders.firstIndex(where: { $0.id == f.id }) { lib.folders[i].enabled.toggle() } }
        }
        Divider()
        Button(L("Delete Folder…")) {
            let n = store.library.snippets.filter { $0.folder == f.id }.count
            if n == 0 || System.ask(String(format: L("Delete the folder “%@” and its %d snippets?"), f.name, n),
                                    info: L("Undo (⌘Z) brings them back while the window is open."),
                                    buttons: [L("Delete"), L("Cancel")]) == 0 {
                state.deleteFolder(f)
            }
        }
    }

    // MARK: List

    var list: some View {
        let _ = store.version
        let items = state.list(sort: model.settings.snippetSort)
        return List(selection: $state.selection) {
            ForEach(items) { s in
                let active = store.library.isActive(s)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(s.title).lineLimit(1)
                        Spacer()
                        let kw = store.library.fullKeyword(s)
                        if !kw.isEmpty { Text(kw).font(.caption.monospaced()).padding(.horizontal, 4).background(.quaternary, in: .rect(cornerRadius: 3)) }
                    }
                    Text(s.text.replacingOccurrences(of: "\n", with: " ⏎ ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .foregroundStyle(active ? .primary : .secondary)
                .tag(s.id)
                .draggable(s.id.uuidString)
                .contextMenu { rowMenu(state.selection.contains(s.id) ? state.selection : [s.id]) }
            }
        }
        .searchable(text: $state.search, placement: .sidebar, prompt: L("Search snippets"))
        .overlay {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Text(state.search.isEmpty ? L("No snippets yet") : L("No snippets match.")).foregroundStyle(.secondary)
                    if state.search.isEmpty { Button(L("New Snippet")) { state.newSnippet() } }
                }
            }
        }
        .onDeleteCommand { if !state.selection.isEmpty { askDelete(state.selection) } }
    }

    @ViewBuilder func rowMenu(_ ids: Set<UUID>) -> some View {
        Button(L("Copy")) { if let s = store.library.snippets.first(where: { ids.contains($0.id) }) { state.paster.use(s, paste: false) } }
        Button(L("Duplicate")) { state.duplicate(ids) }
        Menu(L("Move To")) {
            Button(L("No Folder")) { state.move(ids, to: nil) }
            ForEach(store.library.folders) { f in Button(f.name) { state.move(ids, to: f.id) } }
        }
        Button(L("Turn On")) { state.setEnabled(ids, true) }
        Button(L("Turn Off (Keep Snippet)")) { state.setEnabled(ids, false) }
        Divider()
        Button(L("Delete…")) { askDelete(ids) }
    }

    func askDelete(_ ids: Set<UUID>) {
        let msg = ids.count == 1 ? L("Delete this snippet?") : String(format: L("Delete %d snippets?"), ids.count)
        if System.ask(msg, info: L("Undo (⌘Z) brings it back while the window is open."), buttons: [L("Delete"), L("Cancel")]) == 0 {
            state.delete(ids)
        }
    }

    // MARK: Panels

    var multiPanel: some View {
        VStack(spacing: 12) {
            Text(String(format: L("%d snippets selected"), state.selection.count)).font(.headline)
            HStack {
                Button(L("Turn On")) { state.setEnabled(state.selection, true) }
                Button(L("Turn Off")) { state.setEnabled(state.selection, false) }
                Button(L("Duplicate")) { state.duplicate(state.selection) }
                Button(L("Delete…")) { askDelete(state.selection) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var emptyPanel: some View {
        VStack(spacing: 10) {
            Image(systemName: "text.quote").font(.largeTitle).foregroundStyle(.secondary)
            Text(L("Snippets are texts you use again and again. Paste one from the popup's Snippets tab, or type its keyword in any app."))
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 380)
            HStack {
                Button(L("New Snippet")) { state.newSnippet() }
                Button(L("Import…")) { importFile() }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var statusBar: some View {
        HStack(spacing: 8) {
            if let n = store.notice { Text(n).font(.caption).lineLimit(2) }
            Spacer()
            Text(store.fileURL.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Button(L("Show in Finder")) {
                if System.selfTest { System.record("reveal snippets"); return }
                NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
            }.buttonStyle(.link).font(.caption)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button { state.newSnippet() } label: { Label(L("New Snippet"), systemImage: "plus") }
                .keyboardShortcut("n").help(L("New snippet (⌘N)"))
            Button { state.newFolder() } label: { Label(L("New Folder"), systemImage: "folder.badge.plus") }
                .help(L("New folder"))
            Button { store.undo() } label: { Label(L("Undo"), systemImage: "arrow.uturn.backward") }
                .keyboardShortcut("z").disabled(!store.canUndo).help(L("Undo the last delete, move, import or restore (⌘Z)"))
            Picker(L("Sort by:"), selection: $model.settings.snippetSort) {
                Text(L("Name")).tag(SnippetSort.name)
                Text(L("Date Created")).tag(SnippetSort.created)
            }
            .pickerStyle(.menu).help(L("Sort by:"))
            Menu {
                Button(L("Import…")) { importFile() }
                Menu(L("Export")) {
                    Button(L("Snippets File (JSON)…")) { export(json: true) }
                    Button(L("macOS Text Replacements (.plist)…")) { export(json: false) }
                }
                Divider()
                Button(L("Back Up Now")) {
                    store.notice = store.backupNow() != nil ? L("Backed up.") : L("Nothing to back up.")
                }
                Menu(L("Restore from Backup")) {
                    let list = store.backups()
                    if list.isEmpty { Text(L("No backups yet")) }
                    ForEach(list.prefix(20)) { b in
                        Button(DateFormatter.localizedString(from: b.date, dateStyle: .medium, timeStyle: .short)) { store.restore(b) }
                    }
                }
                Divider()
                Button(L("Delete All Snippets…")) { store.backupNow(); state.confirmDeleteAll = true }
            } label: { Label(L("More"), systemImage: "ellipsis.circle") }
        }
    }

    func importFile() {
        if System.selfTest { return System.record("choose snippets file") }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.message = L("Choose snippets to import: a Grabwell or JSON file, macOS Text Replacements (.plist), Clipy (.xml), Alfred (.alfredsnippets) or Espanso (.yml).")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { store.importFile(url) }
    }

    func export(json: Bool) {
        if System.selfTest { return System.record("export snippets") }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = json ? "Grabwell Snippets.json" : "Text Replacements.plist"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = json ? store.library.encoded() : SnippetImport.textReplacementsExport(store.library)
        do { try data.write(to: url, options: .atomic); store.notice = String(format: L("Exported to %@."), url.lastPathComponent) }
        catch { store.notice = error.localizedDescription }
    }
}

// MARK: Editing one snippet

struct SnippetEditor: View {
    @Bindable var state: SnippetsWindowState
    let id: UUID

    var store: SnippetStore { state.store }
    var snippet: Snippet { store.library.snippets.first { $0.id == id } ?? Snippet(name: "", text: "") }

    func binding<T>(_ kp: WritableKeyPath<Snippet, T>) -> Binding<T> {
        Binding(get: { snippet[keyPath: kp] }, set: { v in
            store.edit { lib in if let i = lib.snippets.firstIndex(where: { $0.id == id }) { lib.snippets[i][keyPath: kp] = v } }
        })
    }

    var body: some View {
        let _ = store.version
        let s = snippet
        GeometryReader { geo in
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        Text(L("Name:")).gridColumnAlignment(.trailing)
                        TextField("", text: binding(\.name))
                    }
                    GridRow {
                        Text(L("Keyword:"))
                        VStack(alignment: .leading, spacing: 4) {
                            TextField(L("e.g. ;sig"), text: binding(\.keyword)).font(.body.monospaced())
                            keywordNote(s)
                        }
                    }
                    GridRow {
                        Text(L("Folder:"))
                        Picker("", selection: binding(\.folder)) {
                            Text(L("No Folder")).tag(UUID?.none)
                            ForEach(store.library.folders) { f in Text(f.name).tag(Optional(f.id)) }
                        }
                        .labelsHidden().frame(maxWidth: 240)
                    }
                    GridRow {
                        Text("")
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle(L("Use this snippet (off keeps it, greyed, out of the popup and expansion)"), isOn: binding(\.enabled))
                            Toggle(L("Paste the text exactly as written (no placeholders)"), isOn: binding(\.ignorePlaceholders))
                        }
                    }
                }
                HStack {
                    Text(L("Text")).font(.headline)
                    Spacer()
                    PlaceholderMenu { token in binding(\.text).wrappedValue += token }
                        .disabled(s.ignorePlaceholders)
                }
                TextEditor(text: binding(\.text))
                    .font(.body.monospaced())
                    // Grows with the window; below that the whole editor scrolls (layout rule).
                    .frame(height: max(160, geo.size.height - 330))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                let problems = s.ignorePlaceholders ? [] : Placeholders.problems(s.text)
                if !problems.isEmpty {
                    Text(String(format: L("Not understood, pasted as typed: %@"), problems.joined(separator: ", ")))
                        .font(.caption).foregroundStyle(.red)
                }
                HStack {
                    Button(L("Test")) {
                        let asks = Placeholders.asks(s.text)
                        let answers = Dictionary(uniqueKeysWithValues: asks.map { ($0.label, "‹\($0.label)›") })
                        state.testResult = state.paster.fill(s, answers: answers).text
                    }
                    .help(L("Shows the text as it would be pasted now; asked-for values show as ‹Label›"))
                    Button(L("Copy")) { state.paster.use(s, paste: false) }
                    Text(String(format: L("%d characters"), s.text.count)).font(.caption).foregroundStyle(.secondary)
                }
                if let r = state.testResult {
                    GroupBox(L("Test result")) {
                        Text(r).font(.body.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(16)
        }
        }
        .onChange(of: id) { state.testResult = nil }
    }

    @ViewBuilder func keywordNote(_ s: Snippet) -> some View {
        let full = store.library.fullKeyword(s)
        if !full.isEmpty {
            let clashes = store.library.keywordClashes(for: s)
            if let same = clashes.first(where: \.sameKeyword) {
                Text(String(format: L("“%@” already uses this keyword; only one of them will expand."), same.other.title))
                    .font(.caption).foregroundStyle(.orange)
            } else if let pre = clashes.first {
                Text(String(format: L("This keyword and the one of “%@” start the same way; the shorter one wins when expanding immediately."), pre.other.title))
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Text(String(format: L("Type %@ in any app to paste it."), full)).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(L("Without a keyword, paste it from the popup's Snippets tab.")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The placeholders, with a one-line description each, to insert at the end of the text.
struct PlaceholderMenu: View {
    let insert: (String) -> Void
    static let entries: [(token: String, what: String)] = [
        ("{clipboard}", "What's on the clipboard"),
        ("{clipboard 2}", "The second newest history item"),
        ("{date}", "Today's date"),
        ("{time}", "The time now"),
        ("{date +1d EEEE d MMMM}", "Tomorrow, written out (offset and format)"),
        ("{cursor}", "Where the cursor goes after pasting"),
        ("{selection}", "The text selected in the app in front"),
        ("{ask Name}", "Ask for a value before pasting"),
        ("{ask Size: Small, Medium, Large}", "Ask to pick one of several"),
        ("{snippet Name}", "Another snippet"),
        ("{random 1-100}", "A random number"),
        ("{random red, green, blue}", "A random word from a list"),
        ("{uuid}", "A unique identifier"),
        ("{env HOME}", "A system setting (environment variable)"),
        ("{clipboard | upper}", "Any value in capitals (also lower, title, trim, reverse, ascii, alnum, url, json)"),
        ("{# note}", "A comment, never pasted"),
    ]
    var body: some View {
        Menu(L("Insert Placeholder")) {
            ForEach(Self.entries, id: \.token) { e in
                Button("\(e.token)   \(L(e.what))") { insert(e.token) }
            }
        }
        .fixedSize()
    }
}

struct FolderEditor: View {
    @Bindable var state: SnippetsWindowState
    @State var folder: SnippetFolder
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Folder")).font(.headline)
            Form {
                TextField(L("Name:"), text: $folder.name)
                TextField(L("Keyword prefix:"), text: $folder.prefix).font(.body.monospaced())
                TextField(L("Keyword suffix:"), text: $folder.suffix).font(.body.monospaced())
                Toggle(L("Turned on"), isOn: $folder.enabled)
            }
            Note(L("The prefix and suffix go around every keyword in this folder: with prefix “;”, the keyword “sig” is typed “;sig”."))
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save")) {
                    let f = folder
                    state.store.edit(undoable: true) { lib in if let i = lib.folders.firstIndex(where: { $0.id == f.id }) { lib.folders[i] = f } }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

// MARK: Settings › Snippets

struct SnippetsPane: View {
    @Bindable var model: AppModel
    let app: AppController
    @State private var selectedApp: String?

    var store: SnippetStore { app.snippetStore }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingRow(label: L("Snippets:")) {
                HStack {
                    Button(L("Open Snippets…")) { app.showSnippets(nil) }
                    Text(String(format: L("%d snippets"), store.library.snippets.count)).foregroundStyle(.secondary)
                }
                Toggle(L("Show snippets in the popup's search too"), isOn: $model.settings.snippetsInSearch)
            }
            SettingRow(label: L("Open the Snippets tab:")) {
                ShortcutField(shortcut: $model.settings.snippetsShortcut) { app.shortcutWarning($0) }
                Note(L("Opens the popup on its Snippets tab from any app."))
            }
            Divider()
            SettingRow(label: L("Text expansion:")) {
                Toggle(L("Replace a snippet's keyword as you type it in any app"), isOn: $model.settings.expansionEnabled)
                if model.settings.expansionEnabled && !System.accessibilityGranted {
                    HStack {
                        Text(L("Needs Accessibility permission.")).foregroundStyle(.orange)
                        Button(L("Allow…")) { System.requestAccessibility(); System.open(.accessibility) }
                    }
                }
                if let who = store.secureInputApp, model.settings.expansionEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: L("%@ has turned on secure input, which hides typing from other apps, so keywords can't expand. It happens in password fields and some terminals; quitting or relaunching that app ends it."), who))
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Picker(L("Expand:"), selection: $model.settings.expansionMode) {
                    Text(L("Right after the keyword")).tag(ExpansionMode.immediately)
                    Text(L("After a space, return or punctuation")).tag(ExpansionMode.afterDelimiter)
                }
                .frame(maxWidth: 380)
                Toggle(L("Keep the space or punctuation that ended the keyword"), isOn: $model.settings.keepDelimiter)
                    .disabled(model.settings.expansionMode != .afterDelimiter)
                Toggle(L("Also expand right after letters or digits"), isOn: $model.settings.expandInsideWords)
                Toggle(L("Play a sound on each expansion"), isOn: $model.settings.expansionSound)
                Picker(L("Typing speed:"), selection: $model.settings.expansionSpeed) {
                    Text(L("Fast")).tag(0)
                    Text(L("Normal")).tag(1)
                    Text(L("Slow (for apps that miss keystrokes)")).tag(2)
                }
                .frame(maxWidth: 380)
            }
            SettingRow(label: L("Never expand in:")) {
                ListBox(items: model.settings.expansionExcludedApps, selection: $selectedApp) { id in
                    HStack {
                        Text(AppIcons.name(id) ?? id)
                        Text(id).foregroundStyle(.secondary).font(.caption)
                    }
                }
                .frame(height: 90)
                HStack {
                    Button(L("Add App…")) { addApp() }
                    Button(L("Remove")) { model.settings.expansionExcludedApps.removeAll { $0 == selectedApp }; selectedApp = nil }
                        .disabled(selectedApp == nil)
                }
            }
            Divider()
            SettingRow(label: L("After pasting:")) {
                Toggle(L("Put back what was on the clipboard before, after a snippet"), isOn: $model.settings.restoreAfterSnippet)
                Toggle(L("Do the same after pasting a history item"), isOn: $model.settings.restoreAfterPick)
                HStack {
                    Text(L("Wait"))
                    Slider(value: $model.settings.restoreDelay, in: 0.1...0.9, step: 0.1).frame(width: 140)
                    Text(String(format: L("%.1f s"), model.settings.restoreDelay)).monospacedDigit()
                }
                .disabled(!model.settings.restoreAfterSnippet && !model.settings.restoreAfterPick)
                Note(L("Putting it back doesn't add anything to the history. If something else is copied meanwhile, it's left alone."))
            }
            Divider()
            SettingRow(label: L("Snippets file:")) {
                Text(store.fileURL.path).font(.caption).textSelection(.enabled).lineLimit(2)
                HStack {
                    Button(L("Move to Folder…")) { chooseFolder() }
                    if !model.settings.snippetsFolder.isEmpty { Button(L("Use the App's Folder")) { store.useAppFolder() } }
                    Button(L("Show in Finder")) {
                        if System.selfTest { System.record("reveal snippets"); return }
                        NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
                    }
                }
                Toggle(L("Reload when the file changes (e.g. edited on another Mac)"), isOn: $model.settings.watchSnippetsFile)
                Note(L("Put it in a shared folder (iCloud Drive, Dropbox …) to use the same snippets on several Macs. The file isn't encrypted, so don't keep passwords in snippets."))
            }
            SettingRow(label: L("Backups:")) {
                HStack {
                    Text(L("Every"))
                    Stepper(value: $model.settings.snippetBackupDays, in: 0...90) { Text("\(model.settings.snippetBackupDays)").monospacedDigit() }
                    Text(L("days (0 = off)"))
                }
                HStack {
                    Text(L("Keep the newest"))
                    Stepper(value: $model.settings.snippetBackupsKept, in: 1...100) { Text("\(model.settings.snippetBackupsKept)").monospacedDigit() }
                }
                Note(L("Restore one from the Snippets window's More menu; the current snippets are backed up first."))
            }
        }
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
            if let id = Bundle(url: url)?.bundleIdentifier, !model.settings.expansionExcludedApps.contains(id) { model.settings.expansionExcludedApps.append(id) }
        }
    }

    private func chooseFolder() {
        if System.selfTest { return System.record("choose snippets folder") }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.message = L("Choose the folder for the snippets file, for example one in iCloud Drive or Dropbox.")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let there = url.appendingPathComponent("Grabwell Snippets.json")
        var useExisting = false
        if FileManager.default.fileExists(atPath: there.path) {
            let c = System.ask(L("That folder already has a snippets file."),
                               info: L("Use the snippets in it (yours are backed up first), or replace them with yours?"),
                               buttons: [L("Use Those"), L("Replace with Mine"), L("Cancel")])
            if c == 2 { return }
            useExisting = c == 0
        }
        store.move(to: url, useExisting: useExisting)
    }
}
