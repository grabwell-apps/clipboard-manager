import AppKit
import ClipCore
import SwiftUI

// MARK: M14: stored formats, pasting one format, items as files, and the storage window (rows 3.24, 3.25, 7.18, 16.10)

extension AppPaths {
    /// Items copied or pasted as files are written here (one folder each) and removed after a while (row 3.25).
    static var sharedFiles: URL { supportDirectory.appendingPathComponent("Shared Files", isDirectory: true) }
}

extension AppModel {
    /// Writes the item to a file of its own, named from its first line, and returns the file.
    func writeAsFile(_ item: ClipItem) -> URL? {
        let full = history.complete(item)
        guard let data = Formats.fileData(for: full) else { return nil }
        let folder = AppPaths.sharedFiles.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(Formats.fileName(for: full))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url)
            return url
        } catch {
            report(error)
            return nil
        }
    }

    /// Removes files made by Copy as File that are older than the setting allows. Returns how many folders went.
    @discardableResult
    func cleanSharedFiles(now: Date? = nil) -> Int {
        let fm = FileManager.default
        let limit = (now ?? clock()).addingTimeInterval(-Double(max(1, settings.fileCopyHours)) * 3600)
        guard let folders = try? fm.contentsOfDirectory(at: AppPaths.sharedFiles, includingPropertiesForKeys: [.creationDateKey]) else { return 0 }
        var n = 0
        for f in folders {
            let made = (try? f.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            if made < limit, (try? fm.removeItem(at: f)) != nil { n += 1 }
        }
        return n
    }

    /// The item as it would go on the clipboard with only one of its formats.
    func onlyFormat(_ item: ClipItem, _ type: String) -> [ClipContent] {
        history.complete(item).contents.filter { $0.type == type }
    }
}

extension AppController {
    func setUpFormats() {
        model.pasteFormat = { [weak self] item, type, asSource in self?.pasteFormat(item, type, asSource: asSource) }
        model.fileAction = { [weak self] item, paste in self?.itemAsFile(item, paste: paste) }
        model.openFormats = { [weak self] item in self?.showFormats(item) }
        model.openStorage = { [weak self] in self?.showStorage() }
        model.cleanSharedFiles()
        sharedFilesTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.model.cleanSharedFiles() }
        }
    }

    /// Pastes the item with one format only (row 3.24); with `asSource`, the format's source (HTML or RTF code) as plain text.
    func pasteFormat(_ item: ClipItem, _ type: String, asSource: Bool) {
        let contents = model.onlyFormat(item, type)
        guard let first = contents.first else { return }
        let put: () -> Void = { [weak self] in
            guard let self else { return }
            if asSource, let text = Formats.source(first) {
                self.model.clipboard.write(text: text)
            } else {
                self.model.clipboard.write(ClipItem(contents: contents))
            }
            System.record("paste as \(asSource ? "source of " : "")\(type)")
            System.pressPaste()
        }
        if NSApp.isActive { backToPreviousApp(then: put) } else { put() }
    }

    /// Row 3.25: the item as a file on the clipboard (Copy as File), or pasted as one.
    func itemAsFile(_ item: ClipItem, paste: Bool) {
        guard let url = model.writeAsFile(item) else { return Hint.show(L("The file couldn't be made.")) }
        let put: () -> Void = { [weak self] in
            guard let self else { return }
            self.model.clipboard.write(ClipItem(contents: [ClipContent(type: ClipType.fileURL, data: Data(url.absoluteString.utf8))]))
            System.record((paste ? "paste file " : "copy file ") + url.lastPathComponent)
            if paste { System.pressPaste() } else { Hint.show(L("Copied as a file")) }
        }
        if paste, NSApp.isActive { backToPreviousApp(then: put) } else { put() }
    }

    func showFormats(_ item: ClipItem) {
        model.afterAuth(for: [item], L("look at a secret from your clipboard history")) { [weak self] in
            guard let self else { return }
            self.formatsState.show(item)
            let w = self.window("formats", title: L("Formats"), content: FormatsView(state: self.formatsState))
            w.contentMinSize = NSSize(width: 560, height: 360)
            self.present(w)
        }
    }

    func showStorage() {
        storageState.reload()
        let w = window("storage", title: L("Storage"), content: StorageView(state: storageState))
        w.contentMinSize = NSSize(width: 640, height: 380)
        present(w)
    }
}

