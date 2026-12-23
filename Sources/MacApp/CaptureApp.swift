import AppKit
import ClipCore
import SwiftUI

// MARK: M19: capture and preview: kept file copies (1.24), screenshots (1.27, 15.35), Emoji & Symbols (2.27),
// the copy preview (7.15), rich rows and GIFs (7.14), row title length (7.16), missing files (7.17), and pictures
// from an iPhone or iPad (14.4).

extension AppModel {
    /// Row 1.24: adds copies of the item's files when they are regular files and together fit the size limit.
    func keepFileCopies(_ item: inout ClipItem) {
        let fm = FileManager.default
        let urls = item.fileURLs.filter(\.isFileURL)
        guard !urls.isEmpty, urls.count == item.fileURLs.count else { return }
        let sizes: [Int?] = urls.map { url in
            guard let a = try? fm.attributesOfItem(atPath: url.path), a[.type] as? FileAttributeType == .typeRegular else { return nil }
            return (a[.size] as? NSNumber)?.intValue
        }
        guard KeptFiles.fits(sizes: sizes, limitMB: settings.keepFileMB) else { return }
        var entries: [KeptFiles.Entry] = []
        for url in urls {
            guard let d = try? Data(contentsOf: url) else { return }
            entries.append(.init(name: url.lastPathComponent, data: d))
        }
        item.contents.removeAll { $0.type == ClipType.keptFiles }
        item.contents.append(ClipContent(type: ClipType.keptFiles, data: KeptFiles.pack(entries)))
    }

    /// Row 7.17: every file of a file copy has been moved or deleted.
    func filesGone(_ item: ClipItem) -> Bool {
        item.kind == .file && item.filesGone { FileManager.default.fileExists(atPath: $0) }
    }

    /// Whether the item holds kept copies of its files (without loading the full contents of a large item).
    func hasKeptFiles(_ item: ClipItem) -> Bool {
        item.contents.contains { $0.type == ClipType.keptFiles } || (item.kind == .file && !history.complete(item).keptFiles.isEmpty)
    }

    /// Writes the kept copies to a folder in Shared Files (cleaned up like Copy as File) and returns the item
    /// pointing at them; nil when there are none.
    func restoreKeptFiles(_ item: ClipItem) -> ClipItem? {
        let entries = item.keptFiles
        guard !entries.isEmpty else { return nil }
        let folder = AppPaths.sharedFiles.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var used = Set<String>()
        var urls: [URL] = []
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for e in entries {
                var name = KeptFiles.safeName(e.name)
                var n = 2
                let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
                while used.contains(name.lowercased()) { name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"; n += 1 }
                used.insert(name.lowercased())
                let url = folder.appendingPathComponent(name)
                try e.data.write(to: url)
                urls.append(url)
            }
        } catch {
            report(error)
            return nil
        }
        var restored = item
        restored.contents = urls.map { ClipContent(type: ClipType.fileURL, data: Data($0.absoluteString.utf8)) }
        return restored
    }

    /// Row 7.16: the row title, cut to the length chosen in Settings.
    func rowTitle(_ item: ClipItem) -> String { RowTitle.limit(shownTitle(item), to: settings.rowTitleLength) }

    /// Row 2.27: the Character Viewer, over the app the popup was opened from.
    func showEmojiPalette() {
        if System.selfTest { System.record("emoji palette"); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.orderFrontCharacterPalette(nil) }
    }
}

// MARK: Rich rows and GIFs (row 7.14)

enum RichRows {
    private static var cache: [String: AttributedString] = [:]

