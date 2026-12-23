import AppKit
import ClipCore
import SwiftUI

/// Paste All and Paste One by One, with the small window ("HUD") that shows progress.
@Observable
final class MultiPaste {
    /// Paste All progress: (done, total), nil when not running.
    private(set) var pasting: (Int, Int)?
    /// Paste One by One queue, nil when none.
    private(set) var queue: PasteQueue?
    /// Collect mode (row 4.7): every new copy joins the queue, and the clipboard keeps the queue's next item.
    private(set) var collecting = false
    /// Earlier states of the queue, for its Undo (newest last).
    private(set) var queueUndo: [PasteQueue] = []
    @ObservationIgnored var queuePanel: NSPanel?
    /// Our own ⌘V presses (Paste Next) aren't counted twice by the watcher.
    @ObservationIgnored private var ownPasteUntil = Date.distantPast
    @ObservationIgnored let model: AppModel
    @ObservationIgnored private(set) var hud: NSPanel?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var lastChange = 0
    /// Sends ⌘V (the self-test records instead).
    @ObservationIgnored var paste: () -> Void = { System.pressPaste() }

    init(model: AppModel) {
        self.model = model
        // A copy made anywhere else ends the queue.
        model.listeners.append { [weak self] in self?.checkForeignCopy() }
    }

    // MARK: Paste All

    /// Pastes every item in order into the app in front, with the separator between them; `plain` drops
    /// formatting; `remove` deletes them from the history afterwards.
    func pasteAll(_ items: [ClipItem], plain: Bool, remove: Bool, authorized: Bool = false) {
        guard !items.isEmpty else { return }
        if !authorized, model.settings.requireAuthForSecrets, items.contains(where: \.isSecret) {
            return model.afterAuth(for: items, L("paste secrets from your clipboard history")) { [weak self] in
                self?.pasteAll(items, plain: plain, remove: remove, authorized: true)
            }
        }
        guard System.accessibilityGranted else {
            System.tell(L("Paste All needs permission to paste."), info: String(format: L("Allow Grabwell Clipboard in System Settings › Privacy & Security › %@."), PastePermission.name))
            return
        }
        let sep = model.settings.pasteAllSeparator.text
        var steps: [() -> Void] = []
        for (i, item) in items.enumerated() {
            if i > 0, !sep.isEmpty { steps.append { [weak self] in self?.model.clipboard.write(text: sep); self?.paste() } }
            steps.append { [weak self] in
                guard let self else { return }
                self.pasting = (i + 1, items.count)
                self.model.clipboard.write(self.model.history.complete(item), withoutFormatting: plain)
                self.paste()
            }
        }
        showHUD()
        run(steps) { [weak self] in
            guard let self else { return }
            self.pasting = nil
            if remove { self.model.delete(items.map(\.id)) }
            self.hideHUDIfIdle()
        }
    }

    /// Runs the steps one after another, a short pause apart (Settings › Advanced › Paste timing), so each paste
    /// lands before the clipboard changes.
    private func run(_ steps: [() -> Void], done: @escaping () -> Void) {
        if System.selfTest { steps.forEach { $0() }; done(); return }
        guard let first = steps.first else { done(); return }
        first()
        let gap = Double(PasteTiming.clamp(model.settings.pasteAllGapMs, to: PasteTiming.gapChoices)) / 1000
        DispatchQueue.main.asyncAfter(deadline: .now() + gap) { [weak self] in self?.run(Array(steps.dropFirst()), done: done) }
    }

    // MARK: Paste One by One

    /// Starts the queue: the first item goes on the clipboard; each ⌘V the user presses brings in the next one.
    func start(_ items: [ClipItem], authorized: Bool = false) {
        guard !items.isEmpty else { return }
        if !authorized, model.settings.requireAuthForSecrets, items.contains(where: \.isSecret) {
            return model.afterAuth(for: items, L("paste secrets from your clipboard history")) { [weak self] in
                self?.start(items, authorized: true)
            }
        }
        if let q = queue { queueUndo.append(q) }
        queue = PasteQueue(items)
        putCurrent()
        showQueue()
        watchPastes()
    }

