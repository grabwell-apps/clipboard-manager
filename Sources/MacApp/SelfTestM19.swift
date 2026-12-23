import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M19: several files in one copy, kept file copies and missing files, screenshots, the copy preview, Emoji &
    /// Symbols, Take Screenshot, the preview's place, rich rows, row title length, GIFs, pictures from an iPhone.
    static func runM19(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        model.refresh()
        let saved = model.settings
        // A clock that moves on 3 s per look (so copies aren't taken for a flood).
        var now = Date().addingTimeInterval(60)
        model.clock = { now = now.addingTimeInterval(3); return now }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-m19-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer {
            model.clock = { Date() }; model.settings = saved
            controller.screenshots.stop(); controller.screenshots.folderOverride = nil
            try? FileManager.default.removeItem(at: scratch)
            System.resetRecorded()
        }
        model.settings.copyRules = []
        let pb = clip.pasteboard
        func copyFiles(_ urls: [URL]) {
            pb.clearContents()
            pb.writeObjects(urls as [NSURL])
            model.tick()
        }
        func file(_ name: String, _ text: String) -> URL {
            let u = scratch.appendingPathComponent(name)
            try? Data(text.utf8).write(to: u)
            return u
        }

        // Row 1.26: several files copied together are one item.
        let a = file("alpha.txt", "alpha"), b = file("beta.txt", "beta")
        model.settings.keepFileContents = false
        copyFiles([a, b])
        let both = model.items.first
        check(both?.fileURLs.map(\.lastPathComponent) == ["alpha.txt", "beta.txt"] && both?.title == "alpha.txt, beta.txt",
              "two files copied together are one item with both files")
        check(both.map { model.hasKeptFiles($0) } == false, "files are kept as references unless asked")

        // Row 1.24: kept copies, and 7.17: missing files.
        model.settings.keepFileContents = true
        let c = file("gamma.txt", "gamma text")
        copyFiles([c])
        let kept = model.history.complete(model.items.first!)
        check(kept.keptFiles == [KeptFiles.Entry(name: "gamma.txt", data: Data("gamma text".utf8))], "with the setting on, a copy of the file is kept inside the item")
        model.pick(kept, action: .copy)
        check(!(pb.types ?? []).contains(.init(ClipType.keptFiles)), "the kept copy never goes on the clipboard")
        try? FileManager.default.removeItem(at: c)
        check(model.filesGone(kept) && !model.filesGone(both!), "a deleted file shows as gone; files still there don't")
        model.notice = nil
        check(model.pick(kept, action: .copy), "an item whose file is gone still pastes")
        let back = ClipItem(contents: clip.read()).fileURLs
        check(back.count == 1 && back[0].path.hasPrefix(AppPaths.sharedFiles.path) && back[0].lastPathComponent == "gamma.txt"
              && (try? String(contentsOf: back[0], encoding: .utf8)) == "gamma text", "…from the kept copy, written to Shared Files")
        check(model.history.item(kept.id)?.fileURLs == [c], "the item keeps its own file address")
        try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b)
        check(!model.pick(both!, action: .copy) && model.notice == L("The files of this item were moved or deleted."),
              "files gone with no kept copy: the pick says so")
        model.notice = nil
        let big = scratch.appendingPathComponent("big.bin")
        try? Data(count: 1_200_000).write(to: big)
        model.settings.keepFileMB = 1
        copyFiles([big])
        check(model.items.first.map { model.hasKeptFiles($0) } == false, "files over the size limit are not kept")
        let folder = scratch.appendingPathComponent("folder", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        copyFiles([folder])
        check(model.items.first.map { model.hasKeptFiles($0) } == false, "folders are never kept")
        model.settings.keepFileContents = false

        // Rows 1.27, 15.35: screenshots.
        let shots = scratch.appendingPathComponent("Shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let watcher = controller.screenshots
        watcher.folderOverride = shots
        model.settings.addScreenshots = true
        model.settings.trashScreenshotsAfter = true
        check(watcher.isRunning, "turning the setting on starts the watch")
        let png = qrPNG("screenshot")!
        let shotName = "Screenshot 2026-12-19 at 10.00.00.png"
        for name in [shotName, "holiday.png"] {
            let u = shots.appendingPathComponent(name)
            try? png.write(to: u)
            // Written "after" the watch started on the test's clock.
            try? FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(30)], ofItemAtPath: u.path)
        }
        System.resetRecorded()
        check(watcher.check().isEmpty, "a new screenshot waits one look, so it is written in full")
        let added = watcher.check()
        check(added.count == 1 && added.first?.kind == .image && added.first?.application == ScreenshotWatcher.source,
              "then it joins the history as a picture from Screenshot (other pictures don't)")
        check(System.recorded.contains("trash \(shotName)") && !FileManager.default.fileExists(atPath: shots.appendingPathComponent(shotName).path),
              "…and its file goes to the Trash when asked")
        check(watcher.check().isEmpty, "a screenshot is added once")
        model.settings.addScreenshots = false
        check(!watcher.isRunning, "turning it off stops the watch")
        System.resetRecorded()
        controller.takeScreenshot(delay: 0)
        controller.takeScreenshot(delay: 5)
        check(System.recorded == ["screencapture -c -i", "screencapture -c -T 5"], "Take Screenshot uses the Mac's tool, to the clipboard")

        // Row 7.15: the copy preview.
        System.resetRecorded()
        model.settings.copyPreviewSeconds = 0
        pb.clearContents(); pb.setString("quiet copy", forType: .string); model.tick()
        check(!System.recorded.contains { $0.hasPrefix("copy preview") }, "no copy preview while it is off")
        model.settings.copyPreviewSeconds = 2
        pb.clearContents(); pb.setString("shown copy", forType: .string); model.tick()
        check(System.recorded.contains("copy preview shown copy"), "with it on, each new copy is shown")
        var secret = model.items.first!
        secret.secret = "password"
        controller.copyPreview.show(secret)
        check(controller.copyPreview.lastShown == "••••••••", "secrets show as dots")
        let toast = NSHostingController(rootView: CopyPreviewView(item: model.items.first!, line: "shown copy", showPicture: true)).sizeThatFits(in: CGSize(width: 1000, height: 1000))
        check(toast.width <= 420 && toast.height <= 160, "the copy preview stays small (\(Int(toast.width))×\(Int(toast.height)))")
        model.settings.copyPreviewSeconds = 0

        // Row 2.27: Emoji & Symbols.
        System.resetRecorded()
        controller.popup.runFooter(.emoji)
        _ = controller.popup.handleKey(keyCode: 49, modifiers: Shortcut.control | Shortcut.command, characters: " ")
        check(System.recorded == ["emoji palette", "emoji palette"], "Emoji & Symbols (footer row and ⌃⌘Space) opens the Character Viewer")
        check(FooterRow.allCases.contains(.emoji), "the footer lists Emoji & Symbols")

        // Rows 7.11, 16.11: the preview's place and width.
        let item = model.items.first!
        let frame = NSRect(x: 400, y: 200, width: 400, height: 500)
        let preview = controller.popup.preview!
        model.settings.previewSide = .auto; model.settings.previewWidth = 340
        preview.show(item, beside: frame)
        check(preview.shownFrame.minX == 806 && preview.shownFrame.width == 340, "the preview sits on the right by default")
        let frame2 = NSRect(x: 600, y: 400, width: 400, height: 450)
        model.settings.previewSide = .left; model.settings.previewWidth = 480
        preview.show(item, beside: frame2)
        check(preview.shownFrame.maxX == 594 && preview.shownFrame.width == 480, "…or on the left, wider")
        preview.show(item, beside: frame)
        check(preview.shownFrame.minX == 806, "…on the right when the left has no room")
        model.settings.previewSide = .below
        preview.show(item, beside: frame2)
        check(preview.shownFrame.maxY == 394 && preview.shownFrame.minX == 600, "…or below the list")
        preview.hide()

        // Row 7.14: rich rows and GIFs; row 7.16: title length.
        let styled = NSMutableAttributedString(string: "Bold start then plain\nsecond line",
                                               attributes: [.font: NSFont.systemFont(ofSize: 12)])
        styled.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 12), range: NSRange(location: 0, length: 4))
        styled.addAttribute(.foregroundColor, value: NSColor.systemRed, range: NSRange(location: 5, length: 5))
        let rtf = styled.rtf(from: NSRange(location: 0, length: styled.length), documentAttributes: [:])!
        pb.clearContents()
        pb.setData(rtf, forType: .rtf); pb.setString(styled.string, forType: .string)
        model.tick()
        let richItem = model.history.complete(model.items.first!)
        let line = RichRows.firstLine(richItem, limit: 0)
        check(line.map { String($0.characters) } == "Bold start then plain", "a rich row shows the first line")
        check(line?.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true } == true
              && line?.runs.contains { $0.foregroundColor != nil } == true, "…with its bold and colour")
        check(RichRows.firstLine(richItem, limit: 4).map { String($0.characters) } == "Bold…", "…cut to the row text length")
        model.settings.rowTitleLength = 20
        check(model.rowTitle(richItem) == "Bold start then plai…", "Row text: up to 20 characters")
        model.settings.rowTitleLength = 0
        check(model.rowTitle(richItem) == richItem.displayTitle, "…or as much as fits")
        let gifData = Data(base64Encoded: "R0lGODlhAQABAIAAAP///wAAACH5BAAAAAAALAAAAAABAAEAAAICRAEAOw==")!
        pb.clearContents(); pb.setData(gifData, forType: .init(ClipType.gif)); model.tick()
        let gif = model.items.first!
        check(gif.kind == .image && model.history.complete(gif).data(ClipType.gif) != nil, "a GIF is kept as a picture, animation and all")

        // Row 14.4: pictures from an iPhone or iPad.
        let phone = NSPasteboard(name: .init("app.grabwell.selftest.continuity." + UUID().uuidString))
        phone.clearContents(); phone.setData(qrPNG("photo from a phone")!, forType: .png)
        let fromPhone = ContinuityImport.read(phone, into: model)
        check(fromPhone?.kind == .image && fromPhone?.application == "com.apple.ContinuityCamera", "a photo from an iPhone joins the history")
        phone.clearContents()
        let page = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 200, height: 100)
        if let consumer = CGDataConsumer(data: page as CFMutableData), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) {
            ctx.beginPDFPage(nil); ctx.setFillColor(NSColor.black.cgColor); ctx.fill(CGRect(x: 20, y: 20, width: 60, height: 30)); ctx.endPDFPage(); ctx.closePDF()
        }
        phone.setData(page as Data, forType: .pdf)
        let scan = ContinuityImport.read(phone, into: model)
        check(scan?.kind == .image && scan.map { model.history.complete($0).data("com.adobe.pdf") != nil } == true,
              "a scanned document joins as a picture, with its PDF")
        phone.releaseGlobally()
        System.resetRecorded()
        ContinuityImport.popUp(in: nil, model: model)
        check(System.recorded == ["continuity menu"], "Import from iPhone or iPad shows the Mac's own menu")
    }
}
