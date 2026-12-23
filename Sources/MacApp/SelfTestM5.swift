import AppKit
import ClipCore
import CoreImage
import SwiftUI

extension SelfTest {
    /// M5: Tools window (transform, pick words), chips and smart actions, QR codes read from pictures.
    static func runM5(model: AppModel, controller: AppController, clip: Clipboard) {
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); model.tick() }
        try? model.history.clear(includingPinned: true)
        System.resetRecorded()

        copy("hello world from the tools")
        let item = model.items.first!
        controller.showTools(item, tab: .transform)
        let st = controller.toolsState
        check(System.recorded.contains("show " + L("Tools")) && st.item?.id == item.id, "Transform… opens the Tools window on the item")
        st.transform = .title
        check(st.result == "Hello World From the Tools", "the result updates live")
        st.copy(st.result!)
        check(pb.string(forType: .string) == "Hello World From the Tools" && model.items.first?.plainText == "Hello World From the Tools",
              "Copy puts the result on the clipboard and in the history")
        st.transform = .upper
        st.paste(st.result!)
        check(System.recorded.contains("paste") && pb.string(forType: .string) == "HELLO WORLD FROM THE TOOLS", "Paste pastes the result into the previous app")
        let before = model.items.count
        st.transform = .formatJSON
        check(st.result == nil, "JSON tools say when the text isn't JSON")
        st.saveAsItem("saved result")
        check(model.items.count == before + 1, "Save as New Item adds an item")

        controller.showTools(item, tab: .words)
        check(st.tab == .words && st.pieces == ["hello", "world", "from", "the", "tools"], "Pick Words splits into pieces")
        st.togglePiece(4); st.togglePiece(0)
        check(st.pickedText == "hello tools", "picked pieces join in reading order")
        st.separator = "\n"
        check(st.pickedText == "hello\ntools", "the separator can change")

        // Secrets ask before the Tools open.
        System.resetRecorded()
        copy("ghp_" + String(repeating: "Qw3eR5", count: 6))
        controller.showTools(model.items.first!, tab: .transform)
        check(System.recorded.contains("auth"), "a secret asks for Touch ID before Tools")

        // Smart actions and chips.
        System.resetRecorded()
        copy("https://example.com/page?utm_source=news")
        let link = model.items.first!
        let actions = SmartActions.actions(for: link, settings: model.settings)
        actions.first { $0.title == L("Open Link") }?.run()
        actions.first { $0.title == L("Add to Reading List") }?.run()
        check(System.recorded.contains("open https://example.com/page?utm_source=news") && System.recorded.contains { $0.hasPrefix("reading list") },
              "a link offers Open Link and Add to Reading List")
        model.settings.mapsApp = .google
        SmartActions.actions(kind: .address, text: "1 Infinite Loop, Cupertino", settings: model.settings).first?.run()
        check(System.recorded.contains { $0.hasPrefix("open https://www.google.com/maps") }, "addresses open in the chosen maps app")
        model.settings.mapsApp = .apple
        check(SmartActions.actions(kind: .phone, text: "+1 415 555 0100", settings: model.settings).map(\.title) == [L("Call"), L("FaceTime"), L("Message")],
              "a phone number offers Call, FaceTime and Message")
        check(TextTransform.useful(for: link.plainText!).contains(.removeTracking), "Remove Tracking is offered for a tracked link")

        // QR codes in pictures are read with the text.
        if let qr = qrPNG("https://grabwell.example/qr") {
            let read = Enrich.readPicture(qr)
            check(read?.contains("QR: https://grabwell.example/qr") == true, "a QR code's link is read from a picture (read: \(read ?? "nothing"))")
        }
        check(Languages.detect("Bonjour tout le monde, comment allez-vous aujourd'hui ?")?.languageCode == .init("fr"), "the language of a text is recognised")

        let tools = NSHostingController(rootView: ToolsView(state: st))
        check(tools.sizeThatFits(in: CGSize(width: 680, height: 100_000)).width <= 680, "Tools fit 680 points")
        System.resetRecorded()
    }

    static func qrPNG(_ text: String) -> Data? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let area = out.extent.insetBy(dx: -40, dy: -40)
        let flat = out.composited(over: CIImage(color: CIColor.white).cropped(to: area))
        guard let cg = CIContext().createCGImage(flat, from: area) else { return nil }
        let bmp = NSBitmapImageRep(cgImage: cg)
        return bmp.representation(using: .png, properties: [:])
    }
}
