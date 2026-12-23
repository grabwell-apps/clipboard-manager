import XCTest
@testable import ClipCore

final class M19CaptureTests: XCTestCase {
    func testKeptFilesPackAndLimits() {
        let entries = [KeptFiles.Entry(name: "a.txt", data: Data("one".utf8)), .init(name: "b.png", data: Data([1, 2, 3]))]
        XCTAssertEqual(KeptFiles.unpack(KeptFiles.pack(entries)), entries)
        XCTAssertEqual(KeptFiles.unpack(Data("junk".utf8)), [])
        XCTAssertTrue(KeptFiles.fits(sizes: [500_000, 500_000], limitMB: 1))
        XCTAssertFalse(KeptFiles.fits(sizes: [1_048_577], limitMB: 1))
        XCTAssertFalse(KeptFiles.fits(sizes: [10, nil], limitMB: 5), "a folder is never kept")
        XCTAssertFalse(KeptFiles.fits(sizes: [], limitMB: 5))
        XCTAssertFalse(KeptFiles.fits(sizes: [10], limitMB: 0))
        XCTAssertEqual(KeptFiles.safeName("../x/y:z"), "-x-y-z")
        XCTAssertEqual(KeptFiles.safeName(".hidden"), "hidden")
        XCTAssertEqual(KeptFiles.safeName("  "), "File")
    }

    func testKeptFilesStayOffTheClipboardTypesAndFingerprint() {
        let url = ClipContent(type: ClipType.fileURL, data: Data("file:///tmp/a.txt".utf8))
        let plain = ClipItem(contents: [url])
        let kept = ClipItem(contents: [url, ClipContent(type: ClipType.keptFiles, data: KeptFiles.pack([.init(name: "a.txt", data: Data("x".utf8))]))])
        XCTAssertEqual(plain.computedFingerprint, kept.computedFingerprint, "a kept copy doesn't make it a different item")
        XCTAssertEqual(kept.kind, .file)
        XCTAssertEqual(kept.keptFiles.count, 1)
        XCTAssertTrue(ClipType.internalOnly.contains(ClipType.keptFiles))
    }

