import AppKit
import ClipCore
import SwiftUI

// MARK: M16: organising (rows 6.12, 6.13, 6.14, 6.16, 6.17, 6.19, 6.20, 6.22, 10.20)

extension AppModel {
    /// Collections an item can be put in by hand (smart ones fill themselves), in tree order.
    var fileableCollections: [ClipCollection] { history.collectionTree().map(\.collection).filter { !$0.isSmart } }

    /// Row 6.20.
    @discardableResult
    func duplicate(_ item: ClipItem) -> ClipItem? {
        do {
            let copy = try history.duplicate(item.id, now: clock())
            refresh()
            return copy
        } catch { report(error); return nil }
    }

    /// Row 6.22: the collection to open on for the app in front, if one names it.
    func collection(forApp app: String?) -> ClipCollection? {
        guard let app, !app.isEmpty else { return nil }
        return history.collectionTree().map(\.collection).first { $0.apps.contains(app) }
    }

    /// Row 6.19: contents pasted or dropped into the history window become a new item, in `collection` if given.
    @discardableResult
    func addContents(_ contents: [ClipContent], into collection: Int64?) -> ClipItem? {
        guard !contents.isEmpty, var item = capture(contents, application: nil, forced: true) else { return nil }
        if let collection, history.collection(collection)?.isSmart == false {
            item.collections.insert(collection)
            try? history.update(item)
        }
        refresh()
        return item
    }

    // Row 10.20: profiles.

    var profileName: String { settings.activeProfile.isEmpty ? L("Default") : settings.activeProfile }

    /// Switches to another history: the app starts again on it.
    func switchProfile(to name: String) {
        guard name != settings.activeProfile else { return }
        settings.activeProfile = name
        System.relaunch()
    }

    func addProfile(_ raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !settings.profiles.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }),
              Profiles.fileName(for: name) != Profiles.fileName(for: "") else { return false }
        settings.profiles.append(name)
        return true
    }

    /// Removes a profile that isn't in use, with its history file.
    func deleteProfile(_ name: String) {
        guard name != settings.activeProfile, settings.profiles.contains(name) else { return }
        guard System.ask(String(format: L("Delete the profile “%@” and its history?"), name), info: L("This can't be undone."),
                         buttons: [L("Delete"), L("Cancel")]) == 0 else { return }
        settings.profiles.removeAll { $0 == name }
        let file = AppPaths.supportDirectory.appendingPathComponent(Profiles.fileName(for: name))
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
    }
}

extension System {
    /// Starts the app again (after a profile switch). The self-test records it.
    static func relaunch() {
        if selfTest { return record("relaunch") }
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.7; /usr/bin/open -n \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }
}

extension HistoryWindowState {
    /// The collection shown, when it keeps the user's own order (or can start to).
    var reorderable: ClipCollection? {
        guard case .collection(let id) = place, query.isEmpty, let c = model.history.collection(id), c.manualOrder != nil else { return nil }
        return c
    }

    /// Dragging rows in a collection: from then on it keeps that order.
    func moveRows(_ rows: [SearchResult], from: IndexSet, to: Int) {
        guard case .collection(let id) = place, let f = from.first, rows.indices.contains(f) else { return }
        try? model.history.moveMember(rows[f].item.id, in: id, to: to > f ? to - 1 : to)
        model.refresh()
    }

    func pasteIn() { addContents(model.clipboard.read()) }

    func addContents(_ contents: [ClipContent]) {
        var collection: Int64?
        if case .collection(let id) = place { collection = id }
        if let item = model.addContents(contents, into: collection) { selection = [item.id]; scrollTarget = item.id }
    }
}

enum TagStyle {
    static func color(_ tag: String, _ model: AppModel) -> Color? { model.settings.tagColors[tag].map { Color(hex: $0) } }
}

/// The extra fields of the collection sheet: where it sits, smart search, limits, apps, order.
struct CollectionOptions: View {
    let model: AppModel
    @Binding var collection: ClipCollection