// MARK: Formats of one item (row 7.18)

@Observable
final class FormatsState {
    enum Mode: String, CaseIterable { case text, hex, picture }
    var item: ClipItem?
    var type: String?
    var mode: Mode = .text
    @ObservationIgnored let model: AppModel

    init(model: AppModel) { self.model = model }

    func show(_ item: ClipItem) {
        self.item = model.history.complete(item)
        type = self.item?.contents.first?.type
        pickMode()
    }

    var contents: [ClipContent] { item?.contents ?? [] }
    var current: ClipContent? { contents.first { $0.type == type } }

    func pickMode() {
        guard let t = type else { return }
        mode = Formats.isPicture(t) ? .picture : Formats.isText(t) ? .text : .hex
    }

    /// Removes the chosen format from the item (the last one stays).
    func removeCurrent() {
        guard let item, let type, contents.count > 1 else { return }
        model.rememberEditing(item.id)
        if let new = try? model.history.removeFormat(type, from: item.id) {
            self.item = new
            self.type = new.contents.first?.type
            pickMode()
            model.refresh()
        }
    }

    var shownText: String {
        guard let c = current else { return "" }
        switch mode {
        case .hex: return Formats.hexDump(c.data)
        default: return Formats.source(c).map { String($0.prefix(100_000)) } ?? L("This format isn't text; show it as hex.")
        }
    }
}

