import AppKit
import ClipCore
import SwiftUI

// MARK: M12: paste queue and sequences (rows 4.7–4.10, 3.20, 2.20, 2.23, 2.24, 15.23, 16.8)

extension System {
    /// What the self-test does in place of the app in front answering ⌘C (puts something on the clipboard).
    nonisolated(unsafe) static var testCopy: (() -> Void)?

    /// Sends ⌘C to the app in front (copies its selection). Needs Accessibility.
    static func pressCopy() {
        if selfTest { record("copy"); testCopy?(); return }
        let src = CGEventSource(stateID: .combinedSessionState)
        // Key code 8 is C's physical position; the flags make it ⌘C.
        let down = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cgSessionEventTap); up?.post(tap: .cgSessionEventTap)
    }

    /// Runs `body` after `delay` seconds; at once in the self-test.
    static func later(_ delay: TimeInterval, _ body: @escaping () -> Void) {
        if selfTest { body() } else { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: body) }
    }
}

extension AppModel {
    /// Row 3.20: these items were pasted from the app now.
    func markPasted(_ ids: [Int64]) {
        let now = clock()
        for id in ids {
            guard var it = history.item(id) else { continue }
            it.pastedAt = now
            try? history.update(it)
        }
    }

    /// Row 4.10: the item in extra clipboard n (1-based), if it's still in the history.
    func extraClipboard(_ n: Int) -> ClipItem? {
        let ids = ExtraClipboards.normalized(settings.extraClipboards)
        guard n >= 1, n <= ids.count, ids[n - 1] != 0 else { return nil }
        return history.item(ids[n - 1])
    }

    func setExtraClipboard(_ n: Int, _ id: Int64?) {
        var ids = ExtraClipboards.normalized(settings.extraClipboards)
        guard n >= 1, n <= ids.count else { return }
        ids[n - 1] = id ?? 0
        settings.extraClipboards = ids
    }
}

/// The small mark on rows already pasted from the app (row 3.20).
struct PastedMark: View {
    var body: some View {
        Image(systemName: "checkmark.circle").font(.caption2).foregroundStyle(.secondary)
            .help(L("Already pasted"))
            .accessibilityLabel(L("Already pasted"))
    }
}

extension AppController {
    func setUpQueue() {
        status.command = { [weak self] in self?.perform($0) }
        status.popupQueueOpen = { [weak self] in self?.popup.multi.queue != nil }
        model.onNewCopy.append { [weak self] item in
            guard let self else { return }
            self.popup.multi.newCopy(item)
            // A new copy starts the paste sequence over (row 15.23).
            self.sequence.reset()
        }
        model.onSettingsChange.append { [weak self] old, new in
            if old.appendOnDoubleCopy != new.appendOnDoubleCopy { self?.updateCopyMonitor() }
        }
    }

    // MARK: Collect (row 4.7)

    /// The Collect key: copies the selection in the app in front into the queue and keeps collecting.
    func collectIntoQueue() {
        let multi = popup.multi
        if !multi.collecting { multi.startCollecting() }
        guard System.accessibilityGranted else {
            return Hint.show(String(format: L("Collecting the selection needs the %@ permission. Copies you make still join the queue."), PastePermission.name))
        }
        System.whenKeysReleased {
            System.pressCopy()
            // The copy is recorded at the next clipboard check and joins the queue from there.
            System.later(0.3) { [weak self] in self?.model.tick() }
        }
        Hint.show(L("Collecting: every copy joins the queue"))
    }

    // MARK: Paste Sequentially (rows 4.8, 15.23)

    /// The order a sequence pastes in: newest copy first; secrets are left out.
    var sequenceOrder: [Int64] {
        model.history.items.filter { !$0.isSecret }.sorted { $0.lastCopiedAt > $1.lastCopiedAt }.map(\.id)
    }

    func pasteSequentially(now: Date = Date()) {
        guard System.accessibilityGranted else {
            return Hint.show(String(format: L("Pasting needs the %@ permission."), PastePermission.name))
        }
        guard let id = sequence.next(newestFirst: sequenceOrder, timeout: TimeInterval(model.settings.sequenceTimeout), now: now) else {
            return Hint.show(L("That was the oldest item. The next press starts from the newest again."))
        }
        guard let item = model.history.item(id) else { return pasteSequentially(now: now) }
        let (n, total) = sequence.position
        let title = item.kind == .image ? L("Image") : RowText.make(item.displayTitle, specialSymbols: false, limit: 50)
        Hint.show(String(format: L("%d of %d · %@"), n, total, title))
        let newline = model.settings.sequenceNewline && item.kind == .text && item.fileURLs.isEmpty
        System.whenKeysReleased { [weak self] in
            guard let self else { return }
            guard self.model.pick(item, action: .paste) else {
                if let n = self.model.notice { Hint.show(n); self.model.notice = nil }
                return
            }
            guard newline else { return }
            // The new line goes in as a second paste, so the item keeps its formatting.
            System.later(0.2) { [weak self] in
                guard let self else { return }
                let back = self.model.clipboard.read()
                self.model.clipboard.write(text: "\n")
                self.model.clipboard.markTransient()
                System.pressPaste()
                self.model.restoreClipboard(back, after: 0.3)
            }
        }
    }

    // MARK: Paste menu (row 2.20)

