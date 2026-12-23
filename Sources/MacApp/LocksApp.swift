import AppKit
import ClipCore
import SwiftUI

// MARK: M18: locks, memory-only history, folder collections, editing in another app
// (rows 6.15, 6.18, 6.24, 9.21, 10.19, 15.25, 15.29)

extension AppModel {
    /// Items hidden because they are in a locked collection that isn't open now.
    var hiddenIDs: Set<Int64> {
        collectionsUnlocked ? [] : LockPolicy.hiddenItems(items, collections: collections)
    }

    var hasLockedCollections: Bool { collections.contains { $0.locked && !$0.isSmart } }
    var usesLocks: Bool { settings.lockHistory || hasLockedCollections }

    /// Whether a place can't be shown until unlocked.
    func isLocked(_ place: Place) -> Bool {
        if historyLocked { return true }
        if case .collection(let id) = place, !collectionsUnlocked, let c = history.collection(id), c.locked, !c.isSmart { return true }
        return false
    }

    /// One unlock opens the history and every locked collection.
    func unlock(_ done: @escaping () -> Void = {}) {
        Auth.run(L("unlock your clipboard history")) { [weak self] ok in
            guard ok, let self else { return }
            self.historyLocked = false
            self.collectionsUnlocked = true
            self.lastUsed = nil
            done()
        }
    }

    /// Lock Now, sleep, screen lock, or the time away from the app has passed.
    func lockNow() {
        if settings.lockHistory { historyLocked = true }
        collectionsUnlocked = false
        for id in hiddenIDs { if let it = history.item(id) { hide(it) } }
    }

    /// Runs `action` at once, or after unlocking when it needs what a lock hides.
    func whenUnlocked(_ action: @escaping () -> Void) {
        if historyLocked || !hiddenIDs.isEmpty { unlock(action) } else { action() }
    }

    /// The app was used now (popup opened or closed, a window came forward).
    func noteUsed(inUse: Bool) { lastUsed = inUse ? nil : clock() }

    /// Called every 30 seconds: locks again after the chosen time away.
    func checkRelock(appActive: Bool) {
        let alreadyLocked = (historyLocked || !settings.lockHistory) && !collectionsUnlocked
        guard usesLocks, !appActive, !alreadyLocked else { return }
        if LockPolicy.shouldRelock(leftAt: lastUsed, now: clock(), minutes: settings.relockMinutes) { lockNow() }
    }

    /// Settings › Privacy: switching the lock off needs an unlock first, or it would open the history for anyone.
    func setLockHistory(_ on: Bool) {
        if on {
            settings.lockHistory = true
        } else {
            let off = { [weak self] in self?.settings.lockHistory = false; self?.historyLocked = false }
            historyLocked ? unlock(off) : Auth.run(L("stop locking your clipboard history")) { ok in if ok { off() } }
        }
    }

    /// Row 10.19: the history only in memory. Starting or stopping it starts the app again.
    func setMemoryOnly(_ on: Bool) {
        guard on != settings.memoryOnlyHistory else { return }
        let text = on ? L("Keep the history in memory only?") : L("Keep the history on disk again?")
        let info = on ? L("The app starts again with an empty history that is never written to disk and is gone when the app quits. The history file stays where it is (Clear Everything removes it); pinned and saved items in it come back if you switch this off.")
                      : L("The app starts again on the history file on disk. What was copied while in memory only is not kept.")
        guard System.ask(text, info: info, buttons: [L("Start Again"), L("Cancel")]) == 0 else { return }
        settings.memoryOnlyHistory = on
        System.relaunch()
    }
}