    /// Called when the user pasted (⌘V seen): the next item replaces the clipboard.
    func userPasted() {
        guard let current = queue?.current else { return }
        if Date() < ownPasteUntil { return }
        model.markPasted([current.id])
        queue?.advance()
        if queue?.isFinished == true, !collecting { cancel() } else { putCurrent() }
    }

    func skip() {
        guard queue?.current != nil else { return }
        queue?.advance()
        if queue?.isFinished == true, !collecting { cancel() } else { putCurrent() }
    }

    func cancel() {
        queue = nil
        collecting = false
        queueUndo = []
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        queuePanel?.orderOut(nil)
        hideHUDIfIdle()
    }

    private func putCurrent() {
        guard let item = queue?.current else { return }
        model.clipboard.write(model.history.complete(item), withoutFormatting: model.settings.queuePlainText)
        lastChange = model.clipboard.pasteboard.changeCount
    }

    private func checkForeignCopy() {
        guard queue != nil, !collecting, model.clipboard.pasteboard.changeCount != lastChange else { return }
        cancel()
    }

    // MARK: The paste queue (rows 4.7, 16.8)

    /// Adds items at the end of the queue, starting one when there is none.
    func add(_ items: [ClipItem], authorized: Bool = false) {
        guard !items.isEmpty else { return }
        guard var q = queue else { return start(items, authorized: authorized) }
        if !authorized, model.settings.requireAuthForSecrets, items.contains(where: \.isSecret) {
            return model.afterAuth(for: items, L("paste secrets from your clipboard history")) { [weak self] in
                self?.add(items, authorized: true)
            }
        }
        let wasEmpty = q.current == nil
        queueUndo.append(q)
        for it in items { q.append(it) }
        queue = q
        if wasEmpty { putCurrent() }
        showQueue()
    }

    /// Collect mode on: the queue opens (empty if need be) and every copy from now on joins it.
    func startCollecting() {
        if queue == nil { queue = PasteQueue([]) }
        collecting = true
        showQueue()
        watchPastes()
    }

    func setCollecting(_ on: Bool) {
        if on { startCollecting(); return }
        collecting = false
        if queue?.current == nil { cancel() }
    }

    /// A new copy was recorded: while collecting it joins the queue, and the queue's next item goes back on
    /// the clipboard so ⌘V keeps pasting in order.
    func newCopy(_ item: ClipItem) {
        guard collecting, var q = queue else { return }
        let wasEmpty = q.current == nil
        q.append(item)
        queue = q
        if wasEmpty || q.current?.id != item.id { putCurrent() } else { lastChange = model.clipboard.pasteboard.changeCount }
    }

    /// Something dropped on the queue: kept in the history like a copy, then queued.
    @discardableResult
    func addDropped(_ contents: [ClipContent]) -> Bool {
        guard !contents.isEmpty, let item = model.capture(contents, application: nil) else { return false }
        model.refresh()
        add([item])
        return true
    }

    private func edit(_ body: (inout PasteQueue) -> Void) {
        guard var q = queue else { return }
        let before = q
        let current = q.current?.id
        body(&q)
        guard q != before else { return }
        queueUndo.append(before)
        if queueUndo.count > 30 { queueUndo.removeFirst() }
        queue = q
        if q.current == nil, !collecting { return cancel() }
        if q.current?.id != current { putCurrent() }
    }

    func removeFromQueue(_ id: Int64) { edit { $0.remove(id: id) } }
    func moveInQueue(_ from: IndexSet, _ to: Int) { edit { $0.move(fromOffsets: from, toOffset: to) } }
    func reverseQueue() { edit { $0.reverse() } }

