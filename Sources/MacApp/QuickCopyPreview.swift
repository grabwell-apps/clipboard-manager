import AppKit
import ClipCore
import SwiftUI

// MARK: Quick Copy preview (row 3.23)

/// While Quick Copy steps through the history, a card at the bottom centre of the screen shows the item now on the
/// clipboard: its place in the list, app and age, and its text or picture. It goes once the keys are let go (when
/// that pastes) or after a short pause.
final class QuickCopyPreview {
    private var panel: NSPanel?
    private var timer: Timer?
    private unowned let model: AppModel
    /// Seconds the card stays after the last step when letting go doesn't paste.
    static let linger: TimeInterval = 2

    init(model: AppModel) { self.model = model }

    func show(_ item: ClipItem, index: Int, count: Int, pastesOnRelease: Bool) {
        if System.selfTest { return System.record("quick preview \(index + 1) of \(count)") }
        let view = QuickCopyCard(item: item, index: index, count: count, pastesOnRelease: pastesOnRelease,
                                 hidden: model.contentHidden, showPicture: model.showsPictures && !item.isSecret,
                                 lines: QuickCopyLines.clamp(model.settings.quickCopyLines))
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let p = panel ?? makePanel()
        p.contentView = host
        let mouse = NSEvent.mouseLocation
        let screen = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        p.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.minY + 60, width: size.width, height: size.height), display: true)
        p.sharingType = model.settings.hideFromCaptures ? .none : .readOnly
        p.alphaValue = 1
        p.orderFrontRegardless()
        timer?.invalidate(); timer = nil
        if !pastesOnRelease { hide(after: QuickCopyPreview.linger) }
    }

    func hide(after delay: TimeInterval = 0) {
        timer?.invalidate(); timer = nil
        guard delay > 0 else { return fade() }
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.fade() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func fade() {
        guard let p = panel, p.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.setAccessibilityLabel(L("Quick Copy"))
        panel = p
        return p
    }
}

struct QuickCopyCard: View {
    let item: ClipItem
    let index: Int
    let count: Int
    let pastesOnRelease: Bool
    let hidden: Bool
    let showPicture: Bool
    var lines = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(String(format: L("%d of %d"), index + 1, count)).font(.headline.monospacedDigit())
                if item.saved { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption) }
                Spacer(minLength: 12)
                if let icon = AppIcons.icon(item.application) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                Text([AppIcons.name(item.application), Browse.age(item.lastCopiedAt)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            content
            Text(pastesOnRelease ? L("Let go of the keys to paste it") : L("On the clipboard"))
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(width: 460, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var content: some View {
        if hidden {
            Text(L(item.category.title)).font(.title3).foregroundStyle(.secondary)
        } else if item.isSecret {
            Text(CopyPreview.line(for: item)).font(.body.monospaced()).foregroundStyle(.secondary)
        } else if item.kind == .image {
            if showPicture, let d = item.thumbnail ?? item.imageData, let img = NSImage(data: d) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 432, maxHeight: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Text(L("Image")).font(.title3).foregroundStyle(.secondary)
            }
        } else {
            Text(QuickCopyLines.excerpt(item.plainText ?? item.displayTitle, lines: lines))
                .font(.system(size: 14)).lineLimit(lines).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