    /// The first line of the item's formatted text, keeping bold, italics, underline, strikethrough and colour
    /// (black, white and greys are left to the row's own colour so they stay readable). nil: no formatted text.
    static func firstLine(_ item: ClipItem, limit: Int) -> AttributedString? {
        guard !item.isSecret, item.customTitle == nil, let rtf = item.data(ClipType.rtf) else { return nil }
        let key = "\(item.id):\(item.fingerprint):\(limit)"
        if let c = cache[key] { return c }
        guard let ns = NSAttributedString(rtf: rtf, documentAttributes: nil), ns.length > 0 else { return nil }
        let s = ns.string as NSString
        var end = s.rangeOfCharacter(from: .newlines).location
        if end == NSNotFound { end = s.length }
        end = min(end, limit > 0 ? limit : 300)
        guard end > 0 else { return nil }
        var out = AttributedString()
        ns.enumerateAttributes(in: NSRange(location: 0, length: end)) { attrs, range, _ in
            var part = AttributedString(s.substring(with: range).replacingOccurrences(of: "\t", with: " "))
            if let f = attrs[.font] as? NSFont {
                let traits = f.fontDescriptor.symbolicTraits
                var intent: InlinePresentationIntent = []
                if traits.contains(.bold) { intent.insert(.stronglyEmphasized) }
                if traits.contains(.italic) { intent.insert(.emphasized) }
                if !intent.isEmpty { part.inlinePresentationIntent = intent }
            }
            if (attrs[.underlineStyle] as? Int ?? 0) != 0 { part.underlineStyle = .single }
            if (attrs[.strikethroughStyle] as? Int ?? 0) != 0 { part.strikethroughStyle = .single }
            if let c = (attrs[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB), max(c.redComponent, c.greenComponent, c.blueComponent) - min(c.redComponent, c.greenComponent, c.blueComponent) > 0.12 {
                part.foregroundColor = Color(nsColor: c)
            }
            out += part
        }
        if limit > 0, s.length > limit, end == limit { out += AttributedString("…") }
        if cache.count > 500 { cache.removeAll() }
        cache[key] = out
        return out
    }
}

/// A picture that plays when it is animated (GIFs).
struct AnimatedPicture: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> NSImageView {
        let v = NSImageView()
        v.imageScaling = .scaleProportionallyDown
        v.animates = true
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        v.image = NSImage(data: data)
        v.setAccessibilityLabel(L("Animated picture"))
        return v
    }

    func updateNSView(_ v: NSImageView, context: Context) {
        guard context.coordinator.data != data else { return }
        v.image = NSImage(data: data)
        context.coordinator.data = data
    }

    func makeCoordinator() -> Holder { Holder(data: data) }
    final class Holder { var data: Data; init(data: Data) { self.data = data } }
}

/// The mark for a file copy whose files were moved or deleted (row 7.17).
struct MissingFilesMark: View {
    let kept: Bool
    var body: some View {
        Image(systemName: kept ? "doc.badge.clock" : "exclamationmark.triangle")
            .foregroundStyle(kept ? Color.secondary : Color.orange)
            .font(.caption)
            .help(kept ? L("The files were moved or deleted; the copies kept with this item will be pasted.")
                       : L("The files were moved or deleted."))
            .accessibilityLabel(kept ? L("Files gone, copies kept") : L("Files gone"))
    }
}

// MARK: The copy preview (row 7.15)

/// A small panel in the top-right corner that shows each new copy for a few seconds.
final class CopyPreviewPanel {
    private var panel: NSPanel?
    private var timer: Timer?
    private unowned let model: AppModel
    /// What was shown last (for the self-test).
    private(set) var lastShown: String?

    init(model: AppModel) { self.model = model }

