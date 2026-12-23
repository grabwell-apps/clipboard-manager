import AppKit
import ClipCore
import SwiftUI

/// The side panel that previews the highlighted item, with its details and a small toolbar.
final class PreviewController {
    let panel: NSPanel
    private unowned let popup: PopupController
    private let host: NSHostingView<PreviewView>
    static let width: CGFloat = 340

    init(popup: PopupController) {
        self.popup = popup
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 400),
                        styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: true)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = true }
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.setAccessibilityLabel(L("Preview"))
        host = NSHostingView(rootView: PreviewView(item: nil, controller: nil))
        panel.contentView = host
    }

    func show(_ item: ClipItem, beside frame: NSRect) {
        host.rootView = PreviewView(item: item, controller: popup)
        shownItem = item.id
        // Rows 7.11, 16.11: the side and width chosen in Settings › Appearance; always on the screen.
        let screen = System.selfTest ? NSRect(x: 0, y: 0, width: 1440, height: 875)
            : NSScreen.screens.first { $0.frame.intersects(frame) }?.visibleFrame ?? frame
        let s = popup.model.settings
        let r = PreviewPlacement.frame(popup: .init(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height),
                                       screen: .init(x: screen.minX, y: screen.minY, width: screen.width, height: screen.height),
                                       side: s.previewSide, width: Double(max(200, s.previewWidth)))
        shownFrame = NSRect(x: r.x, y: r.y, width: r.width, height: r.height)
        if System.selfTest { return }
        panel.setFrame(shownFrame, display: true)
        if !panel.isVisible { popup.panel.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    /// The item on show, and where (for the self-test).
    private(set) var shownItem: Int64?
    private(set) var shownFrame = NSRect.zero

    func hide() {
        shownItem = nil
        if panel.isVisible { popup.panel.removeChildWindow(panel); panel.orderOut(nil) }
    }
}

struct PreviewView: View {
    let item: ClipItem?
    let controller: PopupController?

    var body: some View {
        if let item {
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    if let model = controller?.model {
                        GuardedContent(item: item, model: model) { content(item) }
                    } else {
                        content(item)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                details(item)
                FlowLayout(spacing: 6) {
                    ForEach(actions(item), id: \.self) { a in button(a, item) }
                }
                .controlSize(.small)
            }
            .padding(12)
            .padding(.top, 8)
        } else {
            Color.clear
        }
    }

    /// The toolbar buttons chosen in Settings › Appearance that apply to this item.
    func actions(_ item: ClipItem) -> [ToolbarAction] {
        guard let model = controller?.model else { return [] }
        return model.settings.previewToolbar.compactMap(ToolbarAction.init(rawValue:)).filter { a in
            switch a {
            case .copyText: return item.category == .image && item.imageText != nil && !model.contentHidden
            case .open: return !SmartActions.actions(for: item, settings: model.settings).isEmpty
            case .transform: return item.plainText != nil
            default: return true
            }
        }
    }

    @ViewBuilder func button(_ a: ToolbarAction, _ item: ClipItem) -> some View {
        if let c = controller {
            switch a {
            case .copy: Button(a.title) { c.pick(item, .copy) }
            case .paste: Button(a.title) { c.pick(item, .paste) }
            case .pin: Button(item.isPinned ? L("Unpin") : L("Pin")) { c.model.togglePin(item); c.showPreviewNow() }
            case .edit: Button(a.title) { c.edit(item) }
            case .copyText: Button(a.title) { if let t = item.imageText { _ = c.model.saveSearchText(t) } }.help(a.help)
            case .transform: Button(a.title) { c.close(); c.model.openTools(item, .transform) }
            case .open:
                if let s = SmartActions.actions(for: item, settings: c.model.settings).first { Button(s.title) { c.close(); s.run() } }
            case .save: Button(item.saved ? L("Unsave") : L("Save")) { c.model.toggleSaved(item); c.showPreviewNow() }
            case .delete: Button(a.title, role: .destructive) { c.deleteSelected() }
            }
        }
    }

    @ViewBuilder func content(_ item: ClipItem) -> some View {
        switch item.kind {
        case .image:
            if let gif = item.data(ClipType.gif) {
                AnimatedPicture(data: gif)
            } else if let d = item.imageData, let img = NSImage(data: d) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    .accessibilityLabel(L("Picture"))
            }
        case .file:
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if let model = controller?.model, model.filesGone(item) {
                        HStack(alignment: .top) {
                            MissingFilesMark(kept: !item.keptFiles.isEmpty)
                            Text(item.keptFiles.isEmpty ? L("The files were moved or deleted.")
                                 : L("The files were moved or deleted; the copies kept with this item will be pasted."))
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    ForEach(item.fileURLs, id: \.self) { url in
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 16, height: 16)
                            Text(url.isFileURL ? url.path : url.absoluteString).textSelection(.enabled).lineLimit(2)
                        }
                    }
                }
            }
        case .text:
            ScrollView {
                Text(String((item.plainText ?? item.displayTitle).prefix(20_000)))
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    func details(_ item: ClipItem) -> some View {
        let df = DateFormatter()
        df.dateStyle = .medium; df.timeStyle = .short
        let bytes = item.contents.reduce(0) { $0 + $1.data.count }
        return Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
            GridRow { Text(L("Application")).foregroundStyle(.secondary); Text(AppIcons.name(item.application) ?? "—") }
            GridRow { Text(L("First copy")).foregroundStyle(.secondary); Text(df.string(from: item.firstCopiedAt)) }
            GridRow { Text(L("Last copy")).foregroundStyle(.secondary); Text(df.string(from: item.lastCopiedAt)) }
            GridRow { Text(L("Copies")).foregroundStyle(.secondary); Text("\(item.numberOfCopies)") }
            if let d = item.imageData, let (w, h) = Thumbnail.pixelSize(d) {
                GridRow { Text(L("Dimensions")).foregroundStyle(.secondary); Text("\(w) × \(h)") }
            }
            GridRow { Text(L("Size")).foregroundStyle(.secondary); Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
            if !item.isSecret, let s = controller?.model.stats(item) {
                GridRow { Text(L("Counts")).foregroundStyle(.secondary); Text(countsText(s)) }
            }
            if let pin = item.pin {
                GridRow { Text(L("Pin key")).foregroundStyle(.secondary); Text(pin.uppercased()) }
            }
        }
        .font(.caption)
    }
}

/// App icons and names for the source-app column, looked up once per app.
enum AppIcons {
    private static var icons: [String: NSImage] = [:]
    private static var names: [String: String] = [:]

    static func icon(_ bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let i = icons[bundleID] { return i }
        var image: NSImage?
        if bundleID == AppModel.iCloudSource {
            image = NSImage(systemSymbolName: "icloud", accessibilityDescription: "iCloud")
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        }
        if let image { icons[bundleID] = image }
        return image
    }

    static func name(_ bundleID: String?) -> String? {
        guard let bundleID else { return nil }
        if bundleID == AppModel.iCloudSource { return "iCloud" }
        if let n = names[bundleID] { return n }
        var name = bundleID
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        names[bundleID] = name
        return name
    }
}
