import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M20: colour themes, row density, window options, Dock icons, the menu bar blink, brief notices, double
    /// press, paste timing, Rename… and Ask before quitting.
    static func runM20(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        model.refresh()
        let saved = model.settings
        var now = Date().addingTimeInterval(120)
        model.clock = { now = now.addingTimeInterval(3); return now }
        defer { model.clock = { Date() }; model.settings = saved; System.resetRecorded() }
        model.settings.copyRules = []
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); model.tick() }
        for t in ["first line of a note", "second copy", "third copy with a longer text to wrap over several lines in a narrow popup row"] { copy(t) }
        let popup = controller.popup

        // Row 12.8: colour themes.
        model.settings.colorTheme = "ocean"
        check(Palette(model.settings).background != nil && popup.panel.appearance?.name == .darkAqua, "a dark theme colours the popup and gives it the dark look")
        model.settings.colorTheme = "paper"
        check(popup.panel.appearance?.name == .aqua, "a light theme gives it the light look")
        model.settings.colorTheme = ColorTheme.none
        check(Palette(model.settings).background == nil && popup.panel.appearance == nil, "Same as macOS leaves the popup to macOS")
        model.settings.colorTheme = ColorTheme.customID
        model.settings.customTheme.text = "#EEEEEE"
        check(!(ColorTheme.find(model.settings.colorTheme, custom: model.settings.customTheme)?.warnings.isEmpty ?? true), "unreadable custom colours are flagged")
        let themeWidth = NSHostingController(rootView: ThemeSettings(model: model)).sizeThatFits(in: CGSize(width: SettingsView.minWidth, height: 10_000)).width
        check(themeWidth <= SettingsView.minWidth, "the colour settings fit Settings (\(Int(themeWidth)) pt)")
        model.settings.customTheme = ColorTheme.customDefault
        model.settings.colorTheme = ColorTheme.none

        // Row 12.9: density and lines.
        popup.open(byShortcut: false)
        func rowHeight() -> CGFloat {
            guard let i = popup.state.results.firstIndex(where: { $0.item.plainText?.hasPrefix("third copy") == true }) else { return 0 }
            let v = ItemRow(result: popup.state.results[i], index: i, state: popup.state, controller: popup).frame(width: 420)
            return NSHostingController(rootView: v).sizeThatFits(in: CGSize(width: 420, height: 1000)).height
        }
        model.settings.rowDensity = .compact
        let compact = rowHeight()
        model.settings.rowDensity = .roomy
        let roomy = rowHeight()
        check(roomy > compact, "Roomy rows are taller than Compact ones (\(Int(compact)) → \(Int(roomy)))")
        model.settings.rowDensity = .regular
        let one = rowHeight()
        model.settings.rowLines = 3
        check(rowHeight() > one, "long text can take up to three lines")
        model.settings.rowLines = 1
        popup.close()

        // Row 12.10: window options.
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        controller.windowLook.watch(w, isHistory: true)
        model.settings.historyOnTop = true
        model.settings.inactiveOpacity = 75
        check(w.level == .floating && abs(w.alphaValue - 0.75) < 0.01, "the history window can stay on top, see-through while not in front")
        check(WindowLook.alpha(isKey: true, setting: 50) == 1, "…and solid when in front")
        model.settings.historyOnTop = false
        model.settings.inactiveOpacity = 100
        check(w.level == .normal && w.alphaValue == 1, "both off again")

        // Row 12.12: Dock icons.
        System.resetRecorded()
        model.settings.dockIconStyle = .green
        check(System.recorded == ["dock icon green"] && DockIcons.image(.green)?.size == NSSize(width: 512, height: 512), "a Dock icon style is drawn and used")
        check(DockIcons.image(.standard) == nil, "Standard keeps the app's own icon")
        model.settings.dockIconStyle = .standard

        // Row 12.14: the menu bar icon blinks on a copy; row 15.27: brief notices.
        System.resetRecorded()
        copy("blink copy")
        check(System.recorded.contains("menu icon blink"), "the menu bar icon blinks when a copy is kept")
        model.settings.animateMenuIcon = false
        System.resetRecorded()
        copy("quiet copy")
        check(!System.recorded.contains("menu icon blink"), "…unless that's turned off")
        System.resetRecorded()
        model.brief("Copied")
        model.settings.showNotices = false
        model.brief("Paused")
        check(System.recorded == ["hint Copied"], "brief notices show, and can be turned off")
        model.settings.showNotices = true

        // Row 15.22: double press.
        var fixed = Date().addingTimeInterval(500)
        model.clock = { fixed }
        model.settings.doublePress = .historyWindow
        System.resetRecorded()
        popup.shortcutPressed()
        popup.shortcutPressed()
        check(!popup.isOpen && System.recorded.contains("show " + L("Clipboard History")), "pressing the shortcut twice quickly opens the history window")
        System.resetRecorded()
        popup.shortcutPressed()
        fixed = fixed.addingTimeInterval(1)
        popup.shortcutPressed()
        check(!popup.isOpen && !System.recorded.contains("show " + L("Clipboard History")), "pressed again later, it just closes")
        model.settings.doublePress = .close
        System.resetRecorded()
        popup.shortcutPressed(); popup.shortcutPressed()
        check(!popup.isOpen && System.recorded.isEmpty, "with Closes the history, a double press only closes")
        model.clock = { now = now.addingTimeInterval(3); return now }

        // Row 15.18: paste timing.
        model.settings.pasteDelayMs = 150
        check(abs(popup.pasteDelay - 0.15) < 0.001, "the wait before ⌘V follows the setting")
        model.settings.pasteDelayMs = 5
        check(abs(popup.pasteDelay - 0.05) < 0.001, "…kept within the choices")
        model.settings.pasteDelayMs = 80

        // Row 16.12: Rename… and Ask before quitting.
        let item = model.items.first!
        System.resetRecorded()
        model.itemTool(.rename, [item])
        check(System.recorded == ["show " + L("Rename")], "Rename… opens a small window")
        model.rename(item, to: "  Shopping list ")
        check(model.history.item(item.id)?.displayTitle == "Shopping list", "a new name shows instead of the content")
        model.rename(item, to: "")
        check(model.history.item(item.id)?.customTitle == nil, "an empty name shows the content again")
        let rs = NSHostingController(rootView: RenameView(item: item, model: model, done: {})).sizeThatFits(in: CGSize(width: 1000, height: 1000))
        check(rs.width <= 400 && rs.height <= 200, "the Rename window is small (\(Int(rs.width))×\(Int(rs.height)))")
        System.resetRecorded()
        check(controller.shouldQuit() && System.recorded.isEmpty, "quitting doesn't ask by default")
        model.settings.confirmQuit = true
        check(controller.shouldQuit() && System.recorded == ["ask " + L("Quit Grabwell Clipboard?")], "with Ask before quitting, it asks")
    }
}