    func clearQueue() {
        guard let q = queue else { return }
        let keep = collecting
        let undo = queueUndo + [q]
        queue = collecting ? PasteQueue([]) : nil
        if !keep { cancel() }
        queueUndo = keep ? undo : []
    }

    func undoQueue() {
        guard let before = queueUndo.popLast() else { return System.beep() }
        let current = queue?.current?.id
        queue = before
        if before.current?.id != current { putCurrent() }
        showQueue()
    }

    /// Paste Next: pastes the item on the clipboard into the app in front and moves on.
    func pasteNext() {
        guard queue?.current != nil else { return System.beep() }
        guard System.accessibilityGranted else { return Hint.show(String(format: L("Pasting needs the %@ permission."), PastePermission.name)) }
        ownPasteUntil = Date().addingTimeInterval(0.5)
        paste()
        if model.settings.soundOnPaste { System.play("Pop") }
        let advance = { [weak self] in
            guard let self else { return }
            self.ownPasteUntil = .distantPast
            self.userPasted()
        }
        if System.selfTest { advance() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: advance) }
    }

    /// Pastes a waiting item out of turn; it leaves the queue and the queue's next item comes back afterwards.
    func pasteNow(_ id: Int64) {
        guard let item = queue?.remaining.first(where: { $0.id == id }) else { return }
        guard System.accessibilityGranted else { return Hint.show(String(format: L("Pasting needs the %@ permission."), PastePermission.name)) }
        if queue?.current?.id == id { return pasteNext() }
        edit { $0.remove(id: id) }
        model.clipboard.write(model.history.complete(item), withoutFormatting: model.settings.queuePlainText)
        lastChange = model.clipboard.pasteboard.changeCount   // our own write, not a copy that ends the queue
        ownPasteUntil = Date().addingTimeInterval(0.5)
        paste()
        model.markPasted([id])
        let back = { [weak self] in
            guard let self else { return }
            self.ownPasteUntil = .distantPast
            self.putCurrent()
        }
        if System.selfTest { back() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: back) }
    }

    /// Shows the queue window (or says there is no queue).
    func showQueue() {
        guard queue != nil else { return Hint.show(L("The paste queue is empty. Use Collect, or Add to Queue on items.")) }
        if System.selfTest { return }
        if queuePanel == nil { queuePanel = QueuePanel.make(self) }
        queuePanel?.orderFrontRegardless()
    }

    /// Watches for ⌘V in any app (needs Accessibility). Without it, the queue moves on with Skip only.
    private func watchPastes() {
        guard keyMonitor == nil, !System.selfTest else { return }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.keyCode == 9, e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return }
            // Wait for the paste to read the clipboard before swapping in the next item.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self?.userPasted() }
        }
    }

    // MARK: HUD

    private func showHUD() {
        if System.selfTest { return }
        if hud == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 90), styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                            backing: .buffered, defer: true)
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { p.standardWindowButton(b)?.isHidden = true }
            p.level = .statusBar
            p.sharingType = model.settings.hideFromCaptures ? .none : .readOnly
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            p.contentView = NSHostingView(rootView: PasteHUD(multi: self))
            hud = p
        }
        if let screen = NSScreen.main?.visibleFrame, let hud {
            hud.setFrameOrigin(NSPoint(x: screen.maxX - hud.frame.width - 20, y: screen.minY + 20))
        }
        hud?.orderFrontRegardless()
    }

    private func hideHUDIfIdle() {
        if pasting == nil { hud?.orderOut(nil) }
    }
}

struct PasteHUD: View {
    let multi: MultiPaste

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let (n, total) = multi.pasting {
                Text(String(format: L("Pasting %d of %d"), n, total)).font(.headline)
                ProgressView(value: Double(n), total: Double(total))
            }
        }
        .padding(12).padding(.top, 6)
        .frame(width: 340)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Paste progress"))
    }
}
