import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M9: snippets, placeholders, the popup's Snippets tab, typed keywords, putting the clipboard back, import,
    /// backups, the shared file and the paste-permission wording for macOS 27.3.
    static func runM9(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        System.resetRecorded()
        let store = controller.snippetStore
        check(store.fileURL.path.hasPrefix(FileManager.default.temporaryDirectory.path), "the self-test's snippets file is a scratch file")
        let mail = SnippetFolder(name: "Mail", prefix: ";")
        let sig = Snippet(name: "Signature", keyword: "sig", text: "Best,\n{ask Name}", folder: mail.id)
        let hi = Snippet(name: "Hello", keyword: "hi", text: "Hi {cursor}!")
        let today = Snippet(name: "Today", text: "{date yyyy}")
        store.edit { $0.folders = [mail]; $0.snippets = [sig, hi, today] }
        check((try? Data(contentsOf: store.fileURL)).flatMap { try? SnippetLibrary.decode($0) }?.snippets.count == 3, "snippets are saved to their file")

        // The popup's Snippets tab and search (row 17.1).
        let popup = controller.popup
        let state = popup.state
        check(state.tabs.contains(.snippets), "the popup has a Snippets tab")
        state.tab = .snippets
        check(state.results.count == 3 && state.results.allSatisfy { $0.item.id < 0 }, "the Snippets tab lists the snippets")
        state.tab = .all
        state.query = "Signature"
        check(state.results.contains { $0.item.id < 0 }, "a search on Recent also finds snippets")
        model.settings.snippetsInSearch = false
        state.refreshResults()
        check(!state.results.contains { $0.item.id < 0 }, "…unless switched off")
        model.settings.snippetsInSearch = true
        state.query = ""

        // Placeholders and the ask form (row 17.2).
        controller.snippetTestAnswers = ["Name": "Ana"]
        check(controller.snippetPaster.fill(today).text == String(Calendar.current.component(.year, from: Date())), "{date yyyy} is filled in")
        clip.pasteboard.clearContents(); clip.pasteboard.setString("before", forType: .string)
        state.tab = .snippets
        let sigRow = state.results.first { $0.item.customTitle?.hasPrefix("Signature") == true }!.item
        System.resetRecorded()
        popup.pick(sigRow, .paste)
        check(System.recorded.contains("ask form Name") && System.recorded.contains("paste"), "picking a snippet asks for its values, then pastes")
        check(clip.pasteboard.string(forType: .string) == "before", "after a snippet, the clipboard gets back what it held (row 3.19)")
        check(!model.items.contains { $0.plainText == "Best,\nAna" }, "pasting a snippet adds nothing to the history")
        let hiRow = state.results.first { $0.item.customTitle?.hasPrefix("Hello") == true }!.item
        System.resetRecorded()
        popup.pick(hiRow, .paste)
        check(System.recorded.contains("key 123 ×1"), "{cursor} moves the insertion point back into the text")
        state.tab = .all

        // Typing a keyword (row 17.3).
        model.settings.expansionMode = .afterDelimiter
        model.settings.keepDelimiter = true
        controller.expander.update()
        System.resetRecorded()
        controller.expander.typed("note ;sig ")
        check(System.recorded.contains("key 51 ×5") && System.recorded.contains("paste") && System.recorded.contains("type  "),
              "typing ;sig and a space replaces the keyword, then types the space again")
        System.resetRecorded()
        controller.expander.typed("xsig ")
        check(!System.recorded.contains("paste"), "a keyword right after letters doesn't expand")
        model.settings.expansionMode = .immediately
        controller.expander.update()
        System.resetRecorded()
        controller.expander.typed(" hi")
        check(System.recorded.contains("key 51 ×2") && System.recorded.contains("paste"), "immediate mode expands on the keyword's last letter")
        store.edit { lib in lib.folders[0].enabled = false }
        System.resetRecorded()
        controller.expander.typed(" ;sig")
        check(!System.recorded.contains("paste"), "a folder turned off keeps its snippets but doesn't expand them (row 6.21)")
        state.tab = .snippets
        check(state.results.count == 2, "…and hides them from the popup")
        state.tab = .all
        store.edit { lib in lib.folders[0].enabled = true }
        model.settings.expansionMode = .afterDelimiter
        controller.expander.update()

        // Putting the clipboard back after a history pick (row 3.19).
        clip.pasteboard.clearContents(); clip.pasteboard.setString("history item", forType: .string); model.tick()
        let item = model.items.first { $0.plainText == "history item" }!
        clip.pasteboard.clearContents(); clip.pasteboard.setString("was there", forType: .string); model.tick()
        model.settings.restoreAfterPick = true
        model.pick(item, action: .paste, paste: { System.record("paste") })
        check(clip.pasteboard.string(forType: .string) == "was there", "with the switch on, a history pick puts the clipboard back too")
        model.settings.restoreAfterPick = false

        // New snippet from a history item (row 17.4).
        System.resetRecorded()
        let before = store.library.snippets.count
        controller.newSnippets(from: [item])
        check(store.library.snippets.count == before + 1 && System.recorded.contains("show Snippets"), "New Snippet from Item makes a snippet and opens it")

        // Import (row 17.5).
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-selftest-import-\(UUID().uuidString).plist")
        let plist = try! PropertyListSerialization.data(fromPropertyList: [["phrase": "On my way!", "shortcut": "omw"], ["phrase": "x", "shortcut": ";sig"]], format: .xml, options: 0)
        try? plist.write(to: tmp)
        store.importFile(tmp)
        check(store.library.snippets.contains { $0.keyword == "omw" } && store.notice?.contains("2") == true, "macOS Text Replacements import")
        store.importFile(tmp)
        check(store.notice == L("No new snippets to import."), "importing the same file again adds nothing")
        store.undo(); store.undo()
        check(!store.library.snippets.contains { $0.keyword == "omw" }, "Undo takes an import back")
        try? FileManager.default.removeItem(at: tmp)

        // Backups and restore (row 17.6).
        model.settings.snippetBackupsKept = 2
        for b in store.backups() { try? FileManager.default.removeItem(at: b.url) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        store.backupNow(now: t0); store.backupNow(now: t0.addingTimeInterval(60)); store.backupNow(now: t0.addingTimeInterval(120))
        check(store.backups().count == 2, "backups keep only the newest ones")
        model.settings.snippetBackupDays = 7
        store.backupIfDue(now: t0.addingTimeInterval(3600))
        check(store.backups().count == 2, "no backup before it's due")
        let count = store.library.snippets.count
        store.edit { $0.snippets.removeAll() }
        store.restore(store.backups()[0])
        check(store.library.snippets.count == count, "a backup restores the snippets")

        // The shared file changed elsewhere (row 17.6, timer 15.26).
        var edited = store.library
        edited.snippets.append(Snippet(name: "From another Mac", text: "elsewhere"))
        try? edited.encoded().write(to: store.fileURL)
        System.resetRecorded()
        store.checkFile()
        check(store.library.snippets.contains { $0.name == "From another Mac" } && System.recorded.contains("notify Snippets updated"),
              "a snippets file changed elsewhere is read again, with a notice")

        // Moving the file to a shared folder.
        let shared = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-selftest-shared-\(UUID().uuidString)", isDirectory: true)
        store.move(to: shared, useExisting: false)
        check(FileManager.default.fileExists(atPath: shared.appendingPathComponent("Grabwell Snippets.json").path), "the snippets file moves to a chosen folder")
        store.useAppFolder()
        try? FileManager.default.removeItem(at: shared)

        // The Snippets window fits its minimum size.
        let host = NSHostingController(rootView: SnippetEditor(state: controller.snippetsState, id: sig.id))
        check(host.sizeThatFits(in: CGSize(width: 420, height: 100_000)).width <= 420, "the snippet editor fits its column")

        // macOS 27.3 moves the paste permission (NOTES-for-build).
        check(PastePermission.paneName(major: 27, minor: 3) == L("System & App Protection Override") && PastePermission.paneName(major: 27, minor: 2) == L("Accessibility"),
              "the paste permission is named by macOS version")

        try? FileManager.default.removeItem(at: SnippetPaths.home)
        controller.snippetTestAnswers = nil
    }
}
