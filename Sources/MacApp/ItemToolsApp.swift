import AVFoundation
import AppKit
import ClipCore
import CoreImage
import Quartz
import SwiftUI

// MARK: M17: item tools (rows 3.26, 7.12, 7.13, 8.17–8.23)

enum ItemTool: String {
    case rename, quickLook, share, webSearch, qrCode, readAloud, largeType, editPicture, compare, compareWithClipboard, joinSideBySide, joinStacked
}

extension AppModel {
    /// The text an item tool works on: the whole text of a text item (not pictures or files).
    func toolText(_ item: ClipItem) -> String? {
        guard item.kind == .text else { return nil }
        guard let t = history.complete(item).plainText, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return t
    }

    /// Row 7.13: counts for the details, worked out once per item and size.
    func stats(_ item: ClipItem) -> TextStats? {
        guard item.kind == .text else { return nil }
        let key = "\(item.id)-\(item.byteCount)"
        if let s = TextStatsCache.values[key] { return s }
        guard let text = history.complete(item).plainText else { return nil }
        let s = TextStats.of(text)
        if TextStatsCache.values.count > 200 { TextStatsCache.values = [:] }
        TextStatsCache.values[key] = s
        return s
    }

    /// The item Compare with Clipboard compares with: the newest item, unless that is this one.
    func clipboardItem(other item: ClipItem) -> ClipItem? {
        guard let first = items.first, first.id != item.id else { return nil }
        return first
    }
}

enum TextStatsCache { static var values: [String: TextStats] = [:] }

/// "1,234 characters · 210 words · 12 lines"
func countsText(_ s: TextStats) -> String {
    let f = NumberFormatter(); f.numberStyle = .decimal
    let n: (Int) -> String = { f.string(from: NSNumber(value: $0)) ?? "\($0)" }
    return [String(format: L(s.characters == 1 ? "%@ character" : "%@ characters"), n(s.characters)),
            String(format: L(s.words == 1 ? "%@ word" : "%@ words"), n(s.words)),
            String(format: L(s.lines == 1 ? "%@ line" : "%@ lines"), n(s.lines))].joined(separator: " · ")
}

/// The windows and players of the item tools, owned by the app controller.
final class ItemToolsHub {
    let model: AppModel
    lazy var compare = CompareState(model: model)
    lazy var picture = PictureEditorState(model: model)
    lazy var qr = QRState()
    lazy var speaker = Speaker()
    let quickLook = QuickLookSource()
    var largeType: LargeTypeWindow?
    var shareAnchor: ShareAnchor?

    init(model: AppModel) { self.model = model }
}

extension AppController {
    func setUpItemTools() {
        model.itemTool = { [weak self] tool, items in self?.run(tool, items) }
    }

    func run(_ tool: ItemTool, _ items: [ClipItem]) {
        guard let first = items.first else { return }
        let hub = itemTools
        let reason = L("work with a secret from your clipboard history")
        switch tool {
        case .rename:
            showRename(first)
        case .quickLook:
            model.afterAuth(for: items, reason) { [weak self] in
                guard let self else { return }
                let urls = first.kind == .file ? first.fileURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
                    : [self.model.writeAsFile(first)].compactMap { $0 }
                guard !urls.isEmpty else { return Hint.show(L("Nothing to show: the file isn't there any more.")) }
                hub.quickLook.show(urls)
            }
        case .share:
            guard !first.isSecret else { return }
            hub.shareAnchor = ShareAnchor.share(shareObjects(first), kind: first.category.rawValue)
        case .webSearch:
            guard !first.isSecret, let text = model.toolText(first) else { return }
            guard let url = WebSearch.url(for: text, engine: model.settings.searchEngine, custom: model.settings.customSearch) else {
                return Hint.show(L("Choose a search engine in Settings › General."))
            }
            System.open(url)
        case .qrCode:
            guard let text = model.toolText(first), QRLimits.fits(text) else { return Hint.show(L("Too long for a QR code.")) }
            model.afterAuth(for: items, reason) { [weak self] in
                guard let self else { return }
                hub.qr.show(text, title: first.displayTitle, hidden: first.isSecret)
                let w = self.window("qr", title: L("QR Code"), content: QRView(state: hub.qr), style: [.titled, .closable])
                w.sharingType = .none
                self.present(w)
            }
        case .readAloud:
            guard !first.isSecret, let text = model.toolText(first) else { return }
            hub.speaker.speak(text, title: first.displayTitle)
            let w = window("speak", title: L("Read Aloud"), content: SpeakerView(speaker: hub.speaker), style: [.titled, .closable])
            w.level = .floating
            hub.speaker.onFinish = { [weak w] in w?.orderOut(nil) }
            present(w)
        case .largeType:
            guard let text = model.toolText(first) else { return }
            model.afterAuth(for: items, reason) { [weak self] in
                guard self != nil else { return }
                if System.selfTest { return System.record("show Large Type \(min(text.count, LargeTypeWindow.maxCharacters))") }
                hub.largeType?.close()
                hub.largeType = LargeTypeWindow.show(text)
            }
        case .editPicture:
            guard first.kind == .image else { return }
            model.afterAuth(for: items, reason) { [weak self] in
                guard let self, hub.picture.load(first) else { return Hint.show(L("This picture can't be read.")) }
                let w = self.window("picture", title: L("Edit Picture"), content: PictureEditorView(state: hub.picture))
                w.contentMinSize = PictureEditorView.minSize
                self.present(w)
            }
        case .compare, .compareWithClipboard:
            let pair: [ClipItem] = tool == .compare ? Array(items.prefix(2)) : [first, model.clipboardItem(other: first)].compactMap { $0 }
            guard pair.count == 2 else { return }
            model.afterAuth(for: pair, reason) { [weak self] in
                guard let self else { return }
                hub.compare.show(pair[0], pair[1])
                let w = self.window("compare", title: L("Compare"), content: CompareView(state: hub.compare))
                w.contentMinSize = CompareView.minSize
                self.present(w)
            }
        case .joinSideBySide, .joinStacked:
            let pictures = items.filter { $0.kind == .image }
            guard pictures.count >= 2 else { return }
            let images = pictures.compactMap { model.history.complete($0).imageData.flatMap(PictureRender.cgImage) }
            guard images.count == pictures.count, let joined = PictureRender.join(images, stacked: tool == .joinStacked),
                  let png = PictureRender.png(joined) else {
                return Hint.show(L("These pictures can't be joined (too large together)."))
            }
            if let item = model.addContents([ClipContent(type: ClipType.png, data: png)], into: nil) {
                historyState.selection = [item.id]
                Hint.show(String(format: L("Joined %d pictures into a new item"), pictures.count))
            }
        }
    }