    func show(_ item: ClipItem) {
        let seconds = model.settings.copyPreviewSeconds
        guard seconds > 0 else { return }
        let line = model.contentHidden ? L(item.category.title) : CopyPreview.line(for: item)
        lastShown = line
        if System.selfTest { System.record("copy preview \(line)"); return }
        let view = CopyPreviewView(item: item, line: line, showPicture: model.showsPictures && !item.isSecret)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let p = panel ?? makePanel()
        p.contentView = host
        let screen = NSScreen.main?.visibleFrame ?? .zero
        p.setFrame(NSRect(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 12, width: size.width, height: size.height), display: true)
        p.alphaValue = 1
        p.orderFrontRegardless()
        timer?.invalidate()
        let t = Timer(timeInterval: TimeInterval(seconds), repeats: false) { [weak self] _ in self?.hide() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func hide() {
        timer?.invalidate(); timer = nil
        guard let p = panel, p.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.setAccessibilityLabel(L("Copied"))
        panel = p
        return p
    }
}

struct CopyPreviewView: View {
    let item: ClipItem
    let line: String
    let showPicture: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if showPicture, item.kind == .image, let d = item.thumbnail ?? item.imageData, let img = NSImage(data: d) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 64, maxHeight: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: item.category.symbol).font(.title2).foregroundStyle(.secondary).frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Copied")).font(.caption).foregroundStyle(.secondary)
                Text(line.isEmpty ? L(item.category.title) : line).lineLimit(3).frame(maxWidth: 300, alignment: .leading)
                if let name = AppIcons.name(item.application) { Text(name).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(12)
        .frame(minWidth: 200, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .fixedSize()
    }
}

// MARK: Screenshots (rows 1.27, 15.35)

/// Watches the screenshot folder while "Add new screenshots" is on, and adds each new screenshot as a picture.
final class ScreenshotWatcher {
    private unowned let model: AppModel
    private var timer: Timer?
    private var previous: [String: Screenshots.Seen] = [:]
    private var added: Set<String> = []
    private(set) var since = Date.distantFuture
    /// The folder to watch instead of the Mac's own (for the self-test).
    var folderOverride: URL?
    /// The app new screenshots are shown as coming from.
    static let source = "com.apple.screenshot.launcher"
    static let interval: TimeInterval = 2

    init(model: AppModel) { self.model = model }

    var isRunning: Bool { since != .distantFuture }

    var folder: URL {
        folderOverride ?? Screenshots.folder(setting: UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
                                             home: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Starts or stops with the setting.
    func update() {
        let on = model.settings.addScreenshots
        if on, !isRunning { start() } else if !on, isRunning { stop() }
    }

    func start() {
        since = model.clock()
        previous = listing()
        added = []
        guard !System.selfTest else { return }
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate(); timer = nil
        since = .distantFuture
        previous = [:]
    }

    /// One look at the folder: screenshots that are written in full are added.
    @discardableResult
    func check() -> [ClipItem] {
        guard isRunning else { return [] }
        let now = listing()
        let ready = Screenshots.ready(listing: now, previous: previous, since: since, added: added) { [folder] name in
            Screenshots.looksLikeScreenshot(name) || Self.markedAsScreenshot(folder.appendingPathComponent(name))
        }
        previous = now
        var items: [ClipItem] = []
        for name in ready {
            added.insert(name)
            if let it = add(folder.appendingPathComponent(name)) { items.append(it) }
        }
        return items
    }

    private func add(_ url: URL) -> ClipItem? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let type: String
        switch url.pathExtension.lowercased() {
        case "png": type = ClipType.png
        case "jpg", "jpeg": type = ClipType.jpeg
        case "heic": type = ClipType.heic
        case "gif": type = ClipType.gif
        default: type = ClipType.tiff
        }
        guard let item = model.capture([ClipContent(type: type, data: data)], application: Self.source) else { return nil }
        model.refresh()
        model.onNewCopy.forEach { $0(item) }
        if model.settings.trashScreenshotsAfter {
            if System.selfTest { System.record("trash \(url.lastPathComponent)"); try? FileManager.default.removeItem(at: url) }
            else { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        }
        return item
    }

    private func listing() -> [String: Screenshots.Seen] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return [:] }
        var out: [String: Screenshots.Seen] = [:]
        for n in names where !n.hasPrefix(".") && Screenshots.pictureExtensions.contains((n as NSString).pathExtension.lowercased()) {
            guard let a = try? fm.attributesOfItem(atPath: folder.appendingPathComponent(n).path),
                  a[.type] as? FileAttributeType == .typeRegular else { continue }
            out[n] = .init(size: (a[.size] as? NSNumber)?.intValue ?? 0, modified: a[.modificationDate] as? Date ?? .distantPast)
        }
        return out
    }

    /// The flag macOS sets on screenshots, so renamed ones and other languages are found too.
    static func markedAsScreenshot(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
    }
}

extension AppController {
    func setUpCapture() {
        screenshots.update()
        model.onSettingsChange.append { [weak self] old, new in
            if old.addScreenshots != new.addScreenshots { self?.screenshots.update() }
        }
        model.onNewCopy.append { [weak self] item in self?.copyPreview.show(item) }
    }

    /// Row 15.35: takes a screenshot to the clipboard with the Mac's own tool (it is then captured like any copy).
    /// `delay`: seconds before a whole-screen shot; 0 = choose an area or a window.
    func takeScreenshot(delay: Int) {
        var args = ["-c"]
        if delay > 0 { args += ["-T", "\(delay)"] } else { args.append("-i") }
        if System.selfTest { System.record("screencapture " + args.joined(separator: " ")); return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = args
        try? p.run()
    }
}

// MARK: Pictures from an iPhone or iPad (row 14.4)

/// Takes a photo, a scanned document or a sketch from an iPhone or iPad nearby (Continuity Camera) and adds it to
/// the history. The menu items are the Mac's own; this view receives what comes back.
final class ContinuityImport: NSView, NSServicesMenuRequestor {
    private weak var model: AppModel?
    private static var shared: ContinuityImport?
    static let types: [NSPasteboard.PasteboardType] = [.png, .tiff, .init("public.jpeg"), .init("public.heic"), .pdf]

    override var acceptsFirstResponder: Bool { true }

    /// Shows the menu at the pointer, in `window` (the history window).
    static func popUp(in window: NSWindow?, model: AppModel) {
        if System.selfTest { System.record("continuity menu"); return }
        guard let window, let content = window.contentView else { return }
        let v = shared ?? ContinuityImport(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        shared = v
        v.model = model
        if v.superview !== content { v.removeFromSuperview(); content.addSubview(v) }
        let before = window.firstResponder
        window.makeFirstResponder(v)
        let menu = NSMenu()
        let item = NSMenuItem(title: L("Import from iPhone or iPad"), action: nil, keyEquivalent: "")
        item.identifier = NSMenuItem.importFromDeviceIdentifier
        menu.addItem(item)
        let p = window.mouseLocationOutsideOfEventStream
        menu.popUp(positioning: nil, at: v.convert(p, from: nil), in: v)
        if window.firstResponder === v { window.makeFirstResponder(before) }
    }

    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if sendType == nil, let r = returnType, Self.types.contains(r) || NSImage.imageTypes.contains(r.rawValue) { return self }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }

    func readSelection(from pboard: NSPasteboard) -> Bool {
        guard let model = model ?? Self.shared?.model else { return false }
        return Self.read(pboard, into: model) != nil
    }

    /// Adds what an iPhone or iPad sent (a picture, or a PDF of a scan) as a new item.
    @discardableResult
    static func read(_ pboard: NSPasteboard, into model: AppModel) -> ClipItem? {
        var contents: [ClipContent] = []
        for t in types { if let d = pboard.data(forType: t) { contents.append(ClipContent(type: t.rawValue, data: d)) } }
        // A scan comes as a PDF: its first page is added as a picture too, so it shows and pastes as one.
        if !contents.contains(where: { ClipType.images.contains($0.type) }), let pdf = pboard.data(forType: .pdf),
           let rep = NSPDFImageRep(data: pdf) {
            let img = NSImage(size: rep.size); img.addRepresentation(rep)
            if let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                contents.insert(ClipContent(type: ClipType.png, data: png), at: 0)
            }
        }
        guard !contents.isEmpty else { return nil }
        let item = model.capture(contents, application: "com.apple.ContinuityCamera", forced: true)
        model.refresh()
        return item
    }
}
