import AppKit
import ClipCore
import SwiftUI

/// `--snapshot <folder>`: draws the main windows with sample items into PNG files, off screen (for checking
/// layouts by eye without opening anything on the Mac).
enum Snapshot {
    static func run(into folder: URL) {
        Intelligence.engine = FakeEngine { _, _ in "The parcel 1Z999AA10123456784 is on its way." }
        let clip = Clipboard.makePrivate()
        defer { clip.releasePrivate() }
        let suite = "app.grabwell.clipboard.snapshot"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        guard let model = try? AppModel(store: Store(url: nil), clipboard: clip, defaults: defaults) else { return }
        var now = Date()
        model.clock = { now = now.addingTimeInterval(5); return now }
        for t in ["https://www.example.com/articles/clipboard-history", "Meeting notes: ship M2 on Friday\nthen M3", "#FF8800",
                  "someone@example.com", "git commit -m \"Version 0.2\"", "Lorem ipsum dolor sit amet, consectetur adipiscing elit"] {
            clip.pasteboard.clearContents(); clip.pasteboard.setString(t, forType: .string); model.tick()
        }
        let c = model.saveCollection(ClipCollection(name: "Work", symbol: "briefcase", color: "#2E7D32"))!
        if let first = model.items.first { model.toggleSaved(first); model.setCollection(first, c.id, member: true); try? model.history.togglePin(first.id) }
        let controller = AppController(model: model, storeURL: nil)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for tab in SettingsTab.allCases {
            render(SettingsView(model: model, app: controller, tab: tab), size: NSSize(width: SettingsView.minWidth, height: tab == .privacy ? 1150 : 900), to: folder.appendingPathComponent("settings-\(tab.rawValue).png"))
        }
        let hs = controller.historyState
        hs.selection = [model.items[1].id]
        render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 640), to: folder.appendingPathComponent("history.png"))
        render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 820, height: 440), to: folder.appendingPathComponent("history-min.png"))
        let popup = PopupController(model: model)
        popup.open(byShortcut: false)
        render(PopupView(state: popup.state, controller: popup), size: NSSize(width: 420, height: 480), to: folder.appendingPathComponent("popup.png"))
        popup.state.marked = Array(model.items.prefix(3).map(\.id))
        render(PopupView(state: popup.state, controller: popup), size: NSSize(width: 420, height: 480), to: folder.appendingPathComponent("popup-marked.png"))
        model.settings.popupLayout = .cards
        render(PopupView(state: popup.state, controller: popup), size: NSSize(width: 1100, height: 300), to: folder.appendingPathComponent("cards.png"))
        model.settings.popupLayout = .list
        render(HelpView(model: model, tryIt: {}), size: NSSize(width: 460, height: 600), to: folder.appendingPathComponent("help.png"))
        clip.pasteboard.clearContents(); clip.pasteboard.setString("ghp_" + String(repeating: "aB3dE6", count: 6), forType: .string); model.tick()
        hs.selection = [model.items.first { $0.isSecret }!.id]
        render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 640), to: folder.appendingPathComponent("history-secret.png"))
        popup.open(byShortcut: false)
        render(PopupView(state: popup.state, controller: popup), size: NSSize(width: 420, height: 480), to: folder.appendingPathComponent("popup-secret.png"))
        clip.pasteboard.clearContents()
        clip.pasteboard.setString("Order 4471: $42.50 paid. Parcel 1Z999AA10123456784, call +1 415 555 0100 or mail help@example.com. https://example.com/track?id=9&utm_source=mail", forType: .string)
        model.tick()
        hs.selection = [model.items.first { $0.plainText?.hasPrefix("Order") == true }!.id]
        render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 640), to: folder.appendingPathComponent("history-chips.png"))
        let tools = controller.toolsState
        tools.show(model.items.first { $0.plainText?.hasPrefix("Order") == true }!, tab: .transform)
        tools.transform = .removeTracking
        render(ToolsView(state: tools), size: NSSize(width: 680, height: 440), to: folder.appendingPathComponent("tools-transform.png"))
        tools.tab = .words
        tools.picked = [2, 4]
        render(ToolsView(state: tools), size: NSSize(width: 680, height: 440), to: folder.appendingPathComponent("tools-words.png"))
        tools.tab = .translate
        render(ToolsView(state: tools), size: NSSize(width: 680, height: 440), to: folder.appendingPathComponent("tools-translate.png"))
        clip.pasteboard.clearContents(); clip.pasteboard.setString("Packing list\n- passport\n- charger\n- [x] tickets\n- umbrella", forType: .string); model.tick()
        let list = model.items.first { $0.plainText?.hasPrefix("Packing") == true }!
        model.change(list.id) { $0.checked.insert(0); $0.summary = "Four things to pack, tickets already done." }
        hs.selection = [list.id]
        render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 640), to: folder.appendingPathComponent("history-checklist.png"))
        clip.pasteboard.clearContents(); clip.pasteboard.setString("tip 18% on $64.20 split 3", forType: .string); model.tick()
        hs.selection = [model.items.first { $0.plainText?.hasPrefix("tip") == true }!.id]
        render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 640), to: folder.appendingPathComponent("history-solve.png"))
        controller.askState.question = "where is my parcel"
        controller.askState.ask()
        render(AskView(state: controller.askState), size: NSSize(width: 600, height: 480), to: folder.appendingPathComponent("ask.png"))
        tools.tab = .rewrite
        render(ToolsView(state: tools), size: NSSize(width: 680, height: 440), to: folder.appendingPathComponent("tools-rewrite.png"))
        render(SettingsView(model: model, app: controller, tab: .general), size: NSSize(width: 560, height: 1700), to: folder.appendingPathComponent("settings-general-full.png"))
        model.settings.trackKeys = true
        clip.pasteboard.clearContents(); clip.pasteboard.setString("ghp_" + String(repeating: "aB3dE6", count: 6), forType: .string)
        clip.pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType(CaptureRules.privateMarkers[0])); model.tick()
        model.noteReader("com.apple.TextEdit")
        model.logPaste(app: "com.apple.Safari")
        model.settings.trackKeys = false
        controller.logState.tab = .log
        render(LogWindowView(state: controller.logState), size: NSSize(width: 760, height: 560), to: folder.appendingPathComponent("log.png"))
        controller.logState.tab = .shell
        controller.shellState.scan()
        render(LogWindowView(state: controller.logState), size: NSSize(width: 760, height: 560), to: folder.appendingPathComponent("log-shell.png"))
        // M8: the guide, the preview toolbar editor (Appearance), About with the update box, and the preview panel.
        for page in GuidePage.allCases {
            render(WelcomeView(model: model, app: controller, page: page, done: {}), size: NSSize(width: 540, height: 440), to: folder.appendingPathComponent("guide-\(page.rawValue).png"))
        }
        render(SettingsView(model: model, app: controller, tab: .appearance), size: NSSize(width: 560, height: 1500), to: folder.appendingPathComponent("settings-appearance-full.png"))
        render(AboutView(updates: controller.updates, model: model), size: NSSize(width: 360, height: 420), to: folder.appendingPathComponent("about.png"))
        if let text = model.items.first(where: { $0.kind == .text && $0.secret == nil }) {
            render(PreviewView(item: text, controller: popup), size: NSSize(width: 420, height: 360), to: folder.appendingPathComponent("preview.png"))
        }
        // M9: the Snippets window (full and at its minimum size) with a sample library.
        let store = controller.snippetStore
        store.edit(undoable: false) { lib in
            let work = SnippetFolder(name: "Work", prefix: ";")
            lib.folders = [work, SnippetFolder(name: "Code")]
            lib.snippets = [
                Snippet(name: "Signature", keyword: "sig", text: "Best wishes,\n{env USER|title}\nSent {date +0d d MMMM}", folder: work.id),
                Snippet(name: "Meeting reply", keyword: "mtg", text: "Thanks {ask Name}, {ask Day: Monday, Tuesday} works for me.{cursor}", folder: work.id),
                Snippet(name: "Swift guard", keyword: "gd", text: "guard let {cursor} else { return }", folder: lib.folders[1].id),
                Snippet(name: "Address", keyword: "addr", text: "1 Infinite Loop\nCupertino"),
            ]
        }
        let ss = controller.snippetsState
        ss.selection = [store.library.snippets[1].id]
        render(SnippetsView(state: ss, model: model), size: NSSize(width: 1000, height: 600), to: folder.appendingPathComponent("snippets.png"))
        render(SnippetsView(state: ss, model: model), size: NSSize(width: 780, height: 460), to: folder.appendingPathComponent("snippets-min.png"))
        render(SettingsView(model: model, app: controller, tab: .snippets), size: NSSize(width: 560, height: 1300), to: folder.appendingPathComponent("settings-snippets-full.png"))
        popup.open(byShortcut: false)
        popup.state.tab = .snippets
        render(PopupView(state: popup.state, controller: popup), size: NSSize(width: 420, height: 480), to: folder.appendingPathComponent("popup-snippets.png"))
        // M10: the Shortcuts page with a few keys, the Keyboard Shortcuts window, the Settings tab bar.
        let k = { (code: UInt16, label: String) in Shortcut(keyCode: code, modifiers: Shortcut.control | Shortcut.option, keyLabel: label) }
        model.settings.keyBindings = [KeyBinding(.pastePlain, k(9, "V")), KeyBinding(.typeClipboard, k(17, "T")),
                                      KeyBinding(.quickPrevious, k(33, "[")), KeyBinding(.quickNext, k(30, "]")),
                                      KeyBinding(.pasteNth(1), k(18, "1")), KeyBinding(.collection(c.id), k(13, "W")),
                                      KeyBinding(.item(model.items[0].id), k(18, "1"))]
        model.settings.hotCorner = .bottomRight
        render(SettingsView(model: model, app: controller, tab: .shortcuts), size: NSSize(width: SettingsView.minWidth, height: 2000), to: folder.appendingPathComponent("settings-shortcuts-full.png"))
        render(CheatSheetView(model: model), size: NSSize(width: 480, height: 600), to: folder.appendingPathComponent("cheatsheet.png"))
        // M11: Storage with its safety nets, an operator search read back, the Clean Up window.
        render(SettingsView(model: model, app: controller, tab: .storage), size: NSSize(width: SettingsView.minWidth, height: 1500), to: folder.appendingPathComponent("settings-storage-full.png"))
        hs.query = "meeting -friday"
        hs.selection = []
        render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 640), to: folder.appendingPathComponent("history-operators.png"))
        hs.query = ""
        controller.cleanUpState.criteria.shorterThan = 30
        render(CleanUpView(state: controller.cleanUpState), size: NSSize(width: 560, height: 600), to: folder.appendingPathComponent("cleanup.png"))
        // M12: the paste queue while collecting, the bezel, the Shortcuts page's new keys, pasted marks.
        let multi = controller.popup.multi
        multi.startCollecting()
        multi.add(Array(model.items.prefix(4)))
        render(QueueView(multi: multi), size: NSSize(width: 320, height: 420), to: folder.appendingPathComponent("queue.png"))
        render(QueueView(multi: multi), size: QueuePanel.minSize, to: folder.appendingPathComponent("queue-min.png"))
        multi.cancel()
        render(QueueView(multi: { multi.startCollecting(); return multi }()), size: QueuePanel.minSize, to: folder.appendingPathComponent("queue-empty.png"))
        multi.cancel()
        controller.bezel.open(held: 0)
        controller.bezel.state.index = 1
        render(BezelView(state: controller.bezel.state, model: model), size: NSSize(width: 500, height: 320), to: folder.appendingPathComponent("bezel.png"))
        controller.bezel.close()
        model.settings.keyBindings += [KeyBinding(.collect, k(8, "C")), KeyBinding(.pasteSequence, k(9, "V")), KeyBinding(.slotCopy(1), k(18, "1"))]
        render(SettingsView(model: model, app: controller, tab: .shortcuts), size: NSSize(width: SettingsView.minWidth, height: 2900), to: folder.appendingPathComponent("settings-shortcuts-m12.png"))
        render(SettingsView(model: model, app: controller, tab: .general), size: NSSize(width: SettingsView.minWidth, height: 1100), to: folder.appendingPathComponent("settings-general-full.png"))
        model.markPasted(model.items.prefix(3).map(\.id))
        popup.state.tab = .all
        popup.open(byShortcut: false)
        render(PopupView(state: popup.state, controller: popup), size: NSSize(width: 420, height: 480), to: folder.appendingPathComponent("popup-pasted.png"))
        // M13: the Rules and Actions window (a rule with its test, an action, the log), Advanced settings.
        let rs = controller.rulesState
        var spelling = CopyRule(name: "Clean shared links", steps: [.transform("removeTracking"), .tag("link"), .collection(c.id), .deleteAfter(60)])
        spelling.test = .beginsWith; spelling.pattern = "http"
        model.settings.copyRules = [spelling] + Rules.templates().prefix(2)
        model.settings.customActions = [CustomAction(name: "Word count", kind: .shell, command: "wc -w | tr -d ' '", output: .clipboard),
                                        CustomAction(name: "Make a QR code", kind: .shortcut, command: "Make QR Code", output: .nothing)]
        rs.place = .rule(spelling.id)
        render(RulesView(state: rs, model: model), size: NSSize(width: 900, height: 820), to: folder.appendingPathComponent("rules.png"))
        render(RulesView(state: rs, model: model), size: RulesView.minSize, to: folder.appendingPathComponent("rules-min.png"))
        rs.place = .action(model.settings.customActions[0].id)
        rs.actionResult = "2"
        render(RulesView(state: rs, model: model), size: NSSize(width: 900, height: 600), to: folder.appendingPathComponent("rules-action.png"))
        model.logRule({ var o = RuleOutcome(); o.matched = ["Clean shared links"]; o.tags = ["link"]; return o }(), "tagged link")
        model.logAction("Word count", ok: false, "Exit code 1: wc: illegal option")
        rs.place = .log
        render(RulesView(state: rs, model: model), size: NSSize(width: 900, height: 400), to: folder.appendingPathComponent("rules-log.png"))
        render(SettingsView(model: model, app: controller, tab: .advanced), size: NSSize(width: SettingsView.minWidth, height: 1300), to: folder.appendingPathComponent("settings-advanced-full.png"))
        render(NoticeView(text: "Not kept: 82 MB is over the 50 MB limit.", buttons: [("Save Anyway", {}), ("Change Limit…", {})], close: {}), size: NSSize(width: 320, height: 90), to: folder.appendingPathComponent("notice.png"))
        // M14: filters, splitting, formats, storage.
        let links = model.newItem(text: "https://www.apple.com/mac\nhttp://example.org/x?utm_source=mail\nhttps://apple.com/iphone", name: nil, saved: false, collection: nil)!
        tools.show(links, tab: .filters)
        tools.filterID = TextFilter.examples()[3].id
        render(ToolsView(state: tools), size: NSSize(width: 720, height: 500), to: folder.appendingPathComponent("tools-filters.png"))
        render(ToolsView(state: tools), size: NSSize(width: 680, height: 440), to: folder.appendingPathComponent("tools-filters-min.png"))
        let csv = model.newItem(text: "apples, pears, plums,, cherries", name: nil, saved: false, collection: nil)!
        tools.show(csv, tab: .split)
        model.settings.splitter = Splitter(by: .commas)
        render(ToolsView(state: tools), size: NSSize(width: 680, height: 440), to: folder.appendingPathComponent("tools-split.png"))
        let rich = try! model.history.add(ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("Hello world".utf8)),
                                                         ClipContent(type: ClipType.html, data: Data("<p><b>Hello</b> world</p>".utf8)),
                                                         ClipContent(type: ClipType.rtf, data: Data("{\\rtf1\\ansi {\\b Hello} world}".utf8))]))
        model.refresh()
        controller.formatsState.show(rich)
        controller.formatsState.type = ClipType.html
        render(FormatsView(state: controller.formatsState), size: NSSize(width: 560, height: 360), to: folder.appendingPathComponent("formats.png"))
        controller.formatsState.mode = .hex
        render(FormatsView(state: controller.formatsState), size: NSSize(width: 560, height: 360), to: folder.appendingPathComponent("formats-hex.png"))
        controller.storageState.reload()
        render(StorageView(state: controller.storageState), size: NSSize(width: 640, height: 380), to: folder.appendingPathComponent("storage.png"))
        // M15: event hooks, Advanced (command line, AI tools), the popup's Suggested tab, the managed banner.
        model.settings.eventHooks = [EventHook(event: .copied, command: "say \"Copied\""), EventHook(event: .pasted, command: "echo \"$GWCLIP_TITLE\" >> ~/pasted.log", enabled: false)]
        rs.place = .hooks
        render(RulesView(state: rs, model: model), size: RulesView.minSize, to: folder.appendingPathComponent("rules-hooks.png"))
        model.settings.cliEnabled = true
        render(SettingsView(model: model, app: controller, tab: .advanced), size: NSSize(width: SettingsView.minWidth, height: 1500), to: folder.appendingPathComponent("settings-advanced-m15.png"))
        if let first = model.items.first(where: { !$0.isSecret }), let second = model.items.dropFirst(2).first(where: { !$0.isSecret }) {
            model.notePaste(first, into: "com.apple.mail"); model.notePaste(second, into: "com.apple.mail")
        }
        model.refreshSuggestions(for: "com.apple.mail")
        popup.state.tab = .suggested
        render(PopupView(state: popup.state, controller: popup), size: NSSize(width: 420, height: 480), to: folder.appendingPathComponent("popup-suggested.png"))
        model.managedKeys = ["historyLimit", "cliEnabled"]
        render(SettingsView(model: model, app: controller, tab: .general), size: NSSize(width: SettingsView.minWidth, height: 400), to: folder.appendingPathComponent("settings-managed.png"))
        model.managedKeys = []
        // M16: the collection tree, a smart collection, tag colours, the collection sheet, the tag manager, profiles.
        var inside = ClipCollection(name: "Invoices", symbol: "doc.text", color: "#8E24AA"); inside.parent = c.id
        let invoices = model.saveCollection(inside)!
        var smartLinks = ClipCollection(name: "Links", symbol: "link", color: "#1565C0"); smartLinks.smartQuery = "type:link"
        _ = model.saveCollection(smartLinks)
        let plain = model.items.filter { !$0.isSecret }
        if plain.count > 3 {
            model.setCollection(plain[1], invoices.id, member: true)
            model.change(plain[1].id) { $0.tags = ["money", "todo"] }
            model.change(plain[2].id) { $0.tags = ["todo"] }
            model.change(plain[3].id) { $0.tags = ["recipes"] }
        }
        model.settings.tagColors = ["money": "#2E7D32", "todo": "#E65100"]
        hs.place = .collection(c.id)
        render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 640), to: folder.appendingPathComponent("history-tree.png"))
        hs.place = .all
        render(CollectionSheet(model: model, collection: { var x = invoices; x.limit = 50; x.apps = ["com.apple.mail"]; return x }(), done: {}),
               size: NSSize(width: 460, height: 440), to: folder.appendingPathComponent("collection-sheet.png"))
        render(CollectionSheet(model: model, collection: { var x = ClipCollection(name: "Links"); x.smartQuery = "type:link"; return x }(), done: {}),
               size: NSSize(width: 460, height: 440), to: folder.appendingPathComponent("collection-sheet-smart.png"))
        render(TagManager(model: model, done: {}), size: NSSize(width: 420, height: 360), to: folder.appendingPathComponent("tag-manager.png"))
        model.settings.profiles = ["Work"]
        render(SettingsView(model: model, app: controller, tab: .storage), size: NSSize(width: SettingsView.minWidth, height: 1700), to: folder.appendingPathComponent("settings-storage-m16.png"))
        model.settings.profiles = []
        // M17: compare (text and pictures), Edit Picture, QR code, Read Aloud, Large Type, counts in the details.
        let tools17 = controller.itemTools
        let before17 = "func greet(name: String) {\n    print(\"Hello, \\(name)\")\n    return\n}\n// done\n"
        let after17 = "func greet(name: String, loud: Bool) {\n    print(\"Hello, \\(name)!\")\n}\n// done\n// extra line\n"
        if let a = model.addContents([ClipContent(type: ClipType.plainText, data: Data(before17.utf8))], into: nil),
           let b = model.addContents([ClipContent(type: ClipType.plainText, data: Data(after17.utf8))], into: nil) {
            tools17.compare.show(a, b)
            render(CompareView(state: tools17.compare), size: CompareView.minSize, to: folder.appendingPathComponent("compare.png"))
            tools17.compare.sideBySide = false
            render(CompareView(state: tools17.compare), size: CompareView.minSize, to: folder.appendingPathComponent("compare-list.png"))
            hs.selection = [b.id]
            render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 900), to: folder.appendingPathComponent("history-counts.png"))
            hs.selection = []
            tools17.qr.show("https://example.com/wifi-setup", title: "https://example.com/wifi-setup", hidden: false)
            render(QRView(state: tools17.qr), size: NSSize(width: 360, height: 460), to: folder.appendingPathComponent("qr.png"))
        }
        func png17(_ dx: Int) -> Data? {
            guard let ctx = PictureRender.context(240, 160) else { return nil }
            ctx.setFillColor(NSColor.systemTeal.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 160))
            ctx.setFillColor(NSColor.systemOrange.cgColor); ctx.fillEllipse(in: CGRect(x: 60 + dx, y: 30, width: 120, height: 100))
            return ctx.makeImage().flatMap(PictureRender.png)
        }
        model.settings.copyRules = []
        if let d1 = png17(0), let d2 = png17(20),
           let p1 = model.addContents([ClipContent(type: ClipType.png, data: d1)], into: nil),
           let p2 = model.addContents([ClipContent(type: ClipType.png, data: d2)], into: nil) {
            tools17.compare.show(p1, p2)
            render(CompareView(state: tools17.compare), size: CompareView.minSize, to: folder.appendingPathComponent("compare-pictures.png"))
            if tools17.picture.load(p1) {
                tools17.picture.add(.rotate(1))
                tools17.picture.cropping = true
                tools17.picture.cropRect = PixelRect(x: 20, y: 40, width: 120, height: 150)
                render(PictureEditorView(state: tools17.picture), size: PictureEditorView.minSize, to: folder.appendingPathComponent("edit-picture.png"))
            }
        }
        tools17.speaker.speak("A long text read aloud", title: "Meeting notes for Friday")
        tools17.speaker.spoken = 9
        render(SpeakerView(speaker: tools17.speaker), size: NSSize(width: 420, height: 120), to: folder.appendingPathComponent("read-aloud.png"))
        render(LargeTypeView(text: "Wi-Fi: Hollow-Pine-42", size: largeTypeFontSize("Wi-Fi: Hollow-Pine-42", fitting: NSSize(width: 720, height: 400))),
               size: NSSize(width: 800, height: 480), to: folder.appendingPathComponent("large-type.png"))
        // M18: the editor with formatting, a locked collection and history, the lock settings, folder collections.
        let rtfText = NSMutableAttributedString(string: "Meeting notes\nShip M2 on Friday, then M3.\nBring the signed contract.",
                                                attributes: [.font: NSFont.systemFont(ofSize: 13)])
        rtfText.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 16), range: NSRange(location: 0, length: 13))
        rtfText.addAttribute(.foregroundColor, value: NSColor.systemRed, range: NSRange(location: 19, length: 6))
        if let rtf = rtfText.rtf(from: NSRange(location: 0, length: rtfText.length), documentAttributes: [:]),
           let noteItem = model.addContents([ClipContent(type: ClipType.rtf, data: rtf), ClipContent(type: ClipType.plainText, data: Data(rtfText.string.utf8))], into: nil) {
            render(EditItemView(item: noteItem, model: model, done: {}), size: NSSize(width: 640, height: 520), to: folder.appendingPathComponent("editor.png"))
            model.outsideEditing[noteItem.id] = "TextEdit"
            render(EditItemView(item: noteItem, model: model, done: {}), size: EditItemView.minSize, to: folder.appendingPathComponent("editor-min.png"))
            model.outsideEditing = [:]
        }
        var lockedC = ClipCollection(name: "Bank", symbol: "building.columns", color: "#C62828"); lockedC.locked = true
        lockedC.folder = "/Users/someone/Library/Mobile Documents/com~apple~CloudDocs/Bank"
        if let lc = model.saveCollection(lockedC) {
            render(CollectionSheet(model: model, collection: lc, done: {}), size: NSSize(width: 460, height: 560), to: folder.appendingPathComponent("collection-sheet-m18.png"))
            var keep = lc; keep.folder = nil; _ = model.saveCollection(keep)
            model.collectionsUnlocked = false
            hs.place = .collection(lc.id)
            render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 640), to: folder.appendingPathComponent("history-locked-collection.png"))
            hs.place = .all
        }
        model.settings.lockHistory = true
        model.historyLocked = true
        popup.state.tab = .all
        popup.open(byShortcut: false)
        render(PopupView(state: popup.state, controller: popup), size: NSSize(width: 420, height: 480), to: folder.appendingPathComponent("popup-locked.png"))
        popup.close()
        render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 640), to: folder.appendingPathComponent("history-locked.png"))
        model.historyLocked = false
        render(SettingsView(model: model, app: controller, tab: .privacy), size: NSSize(width: SettingsView.minWidth, height: 1500), to: folder.appendingPathComponent("settings-privacy-m18.png"))
        model.settings.lockHistory = false
        // M19: rich rows, row text length, missing files (with and without kept copies), Emoji & Symbols in the
        // footer, the copy preview, the new settings.
        let goneURL = ClipContent(type: ClipType.fileURL, data: Data("file:///Users/someone/Desktop/old%20draft.txt".utf8))
        _ = model.addContents([goneURL], into: nil)
        let keptURL = ClipContent(type: ClipType.fileURL, data: Data("file:///Users/someone/Documents/Quarterly%20report.pdf".utf8))
        let keptData = ClipContent(type: ClipType.keptFiles, data: KeptFiles.pack([.init(name: "Quarterly report.pdf", data: Data(count: 2048))]))
        let keptItem = model.addContents([keptURL, keptData], into: nil)
        _ = model.addContents([ClipContent(type: ClipType.plainText, data: Data("A very long line of text that goes on and on past the row length chosen in Settings".utf8))], into: nil)
        model.settings.richRows = true
        model.settings.rowTitleLength = 40
        model.settings.showFooter = true
        popup.state.tab = .all
        popup.open(byShortcut: false)
        render(PopupView(state: popup.state, controller: popup), size: NSSize(width: 420, height: 620), to: folder.appendingPathComponent("popup-m19.png"))
        popup.close()
        if let keptItem { hs.selection = [keptItem.id] }
        render(HistoryWindowView(state: hs, app: controller), size: NSSize(width: 1000, height: 640), to: folder.appendingPathComponent("history-m19.png"))
        hs.selection = []
        if let keptItem {
            render(PreviewView(item: model.history.complete(keptItem), controller: popup), size: NSSize(width: 340, height: 420), to: folder.appendingPathComponent("preview-m19.png"))
        }
        if let first = model.items.first(where: { $0.kind == .text }) {
            render(CopyPreviewView(item: first, line: CopyPreview.line(for: first), showPicture: true), size: NSSize(width: 360, height: 110), to: folder.appendingPathComponent("copy-preview.png"))
        }
        model.settings.addScreenshots = true
        model.settings.keepFileContents = true
        render(SettingsView(model: model, app: controller, tab: .storage), size: NSSize(width: SettingsView.minWidth, height: 1900), to: folder.appendingPathComponent("settings-storage-m19.png"))
        render(SettingsView(model: model, app: controller, tab: .appearance), size: NSSize(width: SettingsView.minWidth, height: 1900), to: folder.appendingPathComponent("settings-appearance-m19.png"))
        model.settings.addScreenshots = false
        model.settings.keepFileContents = false
        model.settings.richRows = false
        model.settings.rowTitleLength = 0
        // M20: themes, density and selection style, the new settings, Rename.
        model.settings.colorTheme = "ocean"
        model.settings.rowDensity = .roomy
        popup.open(byShortcut: false)
        popup.panel.appearance = Palette(model.settings).appearance
        renderIn(popup.panel.appearance, PopupView(state: popup.state, controller: popup), size: NSSize(width: 420, height: 620), to: folder.appendingPathComponent("popup-ocean.png"))
        model.settings.colorTheme = "paper"
        model.settings.rowDensity = .compact
        model.settings.selectionStyle = .outline
        model.settings.rowLines = 2
        popup.panel.appearance = Palette(model.settings).appearance
        renderIn(popup.panel.appearance, PopupView(state: popup.state, controller: popup), size: NSSize(width: 420, height: 620), to: folder.appendingPathComponent("popup-paper-compact.png"))
        popup.close()
        model.settings.rowDensity = .regular; model.settings.selectionStyle = .filled; model.settings.rowLines = 1
        model.settings.colorTheme = ColorTheme.customID
        model.settings.customTheme.text = "#BBBBBB"
        model.settings.dockIconStyle = .orange
        render(SettingsView(model: model, app: controller, tab: .appearance), size: NSSize(width: SettingsView.minWidth, height: 2400), to: folder.appendingPathComponent("settings-appearance-m20.png"))
        model.settings.colorTheme = ColorTheme.none
        model.settings.customTheme = ColorTheme.customDefault
        model.settings.dockIconStyle = .standard
        model.settings.doublePress = .historyWindow
        render(SettingsView(model: model, app: controller, tab: .general), size: NSSize(width: SettingsView.minWidth, height: 1700), to: folder.appendingPathComponent("settings-general-m20.png"))
        render(SettingsView(model: model, app: controller, tab: .advanced), size: NSSize(width: SettingsView.minWidth, height: 1900), to: folder.appendingPathComponent("settings-advanced-m20.png"))
        model.settings.doublePress = .close
        if let first = model.items.first(where: { $0.kind == .text }) {
            render(RenameView(item: first, model: model, done: {}), size: NSSize(width: 360, height: 150), to: folder.appendingPathComponent("rename.png"))
        }
        // M21: statistics, diagnostics, What's New, setup cards, the new Advanced rows.
        render(StatsView(stats: model.usageStats()), size: StatsView.minSize, to: folder.appendingPathComponent("statistics.png"))
        model.recordDiagnostics(true)
        render(DiagnosticsView(model: model, make: { model.diagnosticsReport(storeURL: nil) }, save: { _ in }), size: NSSize(width: 620, height: 480), to: folder.appendingPathComponent("diagnostics.png"))
        model.recordDiagnostics(false)
        render(WhatsNewView(entries: WhatsNew.entries, done: {}), size: NSSize(width: 500, height: 480), to: folder.appendingPathComponent("whats-new.png"))
        model.permissionLost = true
        model.settings.dismissedCards = []
        render(SetupCardsView(model: model, app: controller).frame(maxHeight: .infinity, alignment: .top), size: NSSize(width: 560, height: 260), to: folder.appendingPathComponent("history-cards.png"))
        model.permissionLost = false
        model.settings.dismissedCards = ["damagedHistory"]
        render(SettingsView(model: model, app: controller, tab: .advanced), size: NSSize(width: SettingsView.minWidth, height: 2300), to: folder.appendingPathComponent("settings-advanced-m21.png"))
        model.settings.dismissedCards = []
        // Quick Copy's note near the pointer: one line, two lines, and a long item cut at six lines.
        for (name, text, lines) in [("hint-1", "2 · Meeting notes", 6),
                                    ("hint-2", "2 · Meeting notes\nShip M2 on Friday, then M3.", 6),
                                    ("hint-long", "3 · " + (1...9).map { "Line \($0): the quick brown fox jumps over the lazy dog, again and again" }.joined(separator: "\n"), 6)] {
            render(HintView(text: text, lines: lines).padding(20), size: NSSize(width: 420, height: 300), to: folder.appendingPathComponent("\(name).png"))
        }
        // Quick Copy's card at the bottom of the screen.
        if let t = model.items.first(where: { $0.kind == .text && ($0.plainText?.contains("\n") ?? false) }) ?? model.items.first(where: { $0.kind == .text }) {
            render(QuickCopyCard(item: t, index: 1, count: model.items.count, pastesOnRelease: true, hidden: false, showPicture: true)
                .padding(20), size: NSSize(width: 500, height: 260), to: folder.appendingPathComponent("quick-copy.png"))
        }
        if let pic = model.items.first(where: { $0.kind == .image }) {
            render(QuickCopyCard(item: pic, index: 4, count: model.items.count, pastesOnRelease: false, hidden: false, showPicture: true)
                .padding(20), size: NSSize(width: 500, height: 280), to: folder.appendingPathComponent("quick-copy-picture.png"))
        }
        try? FileManager.default.removeItem(at: SnippetPaths.home)
        print("snapshots in \(folder.path)")
    }

    /// Renders in a given light or dark look (as the popup panel would show it).
    static func renderIn(_ appearance: NSAppearance?, _ view: some View, size: NSSize, to url: URL) {
        let before = NSApp.appearance
        NSApp.appearance = appearance
        render(view, size: size, to: url)
        NSApp.appearance = before
    }

    static func render(_ view: some View, size: NSSize, to url: URL) {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
