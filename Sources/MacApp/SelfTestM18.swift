import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M18: the editor (formatting, plain text, counts), editing in another app, the history lock, locked
    /// collections, relocking, memory-only history, folder collections.
    static func runM18(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        for c in model.collections { model.deleteCollection(c) }
        model.refresh()
        var now = Date()
        model.clock = { now = now.addingTimeInterval(3); return now }
        let saved = model.settings
        defer {
            model.clock = { Date() }; model.settings = saved
            model.historyLocked = false; model.collectionsUnlocked = false; model.lastUsed = nil
        }
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); _ = model.clock(); model.tick() }
        func find(_ text: String) -> ClipItem? { model.items.first { $0.plainText == text } }
        func visible() -> [String] { Browse.results(model, place: .all, query: "", searchAll: false).compactMap(\.item.plainText) }
        for t in ["first note", "bank details 1234", "plain text here"] { copy(t) }
        model.settings.cliEnabled = true

        // The editor (rows 16.7, 6.23).
        let plain = find("plain text here")!
        let ed = EditorController(item: plain)
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        tv.isRichText = false
        tv.textStorage?.setAttributedString(ed.initial)
        ed.textView = tv
        check(!ed.rich && ed.stats.words == 3, "plain text opens as plain text, with its counts")
        ed.rich = true
        tv.setSelectedRange(NSRange(location: 0, length: 5))
        ed.toggle(.boldFontMask)
        let font = tv.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        check(font.map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } == true && ed.edited, "Bold formats the selection")
        ed.toggleLine(.underlineStyle)
        check((tv.textStorage?.attribute(.underlineStyle, at: 1, effectiveRange: nil) as? Int) == NSUnderlineStyle.single.rawValue, "…and Underline")
        model.saveEdited(plain, title: plain.displayTitle, pin: nil, contents: ed.contents(keepHTML: false))
        let rich = model.history.complete(model.history.item(plain.id)!)
        check(rich.data(ClipType.rtf) != nil && rich.plainText == "plain text here", "saving formatted text keeps it as rich text with its plain text")
        let ed2 = EditorController(item: rich)
        check(ed2.rich, "rich text opens formatted")
        let tv2 = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        tv2.textStorage?.setAttributedString(ed2.initial)
        ed2.textView = tv2
        ed2.rich = false
        tv2.string = "now plain and new"
        ed2.textChanged()
        model.saveEdited(rich, title: rich.displayTitle, pin: nil, contents: ed2.contents(keepHTML: true))
        let back = model.history.item(plain.id)!
        check(back.types == [ClipType.plainText] && back.displayTitle == "now plain and new", "Plain Text drops the formatting; an untouched title follows the text")
        System.resetRecorded()
        ed2.find(.showReplaceInterface)
        check(System.recorded == ["find \(NSTextFinder.Action.showReplaceInterface.rawValue)"], "Find and Replace opens the find bar")
        let eh = NSHostingController(rootView: EditItemView(item: back, model: model, done: {})).sizeThatFits(in: CGSize(width: 560, height: 460))
        check(eh.width <= 560, "the editor fits 560 pt (\(Int(eh.width)))")

        // Editing in another app (rows 6.24, 15.29).
        let note = find("first note")!
        System.resetRecorded()
        model.outsideEdit(note, true)
        let session = controller.outsideEdits.sessions[note.id]
        check(System.recorded.first == "edit outside first note.txt" && model.outsideEditing[note.id] != nil, "Open in Another App writes the item to a file and opens it")
        if let s = session {
            try? Data("first note, edited elsewhere".utf8).write(to: s.url)
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: s.url.path)
            controller.outsideEdits.check()
            check(model.history.item(note.id)?.plainText == "first note, edited elsewhere", "saving there updates the item")
        }
        model.outsideEdit(note, false)
        check(model.outsideEditing[note.id] == nil && controller.outsideEdits.sessions.isEmpty && session.map { !FileManager.default.fileExists(atPath: $0.url.path) } == true,
              "Stop ends it and removes the file")

        // Locking the whole history (rows 9.21, 15.25).
        model.setLockHistory(true)
        model.lockNow()
        check(model.historyLocked && visible().isEmpty && Browse.tabs(model) == [.all], "a locked history shows nothing")
        check(!controller.answer(CLIRequest("list")).ok, "…and the command line gets nothing")
        System.resetRecorded()
        let wasCopied = model.history.item(find("bank details 1234")?.id ?? -1)
        _ = model.pick(model.history.ordered.first!, action: .copy)
        check(System.recorded.first == "auth" && !model.historyLocked, "picking (say with a pin key) unlocks first")
        _ = wasCopied
        model.noteUsed(inUse: false)
        now = now.addingTimeInterval(170); model.checkRelock(appActive: false)
        check(!model.historyLocked, "not locked again before 3 minutes away")
        now = now.addingTimeInterval(20); model.checkRelock(appActive: true)
        check(!model.historyLocked, "…nor while the app is in use")
        model.checkRelock(appActive: false)
        check(model.historyLocked, "locked again after 3 minutes away")
        model.unlock()
        System.resetRecorded()
        model.setLockHistory(false)
        check(System.recorded == ["auth"] && !model.settings.lockHistory, "switching the lock off asks first")

        // Locked collections (row 6.15).
        let bank = find("bank details 1234")!
        var c = ClipCollection(name: "Bank"); c.locked = true
        let locked = model.saveCollection(c)!
        model.setCollection(bank, locked.id, member: true)
        model.collectionsUnlocked = false
        check(!visible().contains("bank details 1234") && model.isLocked(.collection(locked.id)), "a locked collection's items leave the history and search")
        check(!(controller.answer(CLIRequest("search", query: "bank")).items ?? []).contains { $0.id == bank.id }, "…and the command line")
        model.unlock()
        check(visible().contains("bank details 1234") && !model.isLocked(.collection(locked.id)), "one unlock opens it")
        model.lockNow()
        check(!visible().contains("bank details 1234"), "Lock Now hides it again")
        var open = model.history.collection(locked.id)!; open.locked = false
        _ = model.saveCollection(open)
        check(visible().contains("bank details 1234"), "removing the lock returns its items")

        // Memory-only history (row 10.19).
        System.resetRecorded()
        model.setMemoryOnly(true)
        check(model.settings.memoryOnlyHistory && System.recorded.contains("relaunch") && System.recorded.first?.hasPrefix("ask Keep the history in memory only") == true,
              "memory only asks, then starts the app again (\(System.recorded))")
        model.settings.memoryOnlyHistory = false

        // Folder collections (row 6.18).
        let folder = AppPaths.supportDirectory.appendingPathComponent("M18 Folder", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data("from the folder".utf8).write(to: folder.appendingPathComponent("dropped.txt"))
        var fc = ClipCollection(name: "Synced"); fc.folder = folder.path
        let synced = model.saveCollection(fc)!
        let member = find("now plain and new")!
        model.setCollection(member, synced.id, member: true)
        let first = model.syncFolders()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.sorted() ?? []
        check(names == ["dropped.txt", "now plain and new.txt"] && find("from the folder")?.collections.contains(synced.id) == true,
              "members become files and files become members (\(names), \(first))")
        check(model.syncFolders().isEmpty, "…and then they are in step")
        let file = folder.appendingPathComponent("now plain and new.txt")
        try? Data("changed on disk".utf8).write(to: file)
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(120)], ofItemAtPath: file.path)
        model.syncFolders()
        check(model.history.item(member.id)?.plainText == "changed on disk", "a file changed on disk changes its item")
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("dropped.txt"))
        model.syncFolders()
        check(find("from the folder").map { !$0.collections.contains(synced.id) } == true, "removing a file takes the item out of the collection, not the history")
        model.setCollection(model.history.item(member.id)!, synced.id, member: false)
        model.syncFolders()
        check(!FileManager.default.fileExists(atPath: file.path), "taking an item out removes its file")
        var secretItem = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("hunter2hunter2".utf8))]); secretItem.secret = "password"
        if var s = try? model.history.add(secretItem) { s.collections = [synced.id]; try? model.history.update(s); model.refresh() }
        model.syncFolders()
        check(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty, "secrets are never written to the folder")
        try? FileManager.default.removeItem(at: folder)
    }
}
