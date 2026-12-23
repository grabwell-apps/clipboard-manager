import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M4: secrets masked or refused, concealing, auto-clear, Copy as Secret, Touch ID gates, screen sharing.
    static func runM4(model: AppModel, controller: AppController, clip: Clipboard) {
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); model.tick() }
        func concealed() -> Bool { pb.types?.contains(NSPasteboard.PasteboardType(CaptureRules.privateMarkers[0])) == true }
        try? model.history.clear(includingPinned: true)
        System.resetRecorded()
        let token = "ghp_" + String(repeating: "aB3dE6", count: 6)

        copy(token)
        let secret = model.items.first
        check(secret?.isSecret == true && secret?.displayTitle.contains(token) == false, "a copied token is kept, masked")
        check(concealed(), "the token is marked concealed on the clipboard")
        check(System.recorded.contains("notify Secret concealed"), "a notification says it was concealed (recorded)")
        check(model.autoClearPending, "the auto-clear is started")
        model.runAutoClear()
        check(pb.string(forType: .string) == nil, "the auto-clear empties the clipboard")
        copy("ordinary words")
        model.scheduleAutoClear()
        copy("copied after the secret")
        model.runAutoClear()
        check(pb.string(forType: .string) == "copied after the secret", "the auto-clear leaves a newer copy alone")
        check(Search.run(String(token.suffix(20)), in: model.items, mode: .exact).isEmpty, "searching for the secret's text finds nothing")

        // Pasting a secret asks for Touch ID first and pastes it in full, still concealed.
        System.resetRecorded()
        if let s = secret { _ = model.pick(s, action: .copy) }
        check(System.recorded.contains("auth") && pb.string(forType: .string) == token && concealed(), "a secret pick asks first, then copies it concealed")
        let row = model.shownTitle(secret!)
        check(!row.contains(token), "rows show the masked title")
        check(!model.isRevealed(secret!), "the secret starts masked")
        model.reveal(secret!)
        check(model.isRevealed(secret!), "Reveal shows it after Touch ID")
        model.hide(secret!)
        check(!model.isRevealed(secret!), "Hide masks it again")

        // Refuse mode: not kept, counted, and "Keep ones like this".
        model.settings.keepSecretsMasked = false
        let before = model.items.count
        copy("sk_live_" + String(repeating: "Zq9", count: 9))
        check(model.items.count == before && !model.secretRefusalList.isEmpty, "with “don't keep” a secret is refused and counted")
        if let kind = model.secretRefusalList.first?.kind { model.allowKind(kind) }
        copy("sk_live_" + String(repeating: "Wp8", count: 9))
        check(model.items.count == before + 1 && model.secretRefusalList.isEmpty, "Keep Ones Like This lets that kind through")
        model.settings.keepSecretsMasked = true
        model.allowedSecretKinds = []

        // A password app's single line counts as a secret.
        model.settings.detectSecrets = true
        let fromApp = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data("correct horse".utf8))], application: "com.apple.Passwords")
        check(SecretDetector.classify(fromApp, application: "com.apple.Passwords", settings: model.settings, allowed: []) != nil, "a line from Passwords is treated as a secret")

        // Conceal now and Copy as Secret.
        copy("my plain pin 4321")
        model.concealClipboardNow()
        check(concealed() && model.items.first?.isSecret == true, "Conceal Clipboard Now masks the current item")
        model.copyAsSecret("hunter2-is-not-a-password")
        check(pb.string(forType: .string) == "hunter2-is-not-a-password" && concealed() && model.items.first?.isSecret == true,
              "Copy as Secret copies concealed and keeps it masked")
        let service = SecretService(model: model)
        let spb = NSPasteboard(name: NSPasteboard.Name("app.grabwell.clipboard.selftest.service"))
        spb.clearContents(); spb.setString("via-services-menu", forType: .string)
        var err: NSString?
        withUnsafeMutablePointer(to: &err) { service.copyAsSecret(spb, userData: nil, error: AutoreleasingUnsafeMutablePointer($0)) }
        check(pb.string(forType: .string) == "via-services-menu" && err == nil, "the Services menu item copies as a secret")
        spb.releaseGlobally()

        // Exports leave secrets out; dragging gives no content.
        let rows = Export.rows(model)
        check(!rows.contains { ($0.text ?? "").contains("hunter2") }, "library exports leave secret text out")
        check(ItemDrag.provider(model.items.first!, model: model).registeredTypeIdentifiers == [ItemDrag.idType], "a secret can't be dragged out")
        System.resetRecorded()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gwc-m4-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Export.item(model.items.first!, model: model, into: dir)
        check(System.recorded.contains("auth"), "exporting a secret asks first")
        try? FileManager.default.removeItem(at: dir)

        // Paste All with a secret asks once.
        System.resetRecorded()
        let popup = PopupController(model: model)
        popup.paste = {}
        popup.multi.pasteAll(Array(model.items.prefix(2)), plain: false, remove: false)
        check(System.recorded.filter { $0 == "auth" }.count == 1, "Paste All with secrets asks once")

        // Screen sharing hides contents.
        ScreenShare.forced = true
        model.updateSharing()
        check(model.contentHidden && model.shownTitle(model.items.last!).contains(L("hidden while your screen is shared")), "sharing the screen hides row contents")
        ScreenShare.forced = false
        model.updateSharing()
        check(!model.contentHidden, "contents come back when sharing stops")
        ScreenShare.forced = nil

        // Private copies from other apps are skipped and counted.
        pb.clearContents()
        pb.setString("from a password manager", forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType(CaptureRules.privateMarkers[0]))
        model.tick()
        check(model.privacySkips.values.reduce(0, +) >= 1 && model.items.first?.plainText != "from a password manager", "concealed copies are skipped and counted")

        // Ask before a single delete in the window.
        System.resetRecorded()
        let st = HistoryWindowState(model: model)
        let n = model.items.count
        st.deleteWithCount([model.items.first!.id])
        check(System.recorded.contains { $0.hasPrefix("ask Delete “") } && model.items.count == n - 1, "a single delete in the window asks first")

        let privacy = NSHostingController(rootView: PrivacyPane(model: model).padding(20))
        check(privacy.sizeThatFits(in: CGSize(width: 560, height: 100_000)).width <= 560, "Privacy settings fit 560 points")
        check(PrivacyPane.networkUse(model.settings).contains(L("Nothing goes online")), "Check Network Use reports nothing online by default")
    }
}