    /// What goes to the share sheet: the link, the text, the picture or the files.
    func shareObjects(_ item: ClipItem) -> [Any] {
        let full = model.history.complete(item)
        switch item.kind {
        case .file: return item.fileURLs
        case .image: return full.imageData.flatMap { NSImage(data: $0) }.map { [$0] } ?? []
        case .text:
            let text = full.plainText ?? ""
            if item.category == .link, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme != nil { return [url] }
            return [text]
        }
    }
}

// MARK: Quick Look (row 7.12)

final class QuickLookSource: NSObject, QLPreviewPanelDataSource {
    private var urls: [URL] = []

    func show(_ urls: [URL]) {
        if System.selfTest { return System.record("quick look \(urls.map(\.lastPathComponent).joined(separator: ", "))") }
        self.urls = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { urls[index] as NSURL }
}

// MARK: Share (row 3.26)

/// A small invisible window under the pointer for the share menu to hang from, closed once a service is chosen.
final class ShareAnchor: NSObject, NSSharingServicePickerDelegate, @unchecked Sendable {
    private var window: NSWindow?

    static func share(_ objects: [Any], kind: String) -> ShareAnchor? {
        if System.selfTest { System.record("share \(kind) (\(objects.count))"); return nil }
        guard !objects.isEmpty else { return nil }
        let a = ShareAnchor()
        let p = NSEvent.mouseLocation
        let w = NSWindow(contentRect: NSRect(x: p.x, y: p.y - 1, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.level = .popUpMenu; w.isReleasedWhenClosed = false
        w.orderFrontRegardless()
        a.window = w
        let picker = NSSharingServicePicker(items: objects)
        picker.delegate = a
        NSApp.activate(ignoringOtherApps: true)
        picker.show(relativeTo: w.contentView!.bounds, of: w.contentView!, preferredEdge: .minY)
        return a
    }

    nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        DispatchQueue.main.async { self.window?.orderOut(nil); self.window = nil }
    }
}

// MARK: Read aloud (row 8.21)

@Observable final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    var title = ""
    var total = 1
    var spoken = 0
    var paused = false
    var speaking = false
    @ObservationIgnored var onFinish: () -> Void = {}
    @ObservationIgnored private lazy var synth: AVSpeechSynthesizer = {
        let s = AVSpeechSynthesizer(); s.delegate = self; return s
    }()
    static let maxCharacters = 100_000

    func speak(_ text: String, title: String) {
        let t = String(text.prefix(Self.maxCharacters))
        self.title = title; total = max(1, (t as NSString).length); spoken = 0; paused = false; speaking = true
        if System.selfTest { return System.record("speak \(t.count) characters") }
        synth.stopSpeaking(at: .immediate)
        synth.speak(AVSpeechUtterance(string: t))
    }

    func togglePause() {
        paused.toggle()
        if System.selfTest { return System.record(paused ? "speak pause" : "speak resume") }
        if paused { synth.pauseSpeaking(at: .word) } else { synth.continueSpeaking() }
    }

    func stop() {
        speaking = false; paused = false
        if System.selfTest { return System.record("speak stop") }
        synth.stopSpeaking(at: .immediate)
        onFinish()
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.spoken = range.location + range.length }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.speaking = false; self.spoken = self.total; self.onFinish() }
    }
}