/// What the popup and the history window show while their place is locked.
struct LockedView: View {
    let model: AppModel
    var compact = false
    var onUnlock: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.system(size: compact ? 28 : 40)).foregroundStyle(.secondary)
            Text(model.historyLocked ? L("The clipboard history is locked.") : L("This collection is locked."))
                .font(compact ? .headline : .title3)
            Text(L("New copies are still kept. Unlock with Touch ID or your password to see them."))
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(L("Unlock")) { model.unlock(onUnlock) }.keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension AppController {
    func setUpLocks() {
        if model.settings.lockHistory { model.historyLocked = true }
        model.outsideEdit = { [weak self] item, start in
            guard let self else { return }
            if start { self.model.afterAuth(for: [item], L("work with a secret from your clipboard history")) { self.outsideEdits.start(item) } }
            else { self.outsideEdits.stop(item.id) }
        }
        if System.selfTest { return }
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.model.noteUsed(inUse: true) }
        nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.model.noteUsed(inUse: false) }
        let lock: (Notification) -> Void = { [weak self] _ in
            guard let self, self.model.settings.lockOnSleep else { return }
            self.model.lockNow()
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: lock)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: lock)
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main, using: lock)
        relockTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.checkRelock(appActive: NSApp.isActive || self.popup.isOpen)
            }
        }
        // Row 6.18: folder collections are brought in step now and every 10 seconds.
        model.syncFolders()
        folderTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.syncFolders() }
        }
    }
}

// MARK: Item contents as files (shared by folder collections and editing in another app)

enum ItemFile {
    /// The file name for an item: rich text as .rtf, other text as .txt, pictures as their own kind.
    static func name(for item: ClipItem) -> String {
        let base = Formats.fileName(for: item)
        if item.data(ClipType.rtf) != nil { return (base as NSString).deletingPathExtension + ".rtf" }
        return base
    }

    static func data(for item: ClipItem) -> Data? {
        if let rtf = item.data(ClipType.rtf) { return rtf }
        return Formats.fileData(for: item)
    }

    /// The contents of a file read back as an item: text, rich text (with its plain text) or a picture.
    static func contents(of url: URL) -> [ClipContent]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        switch url.pathExtension.lowercased() {
        case "txt", "text", "md", "markdown":
            guard let t = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
            return [ClipContent(type: ClipType.plainText, data: Data(t.utf8))]
        case "rtf":
            let plain = NSAttributedString(rtf: data, documentAttributes: nil)?.string ?? ""
            return [ClipContent(type: ClipType.rtf, data: data), ClipContent(type: ClipType.plainText, data: Data(plain.utf8))]
        case "png": return [ClipContent(type: ClipType.png, data: data)]
        case "jpg", "jpeg": return [ClipContent(type: ClipType.jpeg, data: data)]
        case "tif", "tiff": return [ClipContent(type: ClipType.tiff, data: data)]
        default:
            // HEIC, GIF and others: kept as PNG.
            guard let img = PictureRender.cgImage(data), let png = PictureRender.png(img) else { return nil }
            return [ClipContent(type: ClipType.png, data: png)]
        }
    }

    static func modified(_ url: URL) -> Double? {
        // Not the URL's resource values: a URL keeps those cached, so a later save would go unseen.
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)?.timeIntervalSince1970
    }
}

extension AppModel {
    /// Replaces an item's contents (from a file), keeping its name, pins, tags and collections.
    func replaceContents(_ id: Int64, with contents: [ClipContent]) {
        guard var it = history.item(id) else { return }
        it = history.complete(it)
        guard it.contents != contents else { return }
        it.contents = contents
        it.title = it.plainText ?? it.title
        if let img = it.imageData { it.thumbnail = Thumbnail.make(img) }
        it.savedFingerprint = it.computedFingerprint
        do { try history.update(it, contents: true) } catch { report(error) }
    }

    // MARK: Folder collections (row 6.18)

    /// Brings every folder collection and its folder in step. Returns what was done (for the self-test).
    @discardableResult
    func syncFolders() -> [FolderSync.Action] {
        var done: [FolderSync.Action] = []
        for c in collections where c.folder != nil && !c.isSmart {
            done += syncFolder(c)
        }
        return done
    }