struct FormatsView: View {
    @Bindable var state: FormatsState

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            List(selection: Binding(get: { state.type }, set: { state.type = $0; state.pickMode() })) {
                ForEach(state.contents, id: \.type) { c in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L(Formats.name(c.type))).lineLimit(1)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(c.data.count), countStyle: .file) + " · " + c.type)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    .tag(c.type)
                }
            }
            .frame(width: 210)
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: $state.mode) {
                    Text(L("Text")).tag(FormatsState.Mode.text)
                    Text(L("Hex")).tag(FormatsState.Mode.hex)
                    Text(L("Picture")).tag(FormatsState.Mode.picture)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Group {
                    if state.mode == .picture, let d = state.current?.data, let img = NSImage(data: d) {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if state.mode == .picture {
                        Text(L("This format isn't a picture.")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView([.vertical, .horizontal]) {
                            Text(state.shownText).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                .fixedSize(horizontal: state.mode == .hex, vertical: false)
                                .frame(maxWidth: .infinity, alignment: .topLeading).padding(6)
                        }
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
                .border(Color.secondary.opacity(0.3))
                HStack {
                    Button(L("Remove This Format"), role: .destructive) { state.removeCurrent() }
                        .disabled(state.contents.count < 2)
                        .help(L("The item keeps its other formats. Undo puts it back."))
                    Spacer()
                    if let item = state.item, let t = state.type {
                        Button(L("Copy This Format Only")) {
                            state.model.clipboard.write(ClipItem(contents: state.model.onlyFormat(item, t)))
                            Hint.show(L("Copied"))
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(minWidth: 560, idealWidth: 680, maxWidth: .infinity, minHeight: 360, idealHeight: 440, maxHeight: .infinity)
    }
}

// MARK: Storage (row 16.10)

@Observable
final class StorageState {
    var rows: [StorageRow] = []
    var format = ""
    var selection: Set<Int64> = []
    @ObservationIgnored let model: AppModel

    init(model: AppModel) { self.model = model }

    func reload() {
        rows = model.history.storageRows()
        selection = selection.intersection(rows.map(\.id))
    }

    var shown: [StorageRow] { format.isEmpty ? rows : rows.filter { $0.formats.contains(format) } }

    /// Formats present, the ones using most space first.
    var formats: [(type: String, bytes: Int)] {
        var sizes: [String: Int] = [:]
        let types = (try? model.history.store.contentTypes()) ?? [:]
        for list in types.values { for t in list { sizes[t.type, default: 0] += t.bytes } }
        return sizes.map { ($0.key, $0.value) }.sorted { ($0.bytes, $0.type) > ($1.bytes, $1.type) }
    }

    var total: Int { rows.reduce(0) { $0 + $1.bytes } }

    func delete() {
        let ids = Array(selection)
        guard !ids.isEmpty else { return }
        let kept = rows.filter { selection.contains($0.id) && $0.kept }.count
        if kept > 0, System.ask(String(format: L("%d of these items are pinned or saved. Delete them anyway?"), kept), info: L("Undo (⌘Z) brings them back."), buttons: [L("Delete"), L("Cancel")]) != 0 { return }
        model.delete(ids)
        selection = []
        reload()
    }

    /// Removes the chosen format from every shown item that has another one (e.g. the TIFF copy of pictures that also have a PNG).
    @discardableResult
    func removeFormatFromShown() -> Int {
        guard !format.isEmpty else { return 0 }
        let targets = shown.filter { $0.formats.count > 1 }
        guard !targets.isEmpty else { return 0 }
        if System.ask(String(format: L("Remove “%@” from %d items? Their other formats stay."), L(Formats.name(format)), targets.count), buttons: [L("Remove"), L("Cancel")]) != 0 { return 0 }
        var n = 0
        for r in targets where (try? model.history.removeFormat(format, from: r.id)) != nil { n += 1 }
        model.refresh()
        reload()
        return n
    }
}

struct StorageView: View {
    @Bindable var state: StorageState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker(L("Format:"), selection: $state.format) {
                    Text(L("All formats")).tag("")
                    ForEach(state.formats, id: \.type) { f in
                        Text(L(Formats.name(f.type)) + " (" + ByteCountFormatter.string(fromByteCount: Int64(f.bytes), countStyle: .file) + ")").tag(f.type)
                    }
                }
                .fixedSize()
                Spacer()
                Button { state.reload() } label: { Image(systemName: "arrow.clockwise") }.help(L("Refresh"))
            }
            Table(state.shown, selection: $state.selection) {
                TableColumn(L("Item")) { r in
                    HStack(spacing: 4) {
                        if r.kept { Image(systemName: "pin.fill").foregroundStyle(.secondary).font(.caption) }
                        Text(RowText.make(r.title, specialSymbols: false, limit: 120)).lineLimit(1)
                    }
                }
                .width(min: 160, ideal: 280)
                TableColumn(L("Size")) { r in Text(ByteCountFormatter.string(fromByteCount: Int64(r.bytes), countStyle: .file)).monospacedDigit() }
                    .width(min: 60, ideal: 80, max: 110)
                TableColumn(L("Formats")) { r in Text(r.formats.map { L(Formats.name($0)) }.joined(separator: ", ")).lineLimit(1).foregroundStyle(.secondary) }
                    .width(min: 90, ideal: 150)
                TableColumn(L("Last Copied")) { r in Text(r.lastCopiedAt.formatted(date: .numeric, time: .omitted)).foregroundStyle(.secondary) }
                    .width(min: 70, ideal: 100, max: 140)
            }
            .contextMenu(forSelectionType: Int64.self) { ids in
                if ids.count == 1, let id = ids.first, let item = state.model.history.item(id) {
                    Button(L("Formats…")) { state.model.openFormats(item) }
                }
                Button(L("Delete"), role: .destructive) { state.selection = ids; state.delete() }
            }
            HStack {
                let shownBytes = state.shown.reduce(0) { $0 + $1.bytes }
                Text(String(format: L("%d items, %@ in all"), state.rows.count, ByteCountFormatter.string(fromByteCount: Int64(state.total), countStyle: .file))
                     + (state.format.isEmpty ? "" : " · " + String(format: L("shown: %d, %@"), state.shown.count, ByteCountFormatter.string(fromByteCount: Int64(shownBytes), countStyle: .file))))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if !state.format.isEmpty {
                    Button(L("Remove This Format…")) { state.removeFormatFromShown() }
                        .help(L("Takes the format out of the shown items that have another one; nothing is deleted."))
                }
                Button(L("Delete"), role: .destructive) { state.delete() }.disabled(state.selection.isEmpty)
            }
        }
        .padding(14)
        .frame(minWidth: 640, idealWidth: 760, maxWidth: .infinity, minHeight: 380, idealHeight: 480, maxHeight: .infinity)
    }
}