// MARK: Large Type (row 8.22)

final class LargeTypeWindow: NSWindow {
    static let maxCharacters = 2000

    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) { close() }
    override func mouseDown(with event: NSEvent) { close() }
    override func resignKey() { super.resignKey(); close() }

    static func show(_ text: String) -> LargeTypeWindow {
        let shown = text.count > maxCharacters ? String(text.prefix(maxCharacters)) + "…" : text
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
        let w = LargeTypeWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.level = .statusBar; w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.sharingType = .none
        let box = NSSize(width: screen.frame.width * 0.9 - 80, height: screen.frame.height * 0.8 - 80)
        w.contentView = NSHostingView(rootView: LargeTypeView(text: shown, size: largeTypeFontSize(shown, fitting: box)))
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        return w
    }
}

/// The largest font size (12–240 pt) at which the text fits the box, wrapping long lines.
func largeTypeFontSize(_ text: String, fitting box: NSSize) -> CGFloat {
    var lo: CGFloat = 12, hi: CGFloat = 240
    func fits(_ size: CGFloat) -> Bool {
        let r = (text as NSString).boundingRect(with: NSSize(width: box.width, height: .greatestFiniteMagnitude),
                                                options: [.usesLineFragmentOrigin],
                                                attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)])
        // A single word wider than the box would be broken mid-word: count that as not fitting.
        let widest = text.split(whereSeparator: \.isWhitespace).map {
            (String($0) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]).width
        }.max() ?? 0
        return r.height <= box.height && (widest <= box.width || size <= 12)
    }
    if fits(hi) { return hi }
    for _ in 0..<12 {
        let mid = (lo + hi) / 2
        if fits(mid) { lo = mid } else { hi = mid }
    }
    return lo.rounded(.down)
}

struct LargeTypeView: View {
    let text: String
    let size: CGFloat
    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
            Text(text)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(40)
                .background(RoundedRectangle(cornerRadius: 24).fill(Color.black.opacity(0.85)))
                .padding(40)
                .accessibilityLabel(text)
        }
        .accessibilityAddTraits(.isModal)
    }
}

// MARK: Pictures (rows 8.17, 8.20, 8.23)

enum PictureRender {
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func cgImage(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func png(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func context(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// The pixels, 4 bytes each (RGBA), the top row first.
    static func rgba(_ image: CGImage, width: Int? = nil, height: Int? = nil) -> [UInt8]? {
        let w = width ?? image.width, h = height ?? image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            // Drawn at the top left, so pictures of different sizes line up there.
            ctx.draw(image, in: CGRect(x: 0, y: h - image.height, width: image.width, height: image.height))
            return true
        }
        return ok ? buf : nil
    }

    static func image(fromRGBA buf: [UInt8], width w: Int, height h: Int) -> CGImage? {
        var copy = buf
        return copy.withUnsafeMutableBytes { raw -> CGImage? in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }

    static func apply(_ steps: [PictureStep], to image: CGImage) -> CGImage? {
        var current: CGImage? = image
        for step in steps {
            guard let img = current else { return nil }
            current = apply(step, to: img)
        }
        return current
    }

    static func apply(_ step: PictureStep, to img: CGImage) -> CGImage? {
        let w = img.width, h = img.height
        let (nw, nh) = step.size(from: w, h)
        switch step {
        case .crop(let r):
            guard let c = r.clamped(width: w, height: h) else { return img }
            return img.cropping(to: CGRect(x: c.x, y: c.y, width: c.width, height: c.height))
        case .grayscale:
            let ci = CIImage(cgImage: img).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            return CIContext().createCGImage(ci, from: CGRect(x: 0, y: 0, width: w, height: h))
        default:
            guard let ctx = context(nw, nh) else { return nil }
            ctx.interpolationQuality = .high
            let fw = CGFloat(w), fh = CGFloat(h)
            switch step {
            case .rotate(let q):
                switch (q % 4 + 4) % 4 {
                case 1: ctx.concatenate(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: fw))
                case 2: ctx.concatenate(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: fw, ty: fh))
                case 3: ctx.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: fh, ty: 0))
                default: break
                }
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: fw, height: fh))
            case .flipHorizontal:
                ctx.concatenate(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: fw, ty: 0))
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: fw, height: fh))
            case .flipVertical:
                ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: fh))
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: fw, height: fh))
            default:
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: nw, height: nh))
            }
            return ctx.makeImage()
        }
    }

    /// Row 8.17: the pictures side by side or stacked, centred across, on a clear background.
    static func join(_ images: [CGImage], stacked: Bool) -> CGImage? {
        guard let layout = PictureJoin.layout(images.map { ($0.width, $0.height) }, stacked: stacked),
              let ctx = context(layout.width, layout.height) else { return nil }
        for (img, f) in zip(images, layout.frames) {
            // Frames are measured from the top; the context counts from the bottom.
            ctx.draw(img, in: CGRect(x: f.x, y: layout.height - f.y - f.height, width: f.width, height: f.height))
        }
        return ctx.makeImage()
    }
}