    /// The newest items in a plain menu at the pointer; 1–9 and 0 pick by number.
    func pasteMenuItems() -> [ClipItem] { Array(recentItems.prefix(max(1, model.settings.pasteMenuCount))) }

    func showPasteMenu() {
        let items = pasteMenuItems()
        guard !items.isEmpty else { return Hint.show(L("The history is empty.")) }
        if System.selfTest { return System.record("paste menu \(items.count)") }
        let menu = NSMenu()
        for (i, item) in items.enumerated() {
            let title = item.isSecret ? L("Secret") : item.kind == .image ? L("Image") : RowText.make(item.displayTitle, specialSymbols: false, limit: 60)
            let mi = ClosureMenuItem(title: title, key: i < 10 ? String((i + 1) % 10) : "") { [weak self] in
                self?.pickGlobally(item, paste: true)
            }
            mi.keyEquivalentModifierMask = []
            if model.settings.markPasted, item.pastedAt != nil { mi.state = .on }
            menu.addItem(mi)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    // MARK: Extra clipboards (row 4.10)

    /// Copies the selection into extra clipboard n; the normal clipboard is put back afterwards.
    func copyToSlot(_ n: Int) {
        guard System.accessibilityGranted else {
            return Hint.show(String(format: L("Pasting needs the %@ permission."), PastePermission.name))
        }
        System.whenKeysReleased { [weak self] in
            guard let self else { return }
            let before = self.model.clipboard.read()
            let mark = self.model.clipboard.pasteboard.changeCount
            System.pressCopy()
            System.later(0.3) { [weak self] in
                guard let self else { return }
                guard self.model.clipboard.pasteboard.changeCount != mark else { return Hint.show(L("Nothing was copied.")) }
                let copied = self.model.clipboard.read()
                self.model.tick()
                let print = ClipItem(contents: copied).computedFingerprint
                guard let item = self.model.history.items.first(where: { $0.fingerprint == print })
                        ?? self.model.items.max(by: { $0.lastCopiedAt < $1.lastCopiedAt }) else { return }
                self.model.setExtraClipboard(n, item.id)
                self.model.restoreClipboard(before, after: 0)
                Hint.show(String(format: L("Copied to clipboard %d"), n))
            }
        }
    }

    /// Pastes extra clipboard n; the normal clipboard comes back afterwards.
    func pasteSlot(_ n: Int) {
        guard let item = model.extraClipboard(n) else { return Hint.show(String(format: L("Clipboard %d is empty."), n)) }
        guard System.accessibilityGranted else {
            return Hint.show(String(format: L("Pasting needs the %@ permission."), PastePermission.name))
        }
        let full = model.history.complete(item)
        guard full.isComplete, !full.contents.isEmpty else { return Hint.show(L("Nothing to paste for this item. Copy it again from its source.")) }
        System.whenKeysReleased { [weak self] in
            guard let self else { return }
            let before = self.model.clipboard.read()
            self.model.clipboard.write(full)
            self.model.clipboard.markTransient()
            System.pressPaste()
            self.model.markPasted([item.id])
            self.model.restoreClipboard(before, after: 0.4)
        }
    }

    // MARK: ⌘C twice (row 4.9)

    func updateCopyMonitor() {
        if let copyMonitor { NSEvent.removeMonitor(copyMonitor) }
        copyMonitor = nil
        guard model.settings.appendOnDoubleCopy || hasDoubleCopyRules, !System.selfTest else { return }
        copyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
                  e.charactersIgnoringModifiers?.lowercased() == "c" || e.keyCode == 8 else { return }
            self?.copyPressed()
        }
    }

    /// One ⌘C seen in another app; the second of a quick pair joins the copy onto the item before it, or (when
    /// that's off) runs the double-copy rules on it (row 18.2).
    func copyPressed(at t: Date = Date()) {
        guard doubleCopy.press(at: t) else { return }
        // Give the app time to put the copy on the clipboard, and us time to record it.
        System.later(0.35) { [weak self] in
            guard let self else { return }
            if self.model.settings.appendOnDoubleCopy { return self.appendNewestNow() }
            guard self.hasDoubleCopyRules else { return }
            self.model.tick()
            guard let newest = self.model.history.items.max(by: { $0.lastCopiedAt < $1.lastCopiedAt }) else { return }
            let o = self.runRules(on: newest, trigger: .doubleCopy)
            if !o.isEmpty, !o.skip, let fresh = self.model.history.item(newest.id), o.writeBack {
                self.model.clipboard.write(self.model.history.complete(fresh))
            }
        }
    }

    func appendNewestNow() {
        model.tick()
        let newestFirst = model.history.items.sorted { $0.lastCopiedAt > $1.lastCopiedAt }
        guard newestFirst.count >= 2 else { return }
        let before = model.history.complete(newestFirst[1]), newest = model.history.complete(newestFirst[0])
        do {
            guard let joined = try model.history.appendNewest(separator: model.settings.appendSeparator.text, now: model.clock()) else {
                return Hint.show(L("Only text can be added to the item before."))
            }
            model.rememberJoining(before: before, removed: newest.isKept ? nil : newest)
            model.clipboard.write(joined)
            model.refresh()
            Hint.show(L("Added to the item before"))
        } catch {
            model.report(error)
        }
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, key: String = "", _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }
}
