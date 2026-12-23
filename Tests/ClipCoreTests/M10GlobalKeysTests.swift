import XCTest
@testable import ClipCore

final class M10GlobalKeysTests: XCTestCase {
    let k1 = Shortcut(keyCode: 18, modifiers: Shortcut.control | Shortcut.option, keyLabel: "1")
    let k2 = Shortcut(keyCode: 19, modifiers: Shortcut.control | Shortcut.option, keyLabel: "2")

    func testCommandIDs() {
        for c in GlobalCommand.fixed + [.collection(7), .item(42)] {
            XCTAssertEqual(GlobalCommand(id: c.id), c, c.id)
        }
        XCTAssertEqual(GlobalCommand.fixed.count, 23 + 6 + 2 * ExtraClipboards.count + 4, "M10’s 23, M12’s queue keys and extra clipboards, M13’s rule and capture keys")
        XCTAssertNil(GlobalCommand(id: "nonsense"))
        XCTAssertNil(GlobalCommand(id: "item:x"))
        XCTAssertNil(GlobalCommand(id: "paste:11"))
    }

    func testClashesAndPruning() {
        var s = Settings()
        s.keyBindings = [KeyBinding(.pastePlain, k1), KeyBinding(.typeClipboard, k1), KeyBinding(.pasteNth(1), k2),
                         KeyBinding(.openSaved, s.openShortcut), KeyBinding(.item(5), nil)]
        XCTAssertEqual(KeyBindings.clashes(s), [k1, Shortcut.defaultOpen])
        XCTAssertEqual(KeyBindings.all(s).count, 5, "open's own key plus the four list rows that have keys")
        let kept = KeyBindings.pruned(s.keyBindings + [KeyBinding(.collection(9), k2), KeyBinding(command: "gone", shortcut: k2)],
                                      items: [], collections: [9])
        XCTAssertEqual(kept.map(\.command), ["pastePlain", "typeClipboard", "paste:1", "openSaved", "collection:9"])
        XCTAssertTrue(KeyBindings.popupKeys(s).contains(Shortcut.defaultPin))
    }

    func testSettingsKeepTheNewKeys() throws {
        var s = Settings()
        s.keyBindings = [KeyBinding(.quickNext, k2)]
        s.hotCorner = .bottomRight
        s.iconRightClick = .historyWindow
        s.shortcutsOffIn = ["com.example.game"]
        let back = Settings.decode(s.encoded())
        XCTAssertEqual(back.keyBindings, s.keyBindings)
        XCTAssertEqual(back.hotCorner, .bottomRight)
        XCTAssertEqual(back.iconRightClick, .historyWindow)
        XCTAssertEqual(back.iconClick, .popup)
        XCTAssertEqual(back.shortcutsOffIn, ["com.example.game"])
    }

    func testCorners() {
        let screens = [(x: 0.0, y: 0.0, w: 1440.0, h: 900.0), (x: 1440.0, y: 0.0, w: 1920.0, h: 1080.0)]
        XCTAssertEqual(ScreenCorner.at(0, 899, screens: screens), .topLeft)
        XCTAssertEqual(ScreenCorner.at(1, 1, screens: screens), .bottomLeft)
        XCTAssertEqual(ScreenCorner.at(3359, 1079, screens: screens), .topRight)
        XCTAssertEqual(ScreenCorner.at(3359, 0, screens: screens), .bottomRight)
        XCTAssertEqual(ScreenCorner.at(700, 450, screens: screens), .off)
        XCTAssertEqual(ScreenCorner.at(0, 450, screens: screens), .off, "an edge is not a corner")
    }

    func testQuickCopyCursor() {
        var q = QuickCopyCursor(idle: 3)
        let t = Date()
        XCTAssertNil(q.step(older: false, count: 5, now: t), "nothing newer than the newest")
        XCTAssertEqual(q.step(older: true, count: 5, now: t), 1)
        XCTAssertEqual(q.step(older: true, count: 5, now: t.addingTimeInterval(1)), 2)
        XCTAssertEqual(q.step(older: false, count: 5, now: t.addingTimeInterval(2)), 1)
        XCTAssertEqual(q.step(older: true, count: 5, now: t.addingTimeInterval(10)), 1, "starts over after a pause")
        XCTAssertEqual(q.step(older: true, count: 2, now: t.addingTimeInterval(10.5)), nil, "no older item")
    }
}

final class QuickCopyLinesTests: XCTestCase {
    func testClampPicksNearestChoice() {
        XCTAssertEqual(QuickCopyLines.clamp(6), 6)
        XCTAssertEqual(QuickCopyLines.clamp(5), 4)   // equally near 4 and 6: the first wins
        XCTAssertEqual(QuickCopyLines.clamp(0), 1)
        XCTAssertEqual(QuickCopyLines.clamp(99), 10)
        XCTAssertEqual(Settings().quickCopyLines, 6)
    }

    func testExcerptKeepsLineBreaksUpToTheLimit() {
        let text = (1...9).map { "line \($0)" }.joined(separator: "\n")
        XCTAssertEqual(QuickCopyLines.excerpt(text, lines: 3), "line 1\nline 2\nline 3")
        XCTAssertEqual(QuickCopyLines.excerpt("one\ntwo", lines: 6), "one\ntwo")
        XCTAssertEqual(QuickCopyLines.excerpt(String(repeating: "x", count: 5000), lines: 2).count, 240)
    }
}
