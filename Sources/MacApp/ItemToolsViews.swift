import AppKit
import ClipCore
import CoreImage
import SwiftUI

// MARK: QR code (row 8.18)

@Observable final class QRState {
    var text = ""
    var title = ""
    var hidden = false
    var image: CGImage?

    func show(_ text: String, title: String, hidden: Bool) {
        self.text = text; self.title = title; self.hidden = hidden
        image = Self.make(text)
    }

    /// A QR code with medium error correction, scaled up without blurring.
    static func make(_ text: String, scale: CGFloat = 10) -> CGImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }
}

struct QRView: View {
    let state: QRState

    var body: some View {
        VStack(spacing: 12) {
            if let img = state.image {
                Image(decorative: img, scale: 1).interpolation(.none).resizable().aspectRatio(1, contentMode: .fit)
                    .frame(width: 280, height: 280)
                    .padding(10).background(Color.white)
                    .accessibilityLabel(L("QR code"))
            }
            Text(state.hidden ? L("A secret") : RowText.make(state.title, specialSymbols: false, limit: 80))
                .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            Text(L("Point a phone's camera at the code to read it."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L("Copy Picture")) {
                    guard let img = state.image, let png = PictureRender.png(img) else { return }
                    if System.selfTest { return System.record("copy QR picture") }
                    let pb = NSPasteboard.general
                    pb.clearContents(); pb.setData(png, forType: .png)
                    Hint.show(L("Copied"))
                }
                .disabled(state.image == nil)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}

// MARK: Read aloud (row 8.21)

struct SpeakerView: View {
    let speaker: Speaker

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(RowText.make(speaker.title, specialSymbols: false, limit: 60)).font(.headline).lineLimit(1)
            ProgressView(value: Double(min(speaker.spoken, speaker.total)), total: Double(speaker.total))
            HStack {
                Text(L("The voice is the one chosen in System Settings › Accessibility › Spoken Content."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(speaker.paused ? L("Resume") : L("Pause")) { speaker.togglePause() }.disabled(!speaker.speaking)
                Button(L("Stop")) { speaker.stop() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 420)
    }
}

// MARK: Edit picture (row 8.23)

@Observable final class PictureEditorState {
    let model: AppModel
    var item: ClipItem?
    var original: CGImage?
    var steps: [PictureStep] = [] { didSet { render() } }
    var shown: CGImage?
    var cropping = false
    /// The crop rectangle in pixels of the picture as shown (top left based), while cropping.
    var cropRect: PixelRect?
    var resizeWidth = 0
    var resizeHeight = 0
    var keepProportions = true
    var resizing = false

    init(model: AppModel) { self.model = model }

    func load(_ item: ClipItem) -> Bool {
        guard let d = model.history.complete(item).imageData, let img = PictureRender.cgImage(d) else { return false }
        self.item = item; original = img; cropping = false; cropRect = nil
        steps = []
        return true
    }

    var size: (Int, Int) { original.map { PictureEdit.size(of: steps, from: $0.width, $0.height) } ?? (0, 0) }

    func render() {
        guard let original else { shown = nil; return }
        shown = steps.isEmpty ? original : PictureRender.apply(steps, to: original)
    }

    func add(_ step: PictureStep) {
        steps = PictureEdit.adding(step, to: steps)
        cropping = false; cropRect = nil
    }

    func applyCrop() {
        guard let r = cropRect, r.width >= 1, r.height >= 1 else { return }
        add(.crop(r))
    }

    func startResize() {
        (resizeWidth, resizeHeight) = size
        resizing = true
    }

    func applyResize() {
        resizing = false
        let w = min(max(1, resizeWidth), PictureEdit.maxSide), h = min(max(1, resizeHeight), PictureEdit.maxSide)
        guard (w, h) != size else { return }
        add(.resize(width: w, height: h))
    }

    func undo() { if !steps.isEmpty { steps.removeLast() } }

    var png: Data? { shown.flatMap(PictureRender.png) }

    /// Keeps the result as a new item; the original stays as it was.
    @discardableResult
    func saveAsNew() -> ClipItem? {
        guard let png, let item = model.addContents([ClipContent(type: ClipType.png, data: png)], into: nil) else { return nil }
        Hint.show(L("Saved as a new item"))
        return item
    }

    func copy() {
        guard let png else { return }
        model.clipboard.write(ClipItem(contents: [ClipContent(type: ClipType.png, data: png)]))
        Hint.show(L("Copied"))
    }
}

struct PictureEditorView: View {
    @Bindable var state: PictureEditorState
    static let minSize = NSSize(width: 640, height: 480)

    var body: some View {
        VStack(spacing: 0) {
            toolbar.padding(10)
            Divider()
            canvas.frame(maxWidth: .infinity, maxHeight: .infinity).padding(16)
            Divider()
            footer.padding(10)
        }
        .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
    }

    var toolbar: some View {
        HStack(spacing: 6) {
            tool("rotate.left", L("Rotate Left")) { state.add(.rotate(3)) }
            tool("rotate.right", L("Rotate Right")) { state.add(.rotate(1)) }
            tool("arrow.left.and.right.righttriangle.left.righttriangle.right", L("Flip Horizontally")) { state.add(.flipHorizontal) }
            tool("arrow.up.and.down.righttriangle.up.righttriangle.down", L("Flip Vertically")) { state.add(.flipVertical) }
            tool("circle.lefthalf.filled", L("Black and White")) { state.add(.grayscale) }
            Divider().frame(height: 18)
            Toggle(isOn: Binding(get: { state.cropping }, set: { state.cropping = $0; state.cropRect = nil })) {
                Label(L("Crop"), systemImage: "crop")
            }
            .toggleStyle(.button).help(L("Drag over the picture to choose what to keep"))
            Button { state.startResize() } label: { Label(L("Resize…"), systemImage: "arrow.up.left.and.arrow.down.right") }
                .popover(isPresented: $state.resizing) { ResizeForm(state: state) }
            Spacer()
            Button { state.undo() } label: { Label(L("Undo"), systemImage: "arrow.uturn.backward") }
                .disabled(state.steps.isEmpty).keyboardShortcut("z")
            Button(L("Start Again")) { state.steps = [] }.disabled(state.steps.isEmpty)
        }
        .labelStyle(.titleAndIcon)
    }

    func tool(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }.help(title).accessibilityLabel(title)
    }

    var canvas: some View {
        GeometryReader { geo in
            if let img = state.shown {
                let fit = fitted(img, in: geo.size)
                ZStack(alignment: .topLeading) {
                    Image(decorative: img, scale: 1).resizable().frame(width: fit.width, height: fit.height)
                        .background(Checkerboard())
                    if state.cropping, let r = state.cropRect {
                        let k = fit.width / CGFloat(img.width)
                        Rectangle().stroke(Color.accentColor, lineWidth: 2)
                            .background(Color.accentColor.opacity(0.12))
                            .frame(width: CGFloat(abs(r.width)) * k, height: CGFloat(abs(r.height)) * k)
                            .offset(x: CGFloat(min(r.x, r.x + r.width)) * k, y: CGFloat(min(r.y, r.y + r.height)) * k)
                    }
                }
                .frame(width: fit.width, height: fit.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2).onChanged { g in
                    guard state.cropping else { return }
                    let k = CGFloat(img.width) / fit.width
                    let x0 = Int(g.startLocation.x * k), y0 = Int(g.startLocation.y * k)
                    let r = PixelRect(x: x0, y: y0, width: Int(g.location.x * k) - x0, height: Int(g.location.y * k) - y0)
                    state.cropRect = r.clamped(width: img.width, height: img.height)
                })
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
    }

    func fitted(_ img: CGImage, in box: CGSize) -> CGSize {
        let k = min(1, min(box.width / CGFloat(max(1, img.width)), box.height / CGFloat(max(1, img.height))))
        return CGSize(width: CGFloat(img.width) * k, height: CGFloat(img.height) * k)
    }

    var footer: some View {
        HStack {
            let (w, h) = state.size
            Text(String(format: L("%d × %d pixels"), w, h)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            if state.cropping {
                Text(state.cropRect.map { String(format: L("Keep %d × %d"), $0.width, $0.height) } ?? L("Drag over the picture"))
                    .font(.callout)
                Button(L("Crop")) { state.applyCrop() }.disabled(state.cropRect == nil).keyboardShortcut(.defaultAction)
            }
            Spacer()
            Button(L("Copy")) { state.copy() }
            Button(L("Save as New Item")) { state.saveAsNew() }
                .keyboardShortcut(state.cropping ? nil : .defaultAction)
                .help(L("Adds the edited picture to the history; the original stays as it was"))
        }
    }
}

private struct ResizeForm: View {
    @Bindable var state: PictureEditorState

    var body: some View {
        let (w0, h0) = state.size
        Form {
            TextField(L("Width:"), value: Binding(get: { state.resizeWidth }, set: {
                state.resizeWidth = $0
                if state.keepProportions { state.resizeHeight = PictureEdit.proportional(w0, h0, newWidth: $0) }
            }), format: .number)
            TextField(L("Height:"), value: Binding(get: { state.resizeHeight }, set: {
                state.resizeHeight = $0
                if state.keepProportions { state.resizeWidth = PictureEdit.proportional(h0, w0, newWidth: $0) }
            }), format: .number)
            Toggle(L("Keep proportions"), isOn: $state.keepProportions)
            HStack {
                ForEach([25, 50, 200], id: \.self) { p in
                    Button("\(p) %") { state.resizeWidth = max(1, w0 * p / 100); state.resizeHeight = max(1, h0 * p / 100) }
                }
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { state.resizing = false }.keyboardShortcut(.cancelAction)
                Button(L("Resize")) { state.applyResize() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}

/// The grey and white squares behind a picture's clear parts.
struct Checkerboard: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 8
            for row in 0..<Int(size.height / s + 1) {
                for col in 0..<Int(size.width / s + 1) where (row + col) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: CGFloat(col) * s, y: CGFloat(row) * s, width: s, height: s)), with: .color(.gray.opacity(0.18)))
                }
            }
        }
    }
}

// MARK: Compare (row 8.20)

@Observable final class CompareState {
    let model: AppModel
    var left: ClipItem?
    var right: ClipItem?
    var ignoreSpaces = false { didSet { recompute() } }
    var sideBySide = true
    var diff: TextDiff?
    var current = 0
    var scrollTarget: Int?
    // Pictures
    var leftImage: CGImage?
    var rightImage: CGImage?
    var differenceImage: CGImage?
    var pixels: PixelDiff.Result?
    var problem: String?

    init(model: AppModel) { self.model = model }

    func show(_ a: ClipItem, _ b: ClipItem) {
        left = a; right = b; current = 0
        recompute()
    }

    func swap() { (left, right) = (right, left); recompute() }

    /// What a non-picture item is compared as: its text, the text read from a picture, or its file paths.
    func text(_ item: ClipItem) -> String? {
        let full = model.history.complete(item)
        switch item.kind {
        case .text: return full.plainText
        case .file: return item.fileURLs.map { $0.isFileURL ? $0.path : $0.absoluteString }.joined(separator: "\n")
        case .image: return item.imageText
        }
    }

    func recompute() {
        diff = nil; leftImage = nil; rightImage = nil; differenceImage = nil; pixels = nil; problem = nil
        guard let a = left, let b = right else { return }
        if a.kind == .image, b.kind == .image {
            comparePictures(a, b)
        } else if let x = text(a), let y = text(b) {
            diff = TextDiff.compare(x, y, ignoringSpaces: ignoreSpaces)
        } else {
            problem = L("These two can't be compared: one is a picture with no text read from it.")
        }
        current = 0
    }

    func comparePictures(_ a: ClipItem, _ b: ClipItem) {
        guard let x = model.history.complete(a).imageData.flatMap(PictureRender.cgImage),
              let y = model.history.complete(b).imageData.flatMap(PictureRender.cgImage) else {
            problem = L("These pictures can't be read."); return
        }
        leftImage = x; rightImage = y
        let w = max(x.width, y.width), h = max(x.height, y.height)
        guard w * h <= 40_000_000, let pa = PictureRender.rgba(x, width: w, height: h), let pb = PictureRender.rgba(y, width: w, height: h),
              let result = PixelDiff.compare(pa, pb, width: w, height: h) else {
            problem = L("These pictures are too large to compare."); return
        }
        pixels = result
        // The first picture faded, with the pixels that differ in red.
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for p in 0..<(w * h) {
            let o = p * 4
            if result.mask[p] {
                out[o] = 230; out[o + 1] = 40; out[o + 2] = 40; out[o + 3] = 255
            } else {
                let grey = UInt8((Int(pa[o]) + Int(pa[o + 1]) + Int(pa[o + 2])) / 3 / 3 + 170)
                out[o] = grey; out[o + 1] = grey; out[o + 2] = grey; out[o + 3] = 255
            }
        }
        differenceImage = PictureRender.image(fromRGBA: out, width: w, height: h)
    }

    func go(_ delta: Int) {
        guard let d = diff, !d.differences.isEmpty else { return }
        current = (current + delta + d.differences.count) % d.differences.count
        scrollTarget = d.differences[current]
    }

    var summary: String {
        if let problem { return problem }
        if let p = pixels {
            if p.differing == 0 { return L("The pictures are the same.") }
            let pct = p.share * 100
            return String(format: L("%@ of the pixels differ."), pct < 0.1 ? "<0.1 %" : String(format: "%.1f %%", pct))
        }
        guard let d = diff else { return "" }
        if d.isSame { return ignoreSpaces ? L("The same, apart from spaces.") : L("The texts are the same.") }
        return String(format: L("%d differences: %d lines changed, %d removed, %d added"), d.differences.count, d.changed, d.removed, d.added)
    }
}

struct CompareView: View {
    @Bindable var state: CompareState
    static let minSize = NSSize(width: 760, height: 460)

    var body: some View {
        VStack(spacing: 0) {
            header.padding(10)
            Divider()
            if state.pixels != nil || state.leftImage != nil {
                pictures
            } else if let d = state.diff {
                lines(d)
            } else {
                Text(state.summary).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                name(state.left, color: .red)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                name(state.right, color: .green)
                Spacer()
                Button { state.swap() } label: { Label(L("Swap"), systemImage: "arrow.left.arrow.right") }
            }
            HStack {
                Text(state.summary).font(.callout).foregroundStyle(.secondary)
                Spacer()
                if state.diff != nil {
                    Toggle(L("Ignore spaces"), isOn: $state.ignoreSpaces)
                    Picker("", selection: $state.sideBySide) {
                        Text(L("Side by Side")).tag(true)
                        Text(L("One List")).tag(false)
                    }
                    .pickerStyle(.segmented).fixedSize().labelsHidden()
                    Button { state.go(-1) } label: { Image(systemName: "chevron.up") }
                        .help(L("Previous Difference")).keyboardShortcut(.upArrow, modifiers: [.command])
                        .disabled(state.diff?.isSame ?? true)
                    Button { state.go(1) } label: { Image(systemName: "chevron.down") }
                        .help(L("Next Difference")).keyboardShortcut(.downArrow, modifiers: [.command])
                        .disabled(state.diff?.isSame ?? true)
                }
            }
        }
    }

    func name(_ item: ClipItem?, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color.opacity(0.7)).frame(width: 8, height: 8)
            Text(item.map { it in
                let t = RowText.make(it.displayTitle, specialSymbols: false, limit: 40)
                return t.trimmingCharacters(in: .whitespaces).isEmpty ? L(it.category.title) : t
            } ?? "").lineLimit(1)
        }
    }

    func lines(_ d: TextDiff) -> some View {
        GeometryReader { geo in
            let half = max(200, (geo.size.width - 1) / 2)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(d.rows.enumerated()), id: \.offset) { n, row in
                            Group {
                                if state.sideBySide {
                                    HStack(alignment: .top, spacing: 0) {
                                        cell(row.leftNumber, row.left, row.kind == .same || row.kind == .added ? nil : Color.red).frame(width: half)
                                        Divider()
                                        cell(row.rightNumber, row.right, row.kind == .same || row.kind == .removed ? nil : Color.green).frame(width: half)
                                    }
                                    .fixedSize(horizontal: false, vertical: true)
                                } else {
                                    VStack(alignment: .leading, spacing: 0) {
                                        if row.kind == .same {
                                            cell(row.leftNumber, row.left, nil, mark: " ")
                                        } else {
                                            if row.leftNumber != nil { cell(row.leftNumber, row.left, .red, mark: "−") }
                                            if row.rightNumber != nil { cell(row.rightNumber, row.right, .green, mark: "+") }
                                        }
                                    }
                                }
                            }
                            .id(n)
                            .overlay(alignment: .leading) {
                                if d.differences.indices.contains(state.current), d.differences[state.current] == n {
                                    Rectangle().fill(Color.accentColor).frame(width: 3)
                                }
                            }
                        }
                    }
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(.vertical, 6)
                }
                .onChange(of: state.scrollTarget) {
                    if let t = state.scrollTarget { withAnimation { proxy.scrollTo(t, anchor: .center) }; state.scrollTarget = nil }
                }
            }
        }
    }

    /// One side of a row: its line number and the line (wrapped), with the changed words marked. A side with no
    /// line is grey and as tall as the other side.
    func cell(_ number: Int?, _ segments: [DiffSegment], _ tint: Color?, mark: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(number.map(String.init) ?? " ").foregroundStyle(.tertiary).frame(width: 40, alignment: .trailing)
            if let mark { Text(mark).foregroundStyle(tint ?? .secondary) }
            Text(attributed(segments, tint)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6).padding(.vertical, 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(number == nil ? Color.secondary.opacity(0.06) : (tint?.opacity(0.10) ?? .clear))
    }

    func attributed(_ segments: [DiffSegment], _ tint: Color?) -> AttributedString {
        var out = AttributedString()
        if segments.allSatisfy({ $0.text.isEmpty }) { return AttributedString(" ") }
        for s in segments {
            var a = AttributedString(s.text)
            if s.changed, let tint, segments.count > 1 { a.backgroundColor = tint.opacity(0.35) }
            out += a
        }
        return out
    }

    var pictures: some View {
        HStack(spacing: 12) {
            picture(state.leftImage, L("First"))
            picture(state.rightImage, L("Second"))
            picture(state.differenceImage, L("Differences in red"))
        }
        .padding(12)
    }

    func picture(_ img: CGImage?, _ title: String) -> some View {
        VStack(spacing: 6) {
            if let img {
                Image(decorative: img, scale: 1).resizable().aspectRatio(contentMode: .fit)
                    .background(Checkerboard())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(String(format: L("%d × %d pixels"), img.width, img.height)).font(.caption).foregroundStyle(.secondary)
            } else {
                Spacer()
            }
            Text(title).font(.callout)
        }
        .frame(maxWidth: .infinity)
    }
}