    func syncFolder(_ c: ClipCollection) -> [FolderSync.Action] {
        guard let path = c.folder else { return [] }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let fm = FileManager.default
        guard (try? folder.checkResourceIsReachable()) == true else { return [] }
        var files: [String: Double] = [:]
        for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where FolderSync.isReadable(url.lastPathComponent) {
            files[url.lastPathComponent] = ItemFile.modified(url) ?? 0
        }
        // Secrets and file references are never written to a folder.
        let members = history.members(of: c.id, appName: appName).filter { !$0.isSecret && $0.kind != .file }
        let plan = FolderSync.plan(members: members.map { FolderSync.Member(id: $0.id, fingerprint: $0.fingerprint, name: ItemFile.name(for: history.complete($0))) },
                                   files: files, known: c.folderFiles)
        guard !plan.isEmpty else { return [] }
        var known = c.folderFiles
        for action in plan {
            switch action {
            case .write(let id, let name):
                guard let it = history.item(id).map(history.complete), let data = ItemFile.data(for: it) else { continue }
                let url = folder.appendingPathComponent(name)
                do {
                    try data.write(to: url, options: .atomic)
                    known = known.filter { $0.value.item != id }
                    known[name] = FolderFile(item: id, modified: ItemFile.modified(url) ?? 0, fingerprint: it.fingerprint)
                } catch { report(error) }
            case .importFile(let name):
                let url = folder.appendingPathComponent(name)
                guard let contents = ItemFile.contents(of: url), let it = addContents(contents, into: c.id) else { continue }
                if let fresh = history.item(it.id), fresh.collections.contains(c.id) {
                    known[name] = FolderFile(item: it.id, modified: files[name] ?? 0, fingerprint: fresh.fingerprint)
                }
            case .update(let id, let name):
                let url = folder.appendingPathComponent(name)
                if let contents = ItemFile.contents(of: url) { replaceContents(id, with: contents) }
                known[name] = FolderFile(item: id, modified: files[name] ?? 0, fingerprint: history.item(id)?.fingerprint ?? "")
            case .leave(let id):
                if let it = history.item(id) { setCollection(it, c.id, member: false) }
                known = known.filter { $0.value.item != id }
            case .trash(let name):
                let url = folder.appendingPathComponent(name)
                if System.selfTest { try? fm.removeItem(at: url) } else { try? fm.trashItem(at: url, resultingItemURL: nil) }
                known[name] = nil
            }
        }
        if var fresh = history.collection(c.id) {
            fresh.folderFiles = known
            _ = saveCollection(fresh)
        }
        refresh()
        return plan
    }
}

// MARK: Editing in another app (rows 6.24, 15.29)

/// Items open in another app: each is a file in Shared Files, read back whenever that app saves it.
final class OutsideEdits {
    struct Session { var url: URL; var modified: Double }
    private(set) var sessions: [Int64: Session] = [:]
    private var timer: Timer?
    unowned let model: AppModel

    init(model: AppModel) { self.model = model }

    func start(_ item: ClipItem) {
        let full = model.history.complete(item)
        guard let data = ItemFile.data(for: full) else { return Hint.show(L("This item can't be opened in another app.")) }
        let folder = AppPaths.sharedFiles.appendingPathComponent("edit-" + UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(ItemFile.name(for: full))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url)
        } catch { return model.report(error) }
        sessions[item.id] = Session(url: url, modified: ItemFile.modified(url) ?? 0)
        let editor = model.settings.externalEditor
        let appURL: URL? = editor.isEmpty ? NSWorkspace.shared.urlForApplication(toOpen: url) : URL(fileURLWithPath: editor)
        model.outsideEditing[item.id] = appURL.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? L("another app")
        if System.selfTest {
            System.record("edit outside \(url.lastPathComponent)")
        } else if let appURL {
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
        if timer == nil, !System.selfTest {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        }
    }

    func stop(_ id: Int64) {
        if let s = sessions[id] { try? FileManager.default.removeItem(at: s.url.deletingLastPathComponent()) }
        sessions[id] = nil
        model.outsideEditing[id] = nil
        if sessions.isEmpty { timer?.invalidate(); timer = nil }
    }

    /// Reads back files saved since the last look; ends sessions whose item or file has gone.
    func check() {
        for (id, s) in sessions {
            guard model.history.item(id) != nil, FileManager.default.fileExists(atPath: s.url.path) else { stop(id); continue }
            guard let m = ItemFile.modified(s.url), m > s.modified + 0.01 else { continue }
            sessions[id]?.modified = m
            if let contents = ItemFile.contents(of: s.url) {
                model.replaceContents(id, with: contents)
                model.refresh()
                System.record("updated from outside \(id)")
            }
        }
    }
}
