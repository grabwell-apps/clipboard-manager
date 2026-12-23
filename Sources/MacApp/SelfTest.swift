import AppKit
import ClipCore
import SwiftUI

/// `--selftest`: drives the real app parts (watcher, popup keys, picks, pause, settings pages) against a private
/// pasteboard, an in-memory history and a scratch defaults domain. Nothing is shown on screen, nothing is pasted
/// into other apps, and the user's clipboard is never read or changed.
enum SelfTest {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        print((ok ? "PASS " : "FAIL ") + what)
        if !ok { failures += 1 }
    }

    static func run() -> Int {
        let suite = "app.grabwell.clipboard.selftest.\(ProcessInfo.processInfo.processIdentifier)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        // Apple Intelligence is never called by the self-test; M6 puts in a stand-in.
        Intelligence.engine = FakeEngine(unavailable: "Not in the self-test.")
        let clip = Clipboard.makePrivate()
        defer {
            clip.releasePrivate()
            defaults.removePersistentDomain(forName: suite)
        }
        guard let model = try? AppModel(store: Store(url: nil), clipboard: clip, defaults: defaults) else {
            check(false, "model opens"); return failures
        }
        model.settings.askBeforeClear = true   // the self-test answers the first button ("Clear")
        var fakeNow = Date()
        model.clock = { fakeNow = fakeNow.addingTimeInterval(1); return fakeNow }
        let pb = clip.pasteboard
        func copy(_ text: String, extra: [String: Data] = [:]) {
            pb.clearContents()
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            for (t, d) in extra { item.setData(d, forType: .init(t)) }
            pb.writeObjects([item])
            model.tick()
        }

        // Capture
        copy("first")
        copy("second")
        check(model.items.map(\.displayTitle) == ["second", "first"], "new copies are recorded, newest first")
        copy("first")
        check(model.items.first?.displayTitle == "first" && model.items.first?.numberOfCopies == 2 && model.items.count == 2,
              "a repeat moves up and counts, no duplicate")
        copy("secret", extra: ["org.nspasteboard.ConcealedType": Data()])
        check(!model.items.contains { $0.displayTitle == "secret" }, "concealed copies are skipped")
        copy("   \n ")
        check(model.items.count == 2, "blank copies are skipped")

        model.pause(for: nil)
        copy("while paused")
        check(!model.items.contains { $0.displayTitle == "while paused" } && !model.isRecording, "pause stops recording")
        model.resume()
        copy("after resume")
        check(model.items.first?.displayTitle == "after resume", "resume records again")

        model.pause(for: 900)
        check(model.pausedUntil != nil, "timed pause has an end time")
        model.resume()

        model.ignoreNextCopy()
        copy("ignored once")
        copy("kept again")
        check(!model.items.contains { $0.displayTitle == "ignored once" } && model.items.first?.displayTitle == "kept again",
              "ignore next copy skips exactly one")

        defaults.set(true, forKey: AppModel.scriptPauseKey)
        copy("script paused")
        defaults.set(false, forKey: AppModel.scriptPauseKey)
        copy("script resumed")
        check(!model.items.contains { $0.displayTitle == "script paused" } && model.items.first?.displayTitle == "script resumed",
              "the ignoreEvents key pauses and resumes")
        defaults.set(true, forKey: AppModel.scriptIgnoreNextKey)
        copy("script skip")
        check(!model.items.contains { $0.displayTitle == "script skip" } && !defaults.bool(forKey: AppModel.scriptIgnoreNextKey),
              "the ignoreOnlyNextEvent key skips one copy and resets")

        copy("from phone", extra: [ClipType.universalClipboard: Data()])
        check(model.items.first?.application == AppModel.iCloudSource, "Universal Clipboard copies show as iCloud")
        check(!(model.items.first?.types.contains(ClipType.universalClipboard) ?? true), "marker types are not stored")
        let countBefore = model.items.count
        copy("draft 1")
        copy("draft 2", extra: [ClipType.modified: Data()])
        check(model.items.count == countBefore + 1 && model.items.first?.displayTitle == "draft 2",
              "a copy marked as modified replaces the previous entry")

        model.settings.ignoredApps = ["app.grabwell.selftest"]
        copy("from ignored app")
        check(!model.items.contains { $0.displayTitle == "from ignored app" }, "ignored apps are skipped")
        model.settings.ignoredApps = []
        model.settings.keepHistory = false
        copy("history off")
        check(!model.items.contains { $0.displayTitle == "history off" } && !model.isRecording, "the history switch stops recording")
        model.settings.keepHistory = true

        // Popup and keys
        System.resetRecorded()
        let popup = PopupController(model: model)
        var pastes = 0
        popup.paste = { pastes += 1 }
        popup.open(byShortcut: true)
        let state = popup.state
        check(popup.isOpen && state.selectedItem?.id == model.items.first?.id, "popup opens on the newest item")
        popup.handleKey(keyCode: 125, modifiers: 0, characters: "")
        check(state.selectedItem?.id == model.items[1].id, "↓ moves down")
        popup.handleKey(keyCode: 0, modifiers: Shortcut.control, characters: "p")
        check(state.selected == 0, "⌃P moves up")
        let second = model.items[1]
        popup.handleKey(keyCode: 19, modifiers: Shortcut.command, characters: "2")
        check(!popup.isOpen && pastes == 1 && pb.string(forType: .string) == second.plainText, "⌘2 pastes the second item")
        check(model.items.first?.id == second.id, "a pick moves the item to the top")

        model.settings.pasteAutomatically = false
        popup.open(byShortcut: false)
        popup.handleKey(keyCode: 36, modifiers: 0, characters: "\r")
        check(pastes == 1 && !popup.isOpen, "Return only copies when Paste automatically is off")
        popup.open(byShortcut: false)
        popup.handleKey(keyCode: 36, modifiers: Shortcut.option, characters: "\r")
        check(pastes == 2, "⌥Return pastes when Paste automatically is off")
        model.settings.pasteAutomatically = true

        // Formatting
        pb.clearContents()
        let rich = NSPasteboardItem()
        rich.setString("styled", forType: .string)
        rich.setData(Data("{\\rtf1 styled}".utf8), forType: .rtf)
        pb.writeObjects([rich])
        model.tick()
        popup.open(byShortcut: false)
        popup.handleKey(keyCode: 36, modifiers: Shortcut.command | Shortcut.shift, characters: "\r")
        check(pb.data(forType: .rtf) == nil && pb.string(forType: .string) == "styled", "⇧⌘Return pastes without formatting")
        popup.open(byShortcut: false)
        popup.handleKey(keyCode: 36, modifiers: 0, characters: "\r")
        check(pb.data(forType: .rtf) != nil, "Return keeps formatting")

        // Search
        popup.open(byShortcut: false)
        state.query = "draft"
        check(state.results.map(\.item.displayTitle) == ["draft 2"] && state.selected == 0, "typing searches and highlights the first match")
        state.query = "nothing like this"
        popup.handleKey(keyCode: 36, modifiers: 0, characters: "\r")
        check(model.items.first?.displayTitle == "nothing like this" && pb.string(forType: .string) == "nothing like this",
              "Return with no results saves the search text")
        popup.open(byShortcut: false)
        state.query = "abc def"
        popup.handleKey(keyCode: 13, modifiers: Shortcut.control, characters: "w")
        check(state.query == "abc ", "⌃W deletes a word")
        popup.handleKey(keyCode: 32, modifiers: Shortcut.control, characters: "u")
        check(state.query.isEmpty, "⌃U clears the search")

        // Pins
        state.selectFirst()
        let toPin = state.selectedItem!
        popup.handleKey(keyCode: 35, modifiers: Shortcut.option, characters: "p")
        let pinned = model.history.item(toPin.id)
        check(pinned?.pin == "b", "⌥P pins with the first free letter")
        check(model.items.first?.id == toPin.id, "pins go to the top")
        popup.handleKey(keyCode: 11, modifiers: Shortcut.command, characters: "b")
        check(!popup.isOpen && pb.string(forType: .string) == pinned?.plainText, "⌘ + pin letter picks the pin")
        model.settings.pinPosition = .bottom
        check(model.items.last?.id == toPin.id, "pins can go to the bottom")
        model.settings.pinPosition = .top
        model.settings.historyLimit = 2
        check(model.history.unpinned.count == 2 && model.history.item(toPin.id) != nil, "a lowered limit trims at once and keeps pins")
        model.settings.historyLimit = 500

        // Edit
        model.edit(pinned!, title: "My title", pin: "k", text: "edited text")
        let edited = model.history.item(toPin.id)
        check(edited?.displayTitle == "My title" && edited?.pin == "k" && edited?.plainText == "edited text", "Edit item saves title, key and text")

        // Delete, preview, hold-and-cycle
        popup.open(byShortcut: false)
        let rows = state.results.count
        state.selected = rows - 1
        popup.handleKey(keyCode: 51, modifiers: Shortcut.option, characters: "\u{7f}")
        check(state.results.count == rows - 1 && state.selected == rows - 2, "⌥⌫ deletes and highlights the neighbour")
        popup.handleKey(keyCode: 49, modifiers: Shortcut.control, characters: " ")
        check(popup.preview.shownItem == state.selectedItem?.id, "⌃Space shows the preview")
        popup.handleKey(keyCode: 49, modifiers: Shortcut.control, characters: " ")
        check(popup.preview.shownItem == nil, "⌃Space again hides it")
        popup.close()
        popup.open(byShortcut: true)
        let start = state.selected ?? 0
        state.cycle(); state.cycle()
        check(state.selected == min(start + 2, state.results.count - 1) || state.selected == 0, "hold-and-cycle moves down")
        popup.flagsChanged(UInt(NSEvent.ModifierFlags.command.rawValue))  // still holding ⌘ only: nothing happens yet
        check(popup.isOpen, "cycling waits for the modifiers to be released")
        popup.close()

        // Footer and clear
        model.settings.showFooter = true
        popup.open(byShortcut: false)
        check(state.rowCount == state.results.count + FooterRow.allCases.count, "footer rows are part of the keyboard order")
        popup.handleKey(keyCode: 119, modifiers: 0, characters: "")
        popup.handleKey(keyCode: 125, modifiers: 0, characters: "")
        check(state.selectedFooter == .clear, "↓ past the last item reaches Clear")
        popup.handleKey(keyCode: 36, modifiers: 0, characters: "\r")
        check(model.items.count == 1 && model.items.first?.isPinned == true, "Clear keeps pins")
        popup.open(byShortcut: false)
        popup.handleKey(keyCode: 51, modifiers: Shortcut.command | Shortcut.option | Shortcut.shift, characters: "")
        check(model.items.isEmpty, "⇧⌥⌘⌫ clears everything")
        popup.open(byShortcut: false)
        check(state.results.isEmpty && state.selected == nil, "empty history shows the empty state")
        popup.close()
        check(System.recorded.filter { $0.hasPrefix("ask") }.count == 2, "clearing asked twice")

        // Missing content
        var gone = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("x".utf8))])
        gone.contents = []
        check(model.pick(gone, action: .copy) == false && model.notice != nil, "an item with no content says so")
        model.notice = nil

        // Row text and colour swatches
        check(RowText.make(" a\tb\n", specialSymbols: true) == "·a⇥b⏎", "special symbols")
        check(ColorCode.parse("#ff8000") == ColorCode.RGBA(r: 1, g: 128.0 / 255, b: 0, a: 1), "colour codes are recognised")

        // Settings survive a relaunch
        model.settings.openShortcut = nil
        model.settings.historyLimit = 123
        let reloaded = ClipCore.Settings.decode(defaults.data(forKey: AppModel.settingsKey))
        check(reloaded.openShortcut == nil && reloaded.historyLimit == 123, "settings are saved, a cleared shortcut stays cleared")

        // Global shortcut (an unusual key, released straight away)
        let hk = HotKey {}
        let unusual = Shortcut(keyCode: 80, modifiers: Shortcut.mask, keyLabel: "F19")
        check(hk.register(unusual) == nil, "the global shortcut registers")
        hk.unregister()

        // Every Settings page fits its window's minimum width and scrolls vertically.
        let controller = AppController(model: model, storeURL: nil)
        for tab in SettingsTab.allCases {
            // The width the page needs when offered the window's minimum width (text wraps; controls don't).
            let host = NSHostingController(rootView: SettingsView(model: model, app: controller, tab: tab).page(tab).padding(20))
            let size = host.sizeThatFits(in: CGSize(width: SettingsView.minWidth, height: 100_000))
            check(size.width <= SettingsView.minWidth, "Settings › \(tab.title) fits the minimum width (\(Int(size.width)) pt)")
        }
        let editHost = NSHostingController(rootView: EditItemView(item: ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("t".utf8))]), model: model, done: {}))
        let ew = EditItemView.minSize.width
        check(editHost.sizeThatFits(in: CGSize(width: ew, height: 100_000)).width <= ew, "Edit item fits its width")
        let welcomeHost = NSHostingController(rootView: WelcomeView(model: model, app: controller, done: {}))
        check(welcomeHost.sizeThatFits(in: CGSize(width: 500, height: 100_000)).width <= 500, "Welcome fits its minimum width")
        controller.showSettings()
        check(System.recorded.contains("show Grabwell Clipboard Settings"), "Settings opens (recorded, not shown)")
        controller.status.update()

        runM2(model: model, controller: controller, clip: clip, setClock: { model.clock = $0 })
        runM3(model: model, controller: controller, clip: clip)
        runM4(model: model, controller: controller, clip: clip)
        runM5(model: model, controller: controller, clip: clip)
        runM6(model: model, controller: controller, clip: clip)
        runM7(model: model, controller: controller, clip: clip)
        runM8(model: model, controller: controller, clip: clip)
        runM9(model: model, controller: controller, clip: clip)
        runM10(model: model, controller: controller, clip: clip)
        runM11(model: model, controller: controller, clip: clip)
        runM12(model: model, controller: controller, clip: clip)
        runM13(model: model, controller: controller, clip: clip)
        runM14(model: model, controller: controller, clip: clip)
        runM15(model: model, controller: controller, clip: clip)
        runM16(model: model, controller: controller, clip: clip)
        runM17(model: model, controller: controller, clip: clip)
        runM18(model: model, controller: controller, clip: clip)
        runM19(model: model, controller: controller, clip: clip)
        runM20(model: model, controller: controller, clip: clip)
        runM21(model: model, controller: controller, clip: clip)

        print(failures == 0 ? "selftest: all passed" : "selftest: \(failures) failed")
        return failures
    }
}