    func testFilesGone() {
        let two = ClipItem(contents: [ClipContent(type: ClipType.fileURL, data: Data("file:///tmp/a.txt".utf8)),
                                      ClipContent(type: ClipType.fileURL, data: Data("file:///tmp/b.txt".utf8))])
        XCTAssertEqual(two.title, "a.txt, b.txt", "several files copied together are one item (row 1.26)")
        XCTAssertTrue(two.filesGone { _ in false })
        XCTAssertFalse(two.filesGone { $0.hasSuffix("b.txt") }, "one file still there: not gone")
        XCTAssertFalse(ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("hi".utf8))]).filesGone { _ in false })
    }

    func testScreenshotNames() {
        XCTAssertTrue(Screenshots.looksLikeScreenshot("Screenshot 2026-12-19 at 10.11.12.png"))
        XCTAssertTrue(Screenshots.looksLikeScreenshot("Captura de pantalla 2026-12-19 a las 10.11.12.png"))
        XCTAssertTrue(Screenshots.looksLikeScreenshot("Capture d’écran 2026-12-19 à 10.11.12.jpg"))
        XCTAssertFalse(Screenshots.looksLikeScreenshot("Screen Recording 2026-12-19 at 10.11.12.mov"))
        XCTAssertFalse(Screenshots.looksLikeScreenshot(".Screenshot 2026-12-19 at 10.11.12.png"), "hidden while being written")
        XCTAssertFalse(Screenshots.looksLikeScreenshot("holiday.png"))
        let home = URL(fileURLWithPath: "/Users/someone")
        XCTAssertEqual(Screenshots.folder(setting: nil, home: home).path, "/Users/someone/Desktop")
        XCTAssertEqual(Screenshots.folder(setting: "  ", home: home).path, "/Users/someone/Desktop")
        XCTAssertEqual(Screenshots.folder(setting: "/Volumes/Shots", home: home).path, "/Volumes/Shots")
    }

    func testScreenshotsReadyOnlyWhenWrittenAndNew() {
        let start = Date(timeIntervalSince1970: 1000)
        let old = Screenshots.Seen(size: 10, modified: Date(timeIntervalSince1970: 900))
        let growing1 = Screenshots.Seen(size: 10, modified: Date(timeIntervalSince1970: 1001))
        let growing2 = Screenshots.Seen(size: 20, modified: Date(timeIntervalSince1970: 1002))
        let a = "Screenshot A.png", b = "Screenshot B.png", c = "Screenshot C.png", d = "notes.png"
        let previous = [a: old, b: growing1, c: growing2, d: growing2]
        let now = [a: old, b: growing2, c: growing2, d: growing2, "Screenshot E.png": growing2]
        let ready = Screenshots.ready(listing: now, previous: previous, since: start, added: [], isScreenshot: Screenshots.looksLikeScreenshot)
        XCTAssertEqual(ready, [c], "old ones, still growing ones, new-this-look ones and other pictures wait or are skipped")
        XCTAssertEqual(Screenshots.ready(listing: now, previous: previous, since: start, added: [c], isScreenshot: Screenshots.looksLikeScreenshot), [])
        XCTAssertEqual(Screenshots.ready(listing: now, previous: previous, since: start, added: [], isScreenshot: { _ in true }), [c, d].sorted())
    }

    func testRowTitleAndCopyPreview() {
        XCTAssertEqual(RowTitle.limit("Hello world", to: 0), "Hello world")
        XCTAssertEqual(RowTitle.limit("Hello world", to: 20), "Hello world")
        XCTAssertEqual(RowTitle.limit("Hello world", to: 6), "Hello…")
        var secret = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("hunter2".utf8))])
        XCTAssertEqual(CopyPreview.line(for: secret), "hunter2")
        secret.secret = "password"
        XCTAssertEqual(CopyPreview.line(for: secret), "••••••••")
        let long = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data((String(repeating: "a", count: 200) + "\nb").utf8))])
        XCTAssertEqual(CopyPreview.line(for: long).count, 121)
    }

    func testPreviewPlacement() {
        let screen = PreviewPlacement.Rect(x: 0, y: 0, width: 1440, height: 900)
        let middle = PreviewPlacement.Rect(x: 400, y: 300, width: 400, height: 500)
        let r = PreviewPlacement.frame(popup: middle, screen: screen, side: .auto, width: 340)
        XCTAssertEqual(r.x, 806); XCTAssertEqual(r.width, 340); XCTAssertEqual(r.maxY, middle.maxY)
        XCTAssertEqual(PreviewPlacement.frame(popup: middle, screen: screen, side: .left, width: 340).maxX, 394)
        let nearRight = PreviewPlacement.Rect(x: 1100, y: 300, width: 300, height: 500)
        XCTAssertEqual(PreviewPlacement.frame(popup: nearRight, screen: screen, side: .right, width: 340).maxX, 1094, "no room: the other side")
        let nearLeft = PreviewPlacement.Rect(x: 20, y: 300, width: 300, height: 500)
        XCTAssertEqual(PreviewPlacement.frame(popup: nearLeft, screen: screen, side: .left, width: 340).x, 326)
        let below = PreviewPlacement.frame(popup: .init(x: 400, y: 350, width: 400, height: 500), screen: screen, side: .below, width: 340)
        XCTAssertEqual(below.maxY, 344); XCTAssertEqual(below.width, 400); XCTAssertEqual(below.height, 300)
        let low = PreviewPlacement.Rect(x: 400, y: 20, width: 400, height: 500)
        XCTAssertEqual(PreviewPlacement.frame(popup: low, screen: screen, side: .below, width: 340).y, 526, "no room below: above")
        let wide = PreviewPlacement.frame(popup: middle, screen: .init(x: 0, y: 0, width: 300, height: 400), side: .auto, width: 480)
        XCTAssertTrue(wide.x >= 0 && wide.maxX <= 300 && wide.y >= 0 && wide.maxY <= 400, "always on the screen")
    }

    func testM19SettingsDefaultsAndOldFiles() {
        let s = Settings.decode(Data("{\"keepHistory\":true}".utf8))
        XCTAssertFalse(s.keepFileContents); XCTAssertEqual(s.keepFileMB, 10)
        XCTAssertFalse(s.addScreenshots); XCTAssertFalse(s.trashScreenshotsAfter)
        XCTAssertEqual(s.previewSide, .auto); XCTAssertEqual(s.previewWidth, 340)
        XCTAssertFalse(s.richRows); XCTAssertEqual(s.copyPreviewSeconds, 0); XCTAssertEqual(s.rowTitleLength, 0)
        XCTAssertTrue(ClipType.images.contains(ClipType.gif))
    }
}
