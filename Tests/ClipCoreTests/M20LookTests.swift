import XCTest
@testable import ClipCore

final class M20LookTests: XCTestCase {
    func testThemesFindAndContrast() {
        let custom = ColorTheme.customDefault
        XCTAssertNil(ColorTheme.find("", custom: custom), "no theme: follow macOS")
        XCTAssertEqual(ColorTheme.find("ocean", custom: custom)?.name, "Ocean")
        XCTAssertNil(ColorTheme.find("gone", custom: custom))
        var mine = custom; mine.id = "whatever"
        XCTAssertEqual(ColorTheme.find(ColorTheme.customID, custom: mine)?.id, ColorTheme.customID)
        XCTAssertEqual(ColorTheme.contrast("#000000", "#FFFFFF")!, 21, accuracy: 0.01)
        XCTAssertEqual(ColorTheme.contrast("#777777", "#777777")!, 1, accuracy: 0.01)
        XCTAssertNil(ColorTheme.contrast("blue", "#FFFFFF"))
    }

    func testBuiltInThemesAreReadable() {
        for t in ColorTheme.builtIn + [ColorTheme.customDefault] {
            XCTAssertEqual(t.warnings, [], "\(t.name) must be readable")
        }
        XCTAssertEqual(Set(ColorTheme.builtIn.map(\.id)).count, ColorTheme.builtIn.count, "ids are unique")
        XCTAssertTrue(ColorTheme.builtIn.first { $0.id == "ocean" }!.isDark)
        XCTAssertFalse(ColorTheme.builtIn.first { $0.id == "paper" }!.isDark)
    }

    func testThemeWarnings() {
        var t = ColorTheme.customDefault
        t.text = "#DDDDDD"
        XCTAssertTrue(t.warnings.contains { if case .textOnBackground = $0 { return true }; return false })
        t = ColorTheme.customDefault
        t.selection = "#1D1D1F"
        XCTAssertTrue(t.warnings.contains { if case .textOnSelection = $0 { return true }; return false })
        t.accent = "nope"
        XCTAssertEqual(t.warnings, [.invalid])
    }

    func testDensityTimingAndIcons() {
        XCTAssertLessThan(RowDensity.compact.padding, RowDensity.regular.padding)
        XCTAssertLessThan(RowDensity.regular.padding, RowDensity.roomy.padding)
        XCTAssertEqual(PasteTiming.clamp(10, to: PasteTiming.pasteDelayChoices), 50)
        XCTAssertEqual(PasteTiming.clamp(9999, to: PasteTiming.gapChoices), 1000)
        XCTAssertEqual(PasteTiming.clamp(150, to: PasteTiming.pasteDelayChoices), 150)
        XCTAssertNil(DockIconStyle.standard.colors)
        for s in DockIconStyle.allCases where s != .standard {
            XCTAssertNotNil(s.colors.flatMap { ColorCode.parse($0.0) }, "\(s) has colours")
        }
        XCTAssertEqual(DoublePress.window, 0.4)
    }

    func testM20SettingsDefaults() {
        let s = Settings.decode(Data("{\"keepHistory\":true}".utf8))
        XCTAssertEqual(s.colorTheme, ""); XCTAssertEqual(s.customTheme, ColorTheme.customDefault)
        XCTAssertEqual(s.rowDensity, .regular); XCTAssertEqual(s.rowLines, 1); XCTAssertEqual(s.selectionStyle, .filled)
        XCTAssertFalse(s.historyOnTop); XCTAssertEqual(s.inactiveOpacity, 100)
        XCTAssertEqual(s.dockIconStyle, .standard); XCTAssertTrue(s.animateMenuIcon); XCTAssertTrue(s.showNotices)
        XCTAssertEqual(s.doublePress, .close); XCTAssertEqual(s.pasteDelayMs, 80); XCTAssertEqual(s.pasteAllGapMs, 180)
        XCTAssertFalse(s.confirmQuit)
        var changed = s
        changed.customTheme.background = "#123456"; changed.colorTheme = "custom"
        let back = Settings.decode(try? JSONEncoder().encode(changed))
        XCTAssertEqual(back.customTheme.background, "#123456"); XCTAssertEqual(back.colorTheme, "custom")
    }
}
