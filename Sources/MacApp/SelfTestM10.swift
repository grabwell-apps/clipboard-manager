import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M10: global keys per command, item and collection; Turn off in; plain paste; Type In; paste by number;
    /// Quick Copy; mouse triggers; the menu bar icon's actions; the popup's target app; the cheat sheet.
    static func runM10(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        // Copies a few seconds apart, so the copy-loop guard lets them all in.
        var now = Date()
        model.clock = { now = now.addingTimeInterval(3); return now }
        let openKey = model.settings.openShortcut
        model.settings.openShortcut = .defaultOpen
        defer { model.clock = { Date() }; model.settings.openShortcut = openKey }
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); model.tick() }
        let popup = controller.popup
        let keys = controller.globalKeys
        let k1 = Shortcut(keyCode: 18, modifiers: Shortcut.control | Shortcut.option, keyLabel: "1")
        let k2 = Shortcut(keyCode: 19, modifiers: Shortcut.control | Shortcut.option, keyLabel: "2")
        let k3 = Shortcut(keyCode: 20, modifiers: Shortcut.control | Shortcut.option, keyLabel: "3")
        for t in ["one", "two", "three"] { copy(t) }
        let one = model.items.first { $0.plainText == "one" }!
        let work = model.saveCollection(ClipCollection(name: "Work", symbol: "briefcase", color: "#2E7D32"))!

        // Keys per command, item and collection (rows 2.18, 2.19, 3.22, 12.11).
        model.settings.keyBindings = [KeyBinding(.pastePlain, k1), KeyBinding(.pasteNth(2), k2), KeyBinding(.item(one.id), nil),
                                      KeyBinding(.collection(work.id), k3), KeyBinding(.item(987_654), k3)]
        controller.pruneKeyBindings()
        check(!model.settings.keyBindings.contains { $0.command == "item:987654" }, "a key for an item that's gone is dropped")
        keys.register()
        check(keys.registered == [.pastePlain, .pasteNth(2), .collection(work.id)], "each key gets its command; a row without a key waits")

        // Turn off in (row 2.22).
        model.settings.shortcutsOffIn = ["com.example.game"]
        System.resetRecorded()
        keys.frontAppChanged("com.example.game")
        check(keys.suspended && keys.registered.isEmpty && System.recorded.contains("global keys off"), "global keys go off while a listed app is in front")
        keys.frontAppChanged("com.apple.TextEdit")
        check(!keys.suspended && keys.registered.count == 3, "…and come back with another app")
        model.settings.shortcutsOffIn = []

        // Paste the clipboard as plain text (row 3.17).
        let countBefore = model.items.count
        pb.clearContents()
        pb.setString("Bold", forType: .string)
        pb.setData(Data("{\\rtf1 {\\b Bold}}".utf8), forType: .rtf)
        _ = clip.hasChanged()
        System.resetRecorded()
        controller.perform(.pastePlain)
        check(System.recorded.contains("paste"), "the plain-text key pastes")
        check(pb.data(forType: .rtf) != nil && pb.string(forType: .string) == "Bold", "…and the clipboard keeps its formatting afterwards")
        model.tick()
        check(model.items.count == countBefore, "…without adding to the history")

        // Type In (rows 3.18, 15.19).
        copy("hunter2")
        System.resetRecorded()
        controller.perform(.typeClipboard)
        check(System.recorded.contains("type in hunter2 at 0.01"), "the type-in key types the clipboard as keystrokes")

        // Paste by number and per item (rows 3.21, 3.22).
        let second = controller.recentItems[1].plainText
        System.resetRecorded()
        controller.perform(.pasteNth(2))
        check(pb.string(forType: .string) == second && System.recorded.contains("paste"), "item 2's key pastes the second newest item")
        model.settings.nthKeysPaste = false
        System.resetRecorded()
        controller.perform(.pasteNth(1))
        check(!System.recorded.contains("paste") && System.recorded.contains("hint Copied"), "with paste off, it only copies")
        model.settings.nthKeysPaste = true
        System.resetRecorded()
        controller.perform(.pasteNth(99))
        check(System.recorded.contains("hint There is no item 99."), "a number past the end says so")
        System.resetRecorded()
        controller.perform(.item(one.id))
        check(pb.string(forType: .string) == "one" && System.recorded.contains("paste"), "an item's own key pastes it from any app")

        // Quick Copy (row 3.23).
        for t in ["alpha", "beta", "gamma"] { copy(t) }
        let order = controller.recentItems.compactMap(\.plainText)
        controller.quickCursor.reset()
        let n = model.items.count
        System.resetRecorded()
        controller.perform(.quickPrevious)
        check(pb.string(forType: .string) == order[1] && System.recorded.contains("quick preview 2 of \(order.count)"),
              "Quick Copy steps one older, shown in the card at the bottom of the screen")
        controller.perform(.quickPrevious)
        controller.perform(.quickNext)
        check(pb.string(forType: .string) == order[1], "…and back one newer")
        model.tick()
        check(model.items.count == n, "…without new history items")
        model.settings.quickCopyPastes = true
        System.resetRecorded()
        controller.perform(.quickPrevious)
        check(System.recorded.contains("paste"), "with paste on release, it pastes once the keys are let go")
        model.settings.quickCopyPastes = false
        model.settings.quickCopyPreview = false
        controller.quickCursor.reset()
        System.resetRecorded()
        controller.perform(.quickPrevious)
        check(System.recorded.contains("hint 2 · \(order[1])") && !System.recorded.contains { $0.hasPrefix("quick preview") },
              "…with the card off, a short note near the pointer instead")
        model.settings.quickCopyPreview = true

        // Collections and Saved (rows 2.18, 2.19).
        model.settings.pickerTabs = false
        popup.close()
        controller.perform(.collection(work.id))
        check(popup.isOpen && popup.state.tab == .collection(work.id) && popup.state.tabs.contains(.collection(work.id)),
              "a collection's key opens the popup on it, even with tabs off")
        let t0 = Date()
        popup.close()
        controller.lastCollectionKey = nil
        controller.collectionKey(work.id, now: t0)
        System.resetRecorded()
        controller.collectionKey(work.id, now: t0.addingTimeInterval(0.2))
        check(model.items.contains { $0.plainText == "selected words" && $0.collections.contains(work.id) } && System.recorded.contains("hint Added to “Work”"),
              "pressed twice quickly, it adds the selected text to the collection")
        controller.perform(.openSaved)
        check(popup.isOpen && popup.state.tab == .saved, "the Saved key opens the popup on Saved")
        controller.perform(.openSaved)
        check(!popup.isOpen, "…and closes it when pressed again")
        model.settings.pickerTabs = true
        pb.clearContents(); pb.setString("keep me", forType: .string)
        System.resetRecorded()
        controller.perform(.saveClipboard)
        check(model.items.first { $0.plainText == "keep me" }?.saved == true && System.recorded.contains("hint Saved"), "the save key keeps the clipboard in Saved")
        controller.perform(GlobalCommand.togglePause)
        check(model.settings.paused && System.recorded.contains("hint Recording paused"), "the pause key pauses, with a hint")
        controller.perform(GlobalCommand.togglePause)
        check(!model.settings.paused, "…and resumes")

        // Mouse triggers (rows 2.21, 15.21).
        model.settings.mouseHoldButton = 2
        popup.close()
        System.resetRecorded()
        controller.mouseTriggers.button(3, down: true)
        check(!popup.isOpen, "another button does nothing")
        controller.mouseTriggers.button(2, down: true)
        check(popup.isOpen && System.recorded.contains("mouse hold after 1.0"), "holding the middle button opens the popup after its delay")
        model.settings.mouseHoldButton = 0
        model.settings.hotCorner = .topLeft
        controller.mouseTriggers.update()
        popup.close()
        let screen = [NSRect(x: 0, y: 0, width: 1440, height: 900)]
        controller.mouseTriggers.moved(NSPoint(x: 700, y: 450), screens: screen)
        check(!popup.isOpen, "the middle of the screen does nothing")
        controller.mouseTriggers.moved(NSPoint(x: 0, y: 899), screens: screen)
        check(popup.isOpen, "resting in the chosen corner opens the popup")
        popup.close()
        controller.mouseTriggers.moved(NSPoint(x: 1, y: 898), screens: screen)
        check(!popup.isOpen, "…once per visit")
        model.settings.hotCorner = .off

        // The menu bar icon (row 2.26), the target app (2.25), the cheat sheet (12.11).
        popup.close()
        controller.perform(IconAction.saved)
        check(popup.isOpen && popup.state.tab == .saved, "an icon click can open Saved")
        check(popup.state.target == "TextEdit", "the popup names the app the paste goes to")
        popup.close()
        System.resetRecorded()
        controller.perform(IconAction.historyWindow)
        check(System.recorded.contains { $0.hasPrefix("show ") }, "an icon click can open the history window")
        System.resetRecorded()
        popup.open(byShortcut: false)
        _ = popup.handleKey(keyCode: 44, modifiers: Shortcut.command, characters: "/")
        check(!popup.isOpen && System.recorded.contains("show \(L("Keyboard Shortcuts"))"), "⌘/ in the popup opens the shortcuts list")
        let sheet = CheatSheetView.sorted(KeyBindings.all(model.settings)).compactMap { GlobalCommand(id: $0.command) }
        check(sheet.first == .open && sheet.last == .collection(work.id), "the list follows the Shortcuts page's order")

        // An item's menu › Global Shortcut… (row 3.22).
        let gamma = model.items.first { $0.plainText == "gamma" }!
        controller.addItemKey(gamma)
        check(model.settings.keyBindings.contains { $0.command == "item:\(gamma.id)" } && controller.settingsNav.tab == .shortcuts,
              "Global Shortcut… adds the item to Settings › Shortcuts and opens it")

        // The Shortcuts page fits the Settings window's width.
        let pane = NSHostingController(rootView: ShortcutsPane(model: model, app: controller).padding(20))
        let w = pane.sizeThatFits(in: CGSize(width: SettingsView.minWidth, height: 100_000)).width
        check(w <= SettingsView.minWidth, "the Shortcuts page, with items and collections, fits the Settings window (\(Int(w)) pt)")

        model.settings.keyBindings = []
        keys.register()
        popup.close()
    }
}
