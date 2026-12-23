import AppKit
import ClipCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: The paste queue window (rows 4.7, 16.8)

/// A small floating window on every Space that lists what the queue will paste, in order. It never takes the
/// keyboard from the app in front, so ⌘V there keeps pasting the next one.
enum QueuePanel {
    static let minSize = NSSize(width: 300, height: 320)

    static func make(_ multi: MultiPaste) -> NSPanel {
        let p = QueueWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 420),
                            styleMask: [.nonactivatingPanel, .titled, .closable, .resizable, .utilityWindow],
                            backing: .buffered, defer: true)
        p.title = L("Paste Queue")
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isMovableByWindowBackground = true
        p.minSize = minSize
        p.sharingType = multi.model.settings.hideFromCaptures ? .none : .readOnly
        p.contentView = NSHostingView(rootView: QueueView(multi: multi))
        p.onClose = { [weak multi] in multi?.cancel() }
        if let screen = NSScreen.main?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: screen.maxX - p.frame.width - 20, y: screen.maxY - p.frame.height - 20))
        }
        return p
    }
}

/// Closing the queue window stops the queue (and collecting).
final class QueueWindow: NSPanel {
    var onClose: () -> Void = {}
    override func close() {
        super.close()
        onClose()
    }
}

struct QueueView: View {
    let multi: MultiPaste
    @State private var dropping = false

    private var queue: PasteQueue? { multi.queue }
    private var waiting: [ClipItem] { queue?.remaining ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle(L("Collect copies"), isOn: Binding(get: { multi.collecting }, set: { multi.setCollecting($0) }))
                    .help(L("Every copy you make joins the queue"))
                Spacer()
                Menu {
                    Button(L("Reverse Order")) { multi.reverseQueue() }.disabled(waiting.count < 2)
                    Button(L("Undo")) { multi.undoQueue() }.disabled(multi.queueUndo.isEmpty)
                    Toggle(L("Paste as Plain Text"), isOn: Binding(get: { multi.model.settings.queuePlainText },
                                                                   set: { multi.model.settings.queuePlainText = $0 }))
                    Divider()
                    Button(L("Clear Queue"), role: .destructive) { multi.clearQueue() }.disabled(waiting.isEmpty)
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel(L("Queue options"))
            }
            if waiting.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray").font(.title).foregroundStyle(.secondary)
                    Text(multi.collecting ? L("Copy something to add it.") : L("The queue is empty."))
                        .foregroundStyle(.secondary)
                    Text(L("You can also drop text, pictures or files here.")).font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(waiting.enumerated()), id: \.element.id) { i, item in
                        QueueRow(multi: multi, item: item, number: i + 1, current: i == 0)
                    }
                    .onMove { multi.moveInQueue($0, $1) }
                }
                .listStyle(.plain)
                .frame(maxHeight: .infinity)
            }
            if let q = queue, q.current != nil {
                Text(q.next.map { L("Next:") + " " + RowText.make($0.displayTitle, specialSymbols: false, limit: 50) } ?? L("This is the last one."))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack {
                Text(System.accessibilityGranted ? L("Press ⌘V to paste.") : L("Press ⌘V, then Skip."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("Skip")) { multi.skip() }.disabled(queue?.current == nil)
                Button(L("Paste Next")) { multi.pasteNext() }.disabled(queue?.current == nil).keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
        .padding(10)
        .frame(minWidth: QueuePanel.minSize.width, minHeight: QueuePanel.minSize.height - 28)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: dropping ? 3 : 0).padding(2))
        .onDrop(of: [.fileURL, .image, .utf8PlainText, .plainText], isTargeted: $dropping) { providers in
            QueueDrop.read(providers) { contents in multi.addDropped(contents) }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Paste Queue"))
    }
}

struct QueueRow: View {
    let multi: MultiPaste
    let item: ClipItem
    let number: Int
    let current: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text("\(number)").font(.caption.monospacedDigit().bold())
                .foregroundStyle(current ? .white : .secondary)
                .frame(width: 20, height: 18)
                .background(RoundedRectangle(cornerRadius: 4).fill(current ? Color.accentColor : Color.clear))
            if item.kind == .image, let t = item.thumbnail, let img = NSImage(data: t) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(width: 28, height: 20)
            } else {
                Image(systemName: item.isSecret ? "lock.fill" : item.category.symbol).foregroundStyle(.secondary).frame(width: 16)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.isSecret ? L("Secret") : RowText.make(item.displayTitle, specialSymbols: false, limit: 80)).lineLimit(1)
                if current { Text(L("On the clipboard")).font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            Button { multi.pasteNow(item.id) } label: { Image(systemName: "arrow.down.doc") }
                .buttonStyle(.borderless).help(L("Paste this one now"))
                .accessibilityLabel(L("Paste this one now"))
            Button { multi.removeFromQueue(item.id) } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless).help(L("Remove from the queue"))
                .accessibilityLabel(L("Remove from the queue"))
        }
        .accessibilityElement(children: .combine)
    }
}

/// Reads what was dropped on the queue (files, a picture or text) as clipboard contents.
enum QueueDrop {
    static func read(_ providers: [NSItemProvider], done: @escaping ([ClipContent]) -> Void) {
        guard let p = providers.first else { return }
        let finish: ([ClipContent]) -> Void = { c in DispatchQueue.main.async { if !c.isEmpty { done(c) } } }
        if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = p.loadDataRepresentation(for: .fileURL) { data, _ in
                finish(data.map { [ClipContent(type: ClipType.fileURL, data: $0)] } ?? [])
            }
        } else if p.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
            _ = p.loadDataRepresentation(for: .png) { data, _ in finish(data.map { [ClipContent(type: ClipType.png, data: $0)] } ?? []) }
        } else if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            _ = p.loadDataRepresentation(for: .tiff) { data, _ in finish(data.map { [ClipContent(type: ClipType.tiff, data: $0)] } ?? []) }
        } else {
            _ = p.loadObject(ofClass: NSString.self) { s, _ in
                finish((s as? String).map { [ClipContent(type: ClipType.plainText, data: Data($0.utf8))] } ?? [])
            }
        }
    }
}
