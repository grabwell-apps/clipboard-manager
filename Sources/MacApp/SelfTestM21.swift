import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M21: starter examples, statistics, settings files, diagnostics, What's New, the permission re-check, tips,
    /// setup cards, a damaged history, the Applications offer and a second copy.
    static func runM21(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        for c in model.collections { model.deleteCollection(c) }
        model.refresh()
        let saved = model.settings
        var now = Date().addingTimeInterval(240)
        model.clock = { now = now.addingTimeInterval(3); return now }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-m21-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer {
            model.clock = { Date() }; model.settings = saved
            model.permissionLost = false; model.damagedFile = nil; model.diagnostics = DiagnosticsLog()
            try? FileManager.default.removeItem(at: scratch)
            System.resetRecorded()
        }
        model.settings.copyRules = []
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); model.tick() }

        // Row 13.15: starter examples.
        check(model.setupCandidates(app: controller).contains(.examples), "an empty history suggests the examples")
        let added = model.addExamples()
        let ex = model.examplesCollection
        check(added == 6 && ex != nil && model.items.filter { $0.collections.contains(ex!.id) }.count == 6, "Add Examples makes a Getting Started collection with 6 items")
        check(model.addExamples() == 0, "…only once")
        model.removeExamples()
        check(model.examplesCollection == nil && model.items.isEmpty, "Remove takes the examples and their collection away")

        // Row 13.19: statistics.
        for t in ["one private line 4711", "two", "three"] { copy(t) }
        let stats = model.usageStats()
        check(stats.items == 3 && stats.days.last?.copies == 3, "statistics count today's items")
        System.resetRecorded()
        controller.showStatistics()
        check(System.recorded == ["show " + L("Statistics")], "Statistics… opens its window")
        let sw = NSHostingController(rootView: StatsView(stats: stats)).sizeThatFits(in: CGSize(width: StatsView.minSize.width, height: 10_000)).width
        check(sw <= StatsView.minSize.width, "the statistics fit their window (\(Int(sw)) pt)")

        // Row 13.20: settings file.
        System.resetRecorded()
        controller.exportSettings()
        check(System.recorded.first?.hasPrefix("save Grabwell Clipboard settings.json") == true, "Export Settings… saves a file")
        var other = model.settings
        other.historyLimit = 4321; other.colorTheme = "forest"
        let file = scratch.appendingPathComponent("settings.json")
        try? SettingsFile.export(other).write(to: file)
        System.resetRecorded()
        controller.importSettings(from: file)
        check(System.recorded.first?.hasPrefix("ask ") == true && model.settings.historyLimit == 4321 && model.settings.colorTheme == "forest",
              "Import Settings… asks, then uses the file's settings")
        try? Data("not settings".utf8).write(to: file)
        let before = model.settings
        System.resetRecorded()
        controller.importSettings(from: file)
        check(model.settings == before && System.recorded.contains("ask " + L("That file can't be used.")), "a file that isn't settings is refused")
        controller.resetAllSettings()
        check(model.settings.historyLimit == ClipCore.Settings().historyLimit && model.settings.colorTheme == "", "Reset All Settings… goes back to the defaults")
        model.settings.copyRules = []

        // Rows 13.17, 15.37: diagnostics.
        model.recordDiagnostics(true)
        copy("another private line 815")
        let report = model.diagnosticsReport(storeURL: nil)
        check(report.contains("copy kept: text") && report.contains("Version:") && report.contains("Settings ("), "the report has versions, settings and recorded events")
        check(!report.contains("private line"), "…and no clip contents")
        model.recordDiagnostics(false)
        System.resetRecorded()
        controller.showDiagnostics()
        check(System.recorded == ["show " + L("Diagnostics")], "Diagnostics Report… opens its window")
        System.resetRecorded()
        controller.saveText(report, name: "Grabwell Clipboard diagnostics.txt")
        check(System.recorded.first?.hasPrefix("save Grabwell Clipboard diagnostics.txt") == true, "…and saves it")

        // Row 13.18: What's New.
        System.resetRecorded()
        controller.showWhatsNew(since: "0.1.0")
        check(System.recorded == ["show " + L("What's New")], "What's New opens after an update")
        let wn = NSHostingController(rootView: WhatsNewView(entries: WhatsNew.entries, done: {})).sizeThatFits(in: CGSize(width: 500, height: 480))
        check(wn.width <= 500, "What's New fits its window")

        // Row 15.36: permission re-check.
        model.settings.accessibilityWasGranted = false
        System.resetRecorded()
        controller.checkPermission(granted: false)
        check(!model.permissionLost && System.recorded.isEmpty, "never allowed: nothing to say")
        controller.checkPermission(granted: true)
        controller.checkPermission(granted: false)
        check(model.permissionLost && System.recorded == ["notify " + L("Pasting stopped working")], "allowed, then lost: a notification")
        controller.checkPermission(granted: false)
        check(System.recorded.count == 1, "…only once")
        check(SetupCard.visible(model.setupCandidates(app: controller), dismissed: model.settings.dismissedCards).first == .permissionLost, "…and a card at the top of the history window")
        controller.checkPermission(granted: true)
        check(!model.permissionLost, "allowed again: the card goes")

        // Rows 13.23, 15.30: tips.
        model.settings.tipsShown = 0; model.settings.lastTipAt = nil
        model.settings.firstUseAt = model.clock().addingTimeInterval(-2 * 86_400)
        System.resetRecorded()
        controller.showTipIfDue()
        controller.showTipIfDue()
        check(System.recorded == ["notify " + L("Grabwell Clipboard tip")] && model.settings.tipsShown == 1, "a tip is shown when due, and not again right away")
        model.settings.tipsOn = false
        model.settings.lastTipAt = model.clock().addingTimeInterval(-10 * 86_400)
        System.resetRecorded()
        controller.showTipIfDue()
        check(System.recorded.isEmpty, "no tips when they're off")

        // Rows 13.25, 13.26: a damaged history and the setup cards.
        model.damagedFile = "History-damaged-2026-12-20.sqlite"
        check(model.setupCandidates(app: controller).contains(.damagedHistory), "a damaged history gets a card")
        System.resetRecorded()
        controller.revealDamaged()
        check(System.recorded == ["reveal History-damaged-2026-12-20.sqlite"], "…that shows the old file")
        model.settings.dismissedCards = []
        let cardsView = NSHostingController(rootView: SetupCardsView(model: model, app: controller)).sizeThatFits(in: CGSize(width: 560, height: 1000))
        check(cardsView.width <= 560 && cardsView.height > 40, "the setup cards fit the history list (\(Int(cardsView.width)) pt)")
        model.settings.dismissedCards.append(SetupCard.damagedHistory.rawValue)
        check(!SetupCard.visible(model.setupCandidates(app: controller), dismissed: model.settings.dismissedCards).contains(.damagedHistory), "a card can be closed")

        // Rows 13.22, 13.27: the offer depends on where this copy runs (a bare binary, or an app bundle in build/).
        System.resetRecorded()
        controller.offerMove(force: true)
        let outside = AppLocation.shouldOffer(bundlePath: Bundle.main.bundlePath, home: NSHomeDirectory(), alreadyOffered: false)
        check(System.recorded.isEmpty != outside && (!outside || System.recorded.contains { $0.hasPrefix("ask ") }),
              "the Applications offer is only made for an app bundle outside Applications")
        check(!SecondCopy.check(), "a single copy runs on")
    }
}
