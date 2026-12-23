import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M17: counts, Quick Look, share, web search, QR code, read aloud, Large Type, picture tools, compare, join pictures.
    static func runM17(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        model.refresh()
        var now = Date()
        model.clock = { now = now.addingTimeInterval(3); return now }
        let saved = model.settings
        defer { model.clock = { Date() }; model.settings = saved }
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); _ = model.clock(); model.tick() }
        func find(_ text: String) -> ClipItem? { model.items.first { $0.plainText == text } }
        func picture(_ pixels: [(UInt8, UInt8, UInt8)], width: Int) -> ClipItem? {
            var buf: [UInt8] = []
            for p in pixels { buf += [p.0, p.1, p.2, 255] }
            guard let img = PictureRender.image(fromRGBA: buf, width: width, height: pixels.count / width), let png = PictureRender.png(img) else { return nil }
            return model.addContents([ClipContent(type: ClipType.png, data: png)], into: nil)
        }
        func pixels(_ item: ClipItem?) -> (Int, Int, [UInt8])? {
            guard let d = item.flatMap({ model.history.complete($0).imageData }), let img = PictureRender.cgImage(d),
                  let px = PictureRender.rgba(img) else { return nil }
            return (img.width, img.height, px)
        }
        let hub = controller.itemTools

        copy("one two three\nfour five\n")
        copy("https://example.com/page")
        copy("one two 3\nfour five\nsix\n")
        let text = find("one two three\nfour five\n")!, link = find("https://example.com/page")!, text2 = find("one two 3\nfour five\nsix\n")!

        // Counts (7.13).
        check(model.stats(text) == TextStats(characters: 24, words: 5, lines: 2) && countsText(model.stats(text)!) == "24 characters · 5 words · 2 lines",
              "the details count characters, words and lines")

        // Quick Look (7.12) and Share (3.26).
        System.resetRecorded()
        model.itemTool(.quickLook, [text])
        check(System.recorded.first?.hasPrefix("quick look one two three") == true && System.recorded.first?.hasSuffix(".txt") == true,
              "Quick Look shows a text item as a text file (\(System.recorded))")
        let gone = model.addContents([ClipContent(type: ClipType.fileURL, data: Data(URL(fileURLWithPath: "/nonexistent/m17.txt").absoluteString.utf8))], into: nil)
        System.resetRecorded()
        if let gone { model.itemTool(.quickLook, [gone]) }
        check(System.recorded.first?.hasPrefix("hint Nothing to show") == true, "…and says so when a file has gone")
        System.resetRecorded()
        model.itemTool(.share, [link])
        model.itemTool(.share, [text])
        check(System.recorded == ["share link (1)", "share text (1)"] && controller.shareObjects(link).first is URL, "Share offers a link as a link, text as text")

        // Web search (8.19).
        System.resetRecorded()
        model.settings.searchEngine = .duckDuckGo
        model.itemTool(.webSearch, [text])
        check(System.recorded == ["open https://duckduckgo.com/?q=one%20two%20three%20four%20five"], "Search the Web opens the search engine (\(System.recorded))")
        model.settings.searchEngine = .custom; model.settings.customSearch = "nope"
        System.resetRecorded()
        model.itemTool(.webSearch, [text])
        check(System.recorded.first?.hasPrefix("hint Choose a search engine") == true, "…and asks for an engine when the address is unusable")

        // QR code (8.18).
        System.resetRecorded()
        model.itemTool(.qrCode, [link])
        check(System.recorded == ["show QR Code"] && (hub.qr.image?.width ?? 0) > 200 && hub.qr.text == "https://example.com/page", "QR Code shows the code")
        copy(String(repeating: "x", count: QRLimits.maxBytes + 1))
        System.resetRecorded()
        model.itemTool(.qrCode, [model.items.first!])
        check(System.recorded.first == "hint Too long for a QR code.", "…but not for text too long for one")
        let qr = NSHostingController(rootView: QRView(state: hub.qr)).sizeThatFits(in: CGSize(width: 400, height: 600))
        check(qr.width <= 400 && qr.height <= 520, "the QR window fits (\(Int(qr.width))×\(Int(qr.height)))")

        // Read aloud (8.21).
        System.resetRecorded()
        model.itemTool(.readAloud, [text])
        hub.speaker.togglePause(); hub.speaker.togglePause(); hub.speaker.stop()
        check(System.recorded == ["speak 24 characters", "show Read Aloud", "speak pause", "speak resume", "speak stop"] && !hub.speaker.speaking,
              "Read Aloud speaks with pause and stop (\(System.recorded))")

        // Large Type (8.22).
        System.resetRecorded()
        model.itemTool(.largeType, [link])
        check(System.recorded == ["show Large Type 24"], "Large Type shows the text")
        let box = NSSize(width: 1200, height: 700)
        let short = largeTypeFontSize("1234", fitting: box), long = largeTypeFontSize(String(repeating: "word ", count: 200), fitting: box)
        check(short == 240 && long < short && long >= 12, "Large Type picks the biggest size that fits (\(short), \(long))")

        // Picture tools (8.23).
        let red = (UInt8(255), UInt8(0), UInt8(0)), blue = (UInt8(0), UInt8(0), UInt8(255))
        let pic = picture([red, blue], width: 2)!
        System.resetRecorded()
        model.itemTool(.editPicture, [pic])
        let ed = hub.picture
        check(System.recorded == ["show Edit Picture"] && ed.size == (2, 1), "Edit Picture opens on the picture")
        ed.add(.rotate(1))
        var px = ed.shown.flatMap { PictureRender.rgba($0) }
        check(ed.size == (1, 2) && px?[0] == 255 && px?[6] == 255, "Rotate Right turns it (left side on top)")
        ed.undo(); ed.add(.flipHorizontal)
        px = ed.shown.flatMap { PictureRender.rgba($0) }
        check(ed.size == (2, 1) && px?[2] == 255 && px?[4] == 255, "Flip swaps left and right")
        ed.cropping = true; ed.cropRect = PixelRect(x: 1, y: 0, width: 1, height: 1); ed.applyCrop()
        px = ed.shown.flatMap { PictureRender.rgba($0) }
        check(ed.size == (1, 1) && px?[0] == 255 && !ed.cropping, "Crop keeps the part chosen")
        ed.resizeWidth = 4; ed.resizeHeight = 3; ed.applyResize()
        ed.add(.grayscale)
        px = ed.shown.flatMap { PictureRender.rgba($0) }
        let grey = px.map { $0[0] == $0[1] && $0[1] == $0[2] } ?? false
        check(ed.size == (4, 3) && grey, "Resize and Black and White")
        let before = model.items.count
        let edited = ed.saveAsNew()
        check(model.items.count == before + 1 && pixels(edited).map { $0.0 == 4 && $0.1 == 3 } == true && pixels(pic).map { $0.0 == 2 && $0.1 == 1 } == true,
              "Save as New Item keeps the original")
        let pe = NSHostingController(rootView: PictureEditorView(state: ed)).sizeThatFits(in: CGSize(width: 640, height: 480))
        check(pe.width <= 640, "Edit Picture fits 640 pt (\(Int(pe.width)))")

        // Join pictures (8.17).
        let pic2 = picture([blue], width: 1)!
        model.itemTool(.joinSideBySide, [pic, pic2])
        check(pixels(model.items.first).map { $0.0 == 3 && $0.1 == 1 } == true && controller.historyState.selection == [model.items.first!.id],
              "Join Pictures side by side makes a new picture")
        model.itemTool(.joinStacked, [pic, pic2])
        let stacked = pixels(model.items.first)
        // Stacked: 2 wide, the 1-pixel picture centred below (x = 0, as 1/2 rounds down); the corner beside it is clear.
        check(stacked.map { $0.0 == 2 && $0.1 == 2 } == true && stacked?.2[8 + 2] == 255 && stacked?.2[12 + 3] == 0, "…or stacked, on a clear background")

        // Compare (8.20).
        System.resetRecorded()
        model.itemTool(.compare, [text, text2])
        let cmp = hub.compare
        check(System.recorded == ["show Compare"] && cmp.diff?.changed == 1 && cmp.diff?.added == 1 && cmp.diff?.differences == [0, 2],
              "Compare shows changed and added lines (\(cmp.summary))")
        cmp.go(1)
        check(cmp.current == 1 && cmp.scrollTarget == 2, "Next Difference moves to the next one")
        cmp.go(1)
        check(cmp.current == 0, "…and wraps round")
        cmp.swap()
        check(cmp.left?.id == text2.id && cmp.diff?.removed == 1, "Swap compares the other way")
        let pic3 = picture([red, red], width: 2)!
        model.itemTool(.compare, [pic, pic3])
        check(cmp.pixels?.share == 0.5 && cmp.differenceImage?.width == 2, "pictures are compared pixel by pixel (\(cmp.summary))")
        model.itemTool(.compare, [pic, text])
        check(cmp.problem != nil && cmp.diff == nil, "a picture with no text can't be compared with text")
        System.resetRecorded()
        model.itemTool(.compareWithClipboard, [text])
        check(System.recorded == ["show Compare"] && cmp.right?.id == model.items.first?.id, "Compare with Clipboard uses the newest item")
        check(model.clipboardItem(other: model.items.first!) == nil, "…which isn't offered on the newest item itself")
        let cv = NSHostingController(rootView: CompareView(state: cmp)).sizeThatFits(in: CGSize(width: 760, height: 460))
        check(cv.width <= 760, "Compare fits 760 pt (\(Int(cv.width)))")

        // Secrets: no sharing, searching or reading aloud.
        var secret = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("hunter2hunter2".utf8))]); secret.secret = "password"
        System.resetRecorded()
        model.itemTool(.share, [secret]); model.itemTool(.webSearch, [secret]); model.itemTool(.readAloud, [secret])
        check(System.recorded.isEmpty, "a secret is never shared, searched for or read aloud")
    }
}
