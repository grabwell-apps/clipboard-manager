import XCTest
@testable import ClipCore

final class M17ItemToolsTests: XCTestCase {
    func testCounts() {
        XCTAssertEqual(TextStats.of(""), TextStats(characters: 0, words: 0, lines: 0))
        XCTAssertEqual(TextStats.of("one two  three"), TextStats(characters: 14, words: 3, lines: 1))
        XCTAssertEqual(TextStats.of("a\nb\n"), TextStats(characters: 4, words: 2, lines: 2), "a last line break starts no line")
        XCTAssertEqual(TextStats.of("a\n\nb"), TextStats(characters: 4, words: 2, lines: 3))
        XCTAssertEqual(TextStats.of("café 👍🏽").characters, 6, "characters as people count them")
    }

    func testWebSearch() {
        XCTAssertEqual(WebSearch.url(for: "  swift   tips & tricks\n", engine: .duckDuckGo, custom: "")?.absoluteString,
                       "https://duckduckgo.com/?q=swift%20tips%20%26%20tricks")
        XCTAssertEqual(WebSearch.url(for: "a+b=c", engine: .google, custom: "")?.absoluteString, "https://www.google.com/search?q=a%2Bb%3Dc")
        XCTAssertNil(WebSearch.url(for: "   ", engine: .google, custom: ""))
        XCTAssertEqual(WebSearch.url(for: "x", engine: .custom, custom: "https://example.com/s?term=%s")?.absoluteString, "https://example.com/s?term=x")
        XCTAssertNil(WebSearch.url(for: "x", engine: .custom, custom: "example.com/%s"), "a custom address must be a web address")
        XCTAssertNil(WebSearch.url(for: "x", engine: .custom, custom: "https://example.com/"), "…with %s in it")
        let long = String(repeating: "w ", count: 1000)
        XCTAssertLessThanOrEqual(WebSearch.url(for: long, engine: .bing, custom: "")!.absoluteString.count, 40 + WebSearch.maxLength * 3)
    }

    func testQRLimits() {
        XCTAssertTrue(QRLimits.fits("hello"))
        XCTAssertFalse(QRLimits.fits(""))
        XCTAssertFalse(QRLimits.fits(String(repeating: "é", count: 1200)), "counted in bytes")
    }

    func testTextDiff() {
        let a = "one\ntwo\nthree\nfour\n", b = "one\ntwo 2\nthree\nfive\nsix\n"
        let d = TextDiff.compare(a, b)
        XCTAssertEqual(d.rows.map(\.kind), [.same, .changed, .same, .changed, .added])
        XCTAssertEqual(d.differences, [1, 3])
        XCTAssertEqual([d.changed, d.removed, d.added], [2, 0, 1])
        XCTAssertEqual(d.rows[1].right, [DiffSegment("two", changed: false), DiffSegment(" 2", changed: true)], "the changed words are marked")
        XCTAssertEqual(d.rows[4].rightNumber, 5)
        XCTAssertNil(d.rows[4].leftNumber)
        XCTAssertTrue(TextDiff.compare("a\nb", "a\nb\n").isSame, "a last line break makes no difference")
        XCTAssertFalse(TextDiff.compare("a  b", "a b").isSame)
        XCTAssertTrue(TextDiff.compare("a  b\t", "a b", ignoringSpaces: true).isSame)
        let gone = TextDiff.compare("x\ny\nz", "x\nz")
        XCTAssertEqual(gone.rows.map(\.kind), [.same, .removed, .same])
        XCTAssertEqual(TextDiff.compare("", "new").rows.map(\.kind), [.added])
    }

    func testPictureSteps() {
        XCTAssertTrue(PictureStep.rotate(1).size(from: 40, 30) == (30, 40))
        XCTAssertTrue(PictureStep.rotate(2).size(from: 40, 30) == (40, 30))
        XCTAssertTrue(PictureStep.crop(PixelRect(x: 30, y: 20, width: 50, height: 50)).size(from: 40, 30) == (10, 10), "a crop stays inside")
        XCTAssertTrue(PictureEdit.size(of: [.rotate(1), .resize(width: 15, height: 20), .crop(PixelRect(x: 0, y: 0, width: 5, height: 5))], from: 40, 30) == (5, 5))
        XCTAssertEqual(PictureEdit.adding(.rotate(1), to: [.rotate(1)]), [.rotate(2)])
        XCTAssertEqual(PictureEdit.adding(.rotate(3), to: [.rotate(1)]), [], "turning back undoes the turn")
        XCTAssertEqual(PictureEdit.adding(.flipVertical, to: [.flipVertical]), [])
        XCTAssertEqual(PictureEdit.adding(.grayscale, to: [.grayscale, .rotate(1)]), [.grayscale, .rotate(1)])
        XCTAssertEqual(PictureEdit.proportional(400, 300, newWidth: 200), 150)
        XCTAssertNil(PixelRect(x: 50, y: 0, width: 10, height: 10).clamped(width: 40, height: 30))
        XCTAssertEqual(PixelRect(x: 20, y: 20, width: -10, height: -5).clamped(width: 40, height: 30), PixelRect(x: 10, y: 15, width: 10, height: 5),
                       "dragging up and left works too")
        let steps: [PictureStep] = [.rotate(3), .crop(PixelRect(x: 1, y: 2, width: 3, height: 4)), .resize(width: 9, height: 8), .grayscale]
        XCTAssertEqual(try JSONDecoder().decode([PictureStep].self, from: JSONEncoder().encode(steps)), steps)
    }

    func testJoinLayout() {
        let side = PictureJoin.layout([(10, 20), (30, 10)], stacked: false)!
        XCTAssertEqual([side.width, side.height], [40, 20])
        XCTAssertEqual(side.frames, [PixelRect(x: 0, y: 0, width: 10, height: 20), PixelRect(x: 10, y: 5, width: 30, height: 10)])
        let stack = PictureJoin.layout([(10, 20), (30, 10)], stacked: true, gap: 4)!
        XCTAssertEqual([stack.width, stack.height], [30, 34])
        XCTAssertEqual(stack.frames[0], PixelRect(x: 10, y: 0, width: 10, height: 20))
        XCTAssertEqual(stack.frames[1].y, 24)
        XCTAssertNil(PictureJoin.layout([(10, 10)], stacked: true), "it takes two")
        XCTAssertNil(PictureJoin.layout([(10_000, 10), (10_000, 10)], stacked: false), "too wide together")
    }

    func testPixelDiff() {
        let a: [UInt8] = [255, 0, 0, 255, 0, 0, 0, 255], b: [UInt8] = [250, 0, 0, 255, 0, 200, 0, 255]
        let r = PixelDiff.compare(a, b, width: 2, height: 1)!
        XCTAssertEqual(r.mask, [false, true], "small changes are within the tolerance")
        XCTAssertEqual(r.share, 0.5)
        XCTAssertNil(PixelDiff.compare(a, [0], width: 2, height: 1))
    }
}
