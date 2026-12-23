import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M8: Try it samples, update check, preview toolbar, first-run guide, translations.
    static func runM8(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        System.resetRecorded()
        var now = Date()
        model.clock = { now = now.addingTimeInterval(3); return now }
        controller.tryIt()
        let cats = Set(model.items.map(\.category))
        check(System.recorded.contains("try it") && cats.isSuperset(of: [.text, .image, .link, .file]), "Try it copies a text, a picture, a link and a file")
        check(model.items.contains { $0.isSecret && $0.secret == SecretDetector.card.id }, "Try it's test card is masked as a secret")
        model.clock = { Date() }

        // Update check, with a feed handed in.
        let up = Updates(model: model)
        up.defaults = UserDefaults(suiteName: "app.grabwell.clipboard.selftest.updates")!
        var feed = #"{"version":"0.2.0","url":"https://example.com/dl","notes":"New things"}"#
        up.fetch = { _, done in done(Data(feed.utf8)) }
        var result: Updates.Result?
        up.check(url: URL(string: "https://example.com/feed.json"), current: "0.1.0") { result = $0 }
        check(result == .newer(Updates.Feed(version: "0.2.0", url: "https://example.com/dl", notes: "New things")), "a newer version is found")
        up.check(url: URL(string: "https://example.com/feed.json"), current: "0.2.0") { result = $0 }
        check(result == .upToDate, "the same version is up to date")
        feed = "not json"
        up.check(url: URL(string: "https://example.com/feed.json"), current: "0.1.0") { result = $0 }
        if case .failed = result { check(true, "a broken feed says so") } else { check(false, "a broken feed says so") }
        up.check(url: nil, current: "0.1.0") { result = $0 }
        if case .failed = result { check(true, "no update address: no checking") } else { check(false, "no update address: no checking") }
        check(Updates.isNewer("0.10.0", than: "0.9.3") && !Updates.isNewer("1.0", than: "1.0.0"), "versions compare number by number")
        up.defaults.removePersistentDomain(forName: "app.grabwell.clipboard.selftest.updates")

        // Preview toolbar.
        let popup = PopupController(model: model)
        let preview = PreviewView(item: nil, controller: popup)
        let picture = model.items.first { $0.category == .image }!
        let link = model.items.first { $0.category == .link }!
        check(preview.actions(link).map(\.rawValue) == ["copy", "pin", "edit", "delete"], "the default toolbar, without Copy Text for a link")
        model.settings.previewToolbar = ["delete", "open", "copy"]
        check(preview.actions(link).map(\.rawValue) == ["delete", "open", "copy"], "the toolbar follows the chosen buttons and order")
        check(!preview.actions(picture).contains(.open), "buttons that don't apply are left out")
        let editor = ToolbarEditor(model: model)
        editor.move(0, by: 1)
        check(model.settings.previewToolbar == ["open", "delete", "copy"], "buttons move up and down")
        model.settings.previewToolbar = ClipCore.Settings.defaultPreviewToolbar

        // Guide and translations.
        check(GuidePage.allCases.count == 8, "the first-run guide has eight pages")
        for lang in ["es", "fr"] {
            let (missing, broken) = Translations.check(lang)
            if !missing.isEmpty, let d = try? JSONSerialization.data(withJSONObject: missing.filter { Translations.dynamicKeys.contains($0) }) {
                print("run-time strings (for Localization/dynamic.json): " + String(decoding: d, as: UTF8.self))
            }
            check(missing.isEmpty && broken.isEmpty, "\(lang): every interface string translated with matching placeholders (missing \(missing.count), broken \(broken.prefix(3)))")
        }
    }
}