    var body: some View {
        let blocked = collection.id == 0 ? Set<Int64>() : model.history.descendants(of: collection.id)
        Picker(L("Inside:"), selection: $collection.parent) {
            Text(L("Top level")).tag(Int64?.none)
            ForEach(model.history.collectionTree().filter { !blocked.contains($0.collection.id) }, id: \.collection.id) { e in
                Text(String(repeating: "   ", count: e.depth) + e.collection.name).tag(Optional(e.collection.id))
            }
        }
        .fixedSize()
        Toggle(L("Smart: shows every item matching a search"), isOn: Binding(get: { collection.smartQuery != nil },
                                                                             set: { collection.smartQuery = $0 ? (collection.smartQuery ?? "type:link") : nil }))
        if collection.smartQuery != nil {
            TextField(L("Search, e.g. type:link app:safari date:week"), text: Binding(get: { collection.smartQuery ?? "" }, set: { collection.smartQuery = $0 }))
            let n = collection.isSmart ? Search.run(QueryFilter.parse(collection.smartQuery!).text,
                                                     in: model.items.filter { QueryFilter.parse(collection.smartQuery!).matches($0, appName: model.appName, collectionName: model.collectionName) },
                                                     mode: model.settings.searchMode).count : 0
            Note(String(format: L("%d items match now."), n))
        } else {
            HStack {
                Stepper(collection.limit == 0 ? L("Keep every item") : String(format: L("Keep the newest %d"), collection.limit),
                        value: $collection.limit, in: 0...10_000, step: 10)
            }
            Toggle(L("Forget its items when the app quits"), isOn: $collection.memoryOnly)
            Toggle(L("Keep my own order (drag items in the history window)"), isOn: Binding(get: { collection.manualOrder != nil },
                                                                                          set: { collection.manualOrder = $0 ? (collection.manualOrder ?? []) : nil }))
            // M18, rows 6.15 and 6.18.
            Toggle(L("Lock it: its items leave the history and search until unlocked"), isOn: Binding(get: { collection.locked }, set: { on in
                if on || !collection.locked || model.collectionsUnlocked { collection.locked = on } else { model.unlock { collection.locked = false } }
            }))
            HStack(alignment: .firstTextBaseline) {
                Text(L("Keep as files in:"))
                Text(collection.folder.map { FileManager.default.displayName(atPath: $0) } ?? L("No folder"))
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(collection.folder ?? "")
                Spacer()
                Button(L("Choose Folder…")) { if let f = FolderPicker.choose() { collection.folder = f; collection.folderFiles = [:] } }
                if collection.folder != nil { Button(L("Stop")) { collection.folder = nil; collection.folderFiles = [:] } }
            }
            if collection.folder != nil {
                Note(L("Its text and pictures are kept as files there (iCloud Drive works too), and files put there become items. Removing a file takes the item out of the collection; secrets are never written."))
            }
        }
        HStack(alignment: .firstTextBaseline) {
            Text(L("Open on it in:"))
            Text(collection.apps.isEmpty ? L("No apps") : collection.apps.map { AppIcons.name($0) ?? $0 }.joined(separator: ", "))
                .foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            Button(L("Add App…")) { if let id = AppPicker.choose(), !collection.apps.contains(id) { collection.apps.append(id) } }
            if !collection.apps.isEmpty { Button(L("Clear")) { collection.apps = [] } }
        }
        Note(L("The popup opens on this collection when one of these apps is in front. A key for it: Settings › Shortcuts."))
    }
}

/// Row 6.17: rename, merge, colour and delete tags.
struct TagManager: View {
    let model: AppModel
    let done: () -> Void
    @State private var renaming: String?
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Tags")).font(.headline)
            let tags = model.history.tagCounts()
            if tags.isEmpty { Text(L("No tags yet.")).foregroundStyle(.secondary) }
            List {
                ForEach(tags, id: \.tag) { t in
                    HStack {
                        ColorPicker("", selection: Binding(get: { TagStyle.color(t.tag, model) ?? .secondary },
                                                           set: { model.settings.tagColors[t.tag] = $0.hex }))
                            .labelsHidden().frame(width: 30)
                        if renaming == t.tag {
                            TextField(L("New name"), text: $newName).onSubmit { rename(t.tag) }.frame(maxWidth: 180)
                            Button(L("Rename")) { rename(t.tag) }
                        } else {
                            Text("#" + t.tag)
                        }
                        Spacer()
                        Text(String(format: L("%d items"), t.count)).foregroundStyle(.secondary).monospacedDigit()
                        Menu {
                            Button(L("Rename…")) { renaming = t.tag; newName = t.tag }
                            if model.settings.tagColors[t.tag] != nil { Button(L("No Colour")) { model.settings.tagColors[t.tag] = nil } }
                            Divider()
                            Button(L("Delete Tag"), role: .destructive) { delete(t.tag, t.count) }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).fixedSize()
                    }
                }
            }
            .frame(minHeight: 200)
            Note(L("Renaming a tag to one that exists merges them. Deleting a tag takes it off every item; the items stay."))
            HStack { Spacer(); Button(L("Done")) { done() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(minWidth: 420, minHeight: 360)
    }

    func rename(_ old: String) {
        _ = try? model.history.renameTag(old, to: newName)
        if let c = model.settings.tagColors[old] {
            let key = newName.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "-")
            model.settings.tagColors[old] = nil
            if model.settings.tagColors[key] == nil { model.settings.tagColors[key] = c }
        }
        renaming = nil
        model.refresh()
    }

    func delete(_ tag: String, _ count: Int) {
        guard System.ask(String(format: L("Take the tag “%@” off %d items?"), tag, count), buttons: [L("Delete Tag"), L("Cancel")]) == 0 else { return }
        _ = try? model.history.deleteTag(tag)
        model.settings.tagColors[tag] = nil
        model.refresh()
    }
}

/// Settings › Storage › Profiles (row 10.20).
struct ProfilesSettings: View {
    @Bindable var model: AppModel
    @State private var newName = ""

    var body: some View {
        SettingRow(label: L("Profiles:")) {
            Text(String(format: L("In use: %@"), model.profileName)).font(.callout)
            ForEach([""] + model.settings.profiles, id: \.self) { p in
                HStack {
                    Text(p.isEmpty ? L("Default") : p)
                    Spacer()
                    if p == model.settings.activeProfile {
                        Text(L("In use")).foregroundStyle(.secondary)
                    } else {
                        Button(L("Switch")) { model.switchProfile(to: p) }
                        if !p.isEmpty { Button(L("Delete…")) { model.deleteProfile(p) } }
                    }
                }
                .frame(maxWidth: 360)
            }
            HStack {
                TextField(L("New profile name"), text: $newName).frame(width: 180)
                Button(L("Add")) { if model.addProfile(newName) { newName = "" } }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Note(L("Each profile keeps a history of its own (pins, collections, tags); settings are shared. Switching starts the app again on the other history."))
        }
    }
}

/// Row 6.18: a folder for a collection.
enum FolderPicker {
    static func choose() -> String? {
        if System.selfTest { System.record("choose folder"); return nil }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = L("Use Folder")
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
