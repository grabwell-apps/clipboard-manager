import AppKit
import ClipCore
import SwiftUI

// MARK: One item at a time (row 2.23)

/// Which item the bezel shows, out of the history (newest copy first).
@Observable
final class BezelState {
    var items: [ClipItem] = []
    var index = 0
    var current: ClipItem? { items.indices.contains(index) ? items[index] : nil }

    /// Moves by `delta`, wrapping at either end.
    func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        index = ((index + delta) % items.count + items.count) % items.count
    }

    /// Moves by `delta` without wrapping (Page Up / Page Down).
    func jump(_ delta: Int) {
        guard !items.isEmpty else { return }
        index = max(0, min(items.count - 1, index + delta))
    }
}

/// A large box in the middle of the screen showing one item in full, its number, app and age. The key that opens
/// it steps to the next older item while its modifiers stay held; letting go pastes (unless that's switched off).
final class BezelController {
    let model: AppModel
    let state = BezelState()
    private var panel: PopupPanel?
    private var monitor: Any?
    /// The modifier keys held when it opened by a key (0: opened otherwise).
    private var heldAtOpen: UInt = 0
    private(set) var isOpen = false
    /// Sends ⌘V (the self-test records instead).
    var paste: () -> Void = { System.pressPaste() }

    init(model: AppModel) { self.model = model }

    /// The bezel key: opens on the newest item; pressed again while open, steps one older.
    func shortcutPressed() {
        if isOpen { state.move(1); return }
        open(held: UInt(NSEvent.modifierFlags.rawValue) & Shortcut.mask)
    }

    func open(held: UInt) {
        state.items = model.history.items.sorted { $0.lastCopiedAt > $1.lastCopiedAt }
        guard !state.items.isEmpty else { return Hint.show(L("The history is empty.")) }
        state.index = 0
        heldAtOpen = held
        isOpen = true
        if System.selfTest { return }
        let p = panel ?? make()
        let size = NSSize(width: model.settings.bezelWidth, height: model.settings.bezelHeight)
        let mouse = NSEvent.mouseLocation
        let screen = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        p.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height), display: false)
        p.sharingType = model.settings.hideFromCaptures ? .none : .readOnly
        p.makeKeyAndOrderFront(nil)
        installMonitor()
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel?.orderOut(nil)
    }

    /// Pastes the item shown into the app in front.
    func pick() {
        guard let item = state.current else { return close() }
        close()
        let ok = model.pick(item, action: model.settings.pasteWithoutFormatting ? .pastePlain : .paste) { [paste] in
            System.later(0.08) { paste() }
        }
        if !ok, let n = model.notice { Hint.show(n); model.notice = nil }
    }

    func deleteShown() {
        guard let item = state.current else { return }
        model.delete(item)
        state.items.remove(at: state.index)
        if state.items.isEmpty { return close() }
        state.index = min(state.index, state.items.count - 1)
    }

    /// The keys while the bezel is open. Returns false for keys it leaves alone.
    @discardableResult
    func key(_ code: UInt16, characters: String, modifiers: UInt) -> Bool {
        switch code {
        case 53: close()                                   // Esc
        case 36, 76: pick()                                // Return, Enter
        case 123, 126: state.move(-1)                      // ← ↑ newer
        case 124, 125: state.move(1)                       // → ↓ older
        case 115: state.index = 0                          // Home
        case 119: state.index = max(0, state.items.count - 1)   // End
        case 116: state.jump(-10)                          // Page Up
        case 121: state.jump(10)                           // Page Down
        case 51, 117: deleteShown()                        // Delete
        default:
            if modifiers == Shortcut.command, characters == "s", let it = state.current {
                model.toggleSaved(it)
                if let i = state.items.firstIndex(where: { $0.id == it.id }), let fresh = model.history.item(it.id) { state.items[i] = fresh }
                return true
            }
            guard modifiers == 0 || modifiers == heldAtOpen else { return false }
            switch characters {
            case "k": state.move(-1)
            case "j": state.move(1)
            case "1", "2", "3", "4", "5", "6", "7", "8", "9", "0":
                let n = Int(characters)! == 0 ? 9 : Int(characters)! - 1
                if n < state.items.count { state.index = n }
            default: return false
            }
        }
        return true
    }

    /// Every modifier of the opening key let go: paste, when that's on.
    func modifiersChanged(_ held: UInt) {
        guard isOpen, heldAtOpen != 0, held & heldAtOpen == 0 else { return }
        heldAtOpen = 0
        if model.settings.bezelPastesOnRelease { pick() }
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            guard let self, self.isOpen else { return e }
            let m = UInt(e.modifierFlags.rawValue) & Shortcut.mask
            if e.type == .flagsChanged { self.modifiersChanged(m); return e }
            return self.key(e.keyCode, characters: e.charactersIgnoringModifiers?.lowercased() ?? "", modifiers: m) ? nil : e
        }
    }

    private func make() -> PopupPanel {
        let p = PopupPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = false
        p.setAccessibilityLabel(L("Clipboard item"))
        p.contentView = NSHostingView(rootView: BezelView(state: state, model: model))
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { [weak self] _ in
            self?.close()
        }
        panel = p
        return p
    }
}

struct BezelView: View {
    let state: BezelState
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let item = state.current {
                HStack(spacing: 6) {
                    Text(String(format: L("%d of %d"), state.index + 1, state.items.count)).font(.headline.monospacedDigit())
                    if item.saved { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                    if model.settings.markPasted, item.pastedAt != nil { PastedMark() }
                    Spacer()
                    if let icon = AppIcons.icon(item.application) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                    Text([AppIcons.name(item.application), Browse.age(item.lastCopiedAt)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Divider()
                content(item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Text(L("←/→ step · Return pastes · Esc closes · ⌫ deletes"))
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func content(_ item: ClipItem) -> some View {
        if item.isSecret && !model.isRevealed(item) {
            Text(L("Secret")).font(.title3).foregroundStyle(.secondary)
        } else if item.kind == .image, let data = item.imageData ?? item.thumbnail, let img = NSImage(data: data) {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
        } else {
            ScrollView {
                Text(String((item.plainText ?? item.displayTitle).prefix(4000)))
                    .font(.system(size: 15)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
