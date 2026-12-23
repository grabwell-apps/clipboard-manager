import AppKit
import ClipCore
import SwiftUI

// MARK: M13: rules and actions (rows 18.1–18.4, 15.28, 16.9, 9.20, 9.22, 9.23, 1.23, 1.25, 8.26)

extension System {
    /// Runs a user's action. The self-test replaces it, so no command or shortcut ever runs there.
    nonisolated(unsafe) static var testActionRunner: ((CustomAction, String) -> Result<String, ActionError>)?

    static func runAction(_ a: CustomAction, _ input: String, filters: [TextFilter] = []) -> Result<String, ActionError> {
        // Filters and text tools only change text, so the self-test runs them for real.
        if a.kind == .filter || a.kind == .transform { if selfTest { record("run action \(a.name)") }; return ActionRunner.run(a, input: input, filters: filters) }
        if selfTest {
            record("run action \(a.name)")
            return testActionRunner?(a, input) ?? .success(input)
        }
        return ActionRunner.run(a, input: input)
    }
}

extension AppModel {
    func logRule(_ outcome: RuleOutcome, _ what: String, ok: Bool = true) {
        actionLog.add(ActionLogEntry(date: Date(), source: .rule, name: outcome.matched.joined(separator: ", "), ok: ok, message: what))
    }

    func logAction(_ name: String, ok: Bool, _ message: String) {
        actionLog.add(ActionLogEntry(date: Date(), source: .action, name: name, ok: ok, message: message))
    }

    func action(_ id: UUID) -> CustomAction? { settings.customActions.first { $0.id == id } }

    /// A short account of what the rules did, for the log.
    static func describe(_ o: RuleOutcome) -> String {
        var parts: [String] = []
        if o.text != nil { parts.append(L("text changed")) }
        if o.plainOnly { parts.append(L("plain text kept")) }
        if !o.tags.isEmpty { parts.append(String(format: L("tagged %@"), o.tags.joined(separator: ", "))) }
        if !o.collections.isEmpty { parts.append(L("added to a collection")) }
        if o.pin { parts.append(L("pinned")) }
        if o.save { parts.append(L("saved")) }
        if o.title != nil { parts.append(L("renamed")) }
        if let s = o.clearAfter { parts.append(String(format: L("clipboard cleared after %d s"), s)) }
        if let m = o.deleteAfter { parts.append(String(format: L("forgotten after %d min"), m)) }
        if !o.actions.isEmpty { parts.append(L("action started")) }
        return parts.isEmpty ? L("matched") : parts.joined(separator: "; ")
    }
}

extension AppController {
    func setUpRules() {
        model.ruleEffects = { [weak self] outcome, item in self?.applyRuleEffects(outcome, to: item) }
        model.runRulesOn = { [weak self] item in
            guard let self else { return }
            let o = self.runRules(on: item, trigger: nil)
            Hint.show(o.isEmpty ? L("No rule matched.") : String(format: L("Rules: %@"), o.matched.joined(separator: ", ")))
        }
        model.runActionOn = { [weak self] a, item in self?.runAction(a, on: item) }
        model.openRules = { [weak self] in self?.showRules() }
        model.onOversize = { [weak self] bytes in self?.offerSaveAnyway(bytes) }
        model.runFilterOn = { [weak self] f, item in self?.runAction(AppModel.filterAction(f, output: .newItem), on: item) }
        model.listeners.append { [weak self] in self?.scheduleExpiry() }
        model.onSettingsChange.append { [weak self] old, new in
            guard let self else { return }
            if old.copyRules != new.copyRules || old.appendOnDoubleCopy != new.appendOnDoubleCopy || old.rulesOn != new.rulesOn {
                self.updateCopyMonitor()
            }
            if old.customActions != new.customActions || old.textFilters.map(\.id) != new.textFilters.map(\.id) {
                let ids = Set(new.customActions.map(\.id))
                let kept = KeyBindings.pruned(new.keyBindings, items: Set(self.model.items.map(\.id)),
                                              collections: Set(self.model.history.collections.map(\.id)), actions: ids,
                                              filters: Set(new.textFilters.map(\.id)))
                if kept != new.keyBindings { self.model.settings.keyBindings = kept }
            }
        }
    }

    func showRules(_ place: RulesPlace? = nil) {
        if let place { rulesState.place = place }
        let w = window("rules", title: L("Rules and Actions"), content: RulesView(state: rulesState, model: model))
        w.minSize = RulesView.minSize
        present(w)
    }

    /// Double-copy rules need the ⌘C watcher too.
    var hasDoubleCopyRules: Bool { model.settings.rulesOn && model.settings.copyRules.contains { $0.enabled && $0.trigger == .doubleCopy } }

    // MARK: After a rule matched

    func applyRuleEffects(_ o: RuleOutcome, to item: ClipItem) {
        model.logRule(o, AppModel.describe(o))
        if o.pin, !item.isPinned { try? model.history.togglePin(item.id) }
        for n in o.notices { System.notify(title: String(format: L("Rule: %@"), o.matched.last ?? ""), body: n) }
        for s in o.sounds { System.play(s) }
        if o.writeBack, o.changesContents, let fresh = model.history.item(item.id) { model.clipboard.write(model.history.complete(fresh)) }
        if let secs = o.clearAfter { clearClipboard(after: TimeInterval(secs)) }
        for id in o.actions {
            guard let a = model.action(id) else { model.logAction(L("Missing action"), ok: false, L("The rule names an action that was removed.")); continue }
            runAction(a, on: item)
        }
        model.refresh()
    }

    /// Row 9.22: clears the clipboard after a delay, unless something else was copied meanwhile.
    func clearClipboard(after seconds: TimeInterval) {
        let mark = model.clipboard.pasteboard.changeCount
        System.later(seconds) { [weak self] in
            guard let self, self.model.clipboard.pasteboard.changeCount == mark else { return }
            self.model.clipboard.clear()
            System.record("clipboard cleared by a rule")
        }
    }

    /// Rows 9.22, 15.28: the next item a rule said to forget goes at its time (the ten-minute check is the backstop).
    func scheduleExpiry() {
        guard !System.selfTest else { return }
        expiryTimer?.invalidate()
        guard let next = model.history.items.compactMap(\.expiresAt).min() else { return }
        let t = Timer(fire: max(next, Date().addingTimeInterval(1)), interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            do { try self.model.history.trim() } catch { self.model.report(error) }
            self.model.refresh()
        }
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common)
        expiryTimer = t
    }

    // MARK: Running rules on demand (row 18.2)

    /// Runs the rules on one item (all of them, or only those for `trigger`), changing it in place; "Don't keep"
    /// removes it. Undoable. Returns what happened.
    @discardableResult
    func runRules(on item: ClipItem, trigger: RuleTrigger?) -> RuleOutcome {
        guard !item.isSecret else { return RuleOutcome() }
        let full = model.history.complete(item)
        let o = Rules.run(model.settings.copyRules, on: RuleInput(full), trigger: trigger)
        guard !o.isEmpty else { return o }
        if o.skip {
            model.delete(full)
            model.logRule(o, L("Removed (Don't keep)"))
            return o
        }
        model.rememberEditing(full.id)
        var changed = full
        o.apply(to: &changed, now: model.clock())
        do { try model.history.update(changed, contents: o.changesContents) } catch { model.report(error) }
        if let fresh = model.history.item(full.id) { applyRuleEffects(o, to: fresh) }
        return o
    }

    /// Run Rules (± paste): on the newest copy, with every enabled rule.
    func runRulesNow(paste: Bool) {
        model.tick()
        guard let newest = model.history.items.max(by: { $0.lastCopiedAt < $1.lastCopiedAt }) else { return Hint.show(L("The history is empty.")) }
        let o = runRules(on: newest, trigger: nil)
        if o.isEmpty { return Hint.show(L("No rule matched.")) }
        if o.skip { return Hint.show(L("A rule removed the copy.")) }
        if let fresh = model.history.item(newest.id) { model.clipboard.write(model.history.complete(fresh)) }
        Hint.show(String(format: L("Rules: %@"), o.matched.joined(separator: ", ")))
        if paste, System.accessibilityGranted { System.whenKeysReleased { System.pressPaste() } }
    }

    // MARK: Actions (rows 18.3, 8.26)

    /// Runs an action on an item; the result goes where the action says.
    func runAction(_ a: CustomAction, on item: ClipItem) {
        guard let text = RuleInput(model.history.complete(item)).text else {
            return model.logAction(a.name, ok: false, ActionError.noText.message)
        }
        run(a, input: text) { [weak self] result in self?.deliver(result, of: a, item: item, selection: false) }
    }

    /// The action's key: works on the text selected in the app in front (copied with ⌘C when Accessibility
    /// can't read it), and the result replaces the selection when the action says "replace".
    func actionOnSelection(_ id: UUID) {
        guard let a = model.action(id) else { return Hint.show(L("That action no longer exists.")) }
        actionOnSelection(a)
    }

    /// Row 8.15: a filter's key runs it on the selection and pastes the result over it.
    func filterOnSelection(_ id: UUID) {
        guard let f = model.filter(id) else { return Hint.show(L("That filter no longer exists.")) }
        actionOnSelection(AppModel.filterAction(f, output: .replace))
    }

    func actionOnSelection(_ a: CustomAction) {
        selectedText { [weak self] text in
            guard let self else { return }
            guard let text, !text.isEmpty else { return Hint.show(L("Nothing is selected.")) }
            self.run(a, input: text) { [weak self] result in self?.deliver(result, of: a, item: nil, selection: true) }
        }
    }

    /// The selected text: read through Accessibility, or copied with ⌘C (the clipboard is put back afterwards).
    func selectedText(_ done: @escaping (String?) -> Void) {
        System.whenKeysReleased { [weak self] in
            guard let self else { return }
            if let t = System.selectedText(), !t.isEmpty { return done(t) }
            guard System.accessibilityGranted else { return done(nil) }
            let before = self.model.clipboard.read(), mark = self.model.clipboard.pasteboard.changeCount
            System.pressCopy()
            System.later(0.3) { [weak self] in
                guard let self else { return }
                guard self.model.clipboard.pasteboard.changeCount != mark else { return done(nil) }
                let text = ClipItem(contents: self.model.clipboard.read()).plainText
                // Our own reading of the selection isn't a copy the user made.
                _ = self.model.clipboard.changesSinceLastCheck()
                self.model.restoreClipboard(before, after: 0)
                done(text)
            }
        }
    }

    private func run(_ a: CustomAction, input: String, done: @escaping (Result<String, ActionError>) -> Void) {
        let filters = model.settings.textFilters
        if System.selfTest { return done(System.runAction(a, input, filters: filters)) }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = System.runAction(a, input, filters: filters)
            DispatchQueue.main.async { done(r) }
        }
    }

    private func deliver(_ result: Result<String, ActionError>, of a: CustomAction, item: ClipItem?, selection: Bool) {
        switch result {
        case .failure(let e):
            model.logAction(a.name, ok: false, e.message)
            Hint.show(String(format: L("“%@” failed: %@"), a.name, e.message))
        case .success(let out):
            model.logAction(a.name, ok: true, out.isEmpty ? L("No output") : RowText.make(out, specialSymbols: false, limit: 80))
            switch a.output {
            case .nothing: break
            case .clipboard:
                model.clipboard.write(text: out)
                Hint.show(L("Copied"))
            case .newItem:
                if let added = model.newItem(text: out, name: nil, saved: false, collection: nil) { model.clipboard.write(added) }
                model.refresh()
            case .replace where !selection && item != nil:
                guard let item, var it = model.history.item(item.id) else { return }
                model.rememberEditing(it.id)
                it = model.history.complete(it)
                it.contents = [ClipContent(type: ClipType.plainText, data: Data(out.utf8))]
                it.title = ClipItem.makeTitle(it.contents)
                it.savedFingerprint = it.computedFingerprint
                try? model.history.update(it, contents: true)
                model.refresh()
            case .replace, .paste:
                guard System.accessibilityGranted else { model.clipboard.write(text: out); return Hint.show(L("Copied")) }
                let before = model.clipboard.read()
                model.clipboard.write(text: out)
                model.clipboard.markTransient()
                System.pressPaste()
                model.restoreClipboard(before, after: 0.4)
            }
        }
    }

    // MARK: Keeping on purpose (row 1.23)

    /// Keeps what's on the clipboard now, even while recording is paused or the app is ignored.
    func keepClipboardNow() {
        let contents = model.clipboard.read()
        _ = model.clipboard.changesSinceLastCheck()
        guard !contents.isEmpty, model.capture(contents, application: AppModel.frontmostBundleID(), forced: true) != nil else {
            return Hint.show(L("Nothing on the clipboard to keep."))
        }
        model.refresh()
        Hint.show(L("Kept"))
    }

    /// Keeps the text selected in the app in front as a new item.
    func keepSelectionNow() {
        selectedText { [weak self] text in
            guard let self else { return }
            guard let text, !text.isEmpty else { return Hint.show(L("Nothing is selected.")) }
            let contents = [ClipContent(type: ClipType.plainText, data: Data(text.utf8))]
            guard self.model.capture(contents, application: AppModel.frontmostBundleID(), forced: true) != nil else { return }
            self.model.refresh()
            Hint.show(L("Kept"))
        }
    }

    // MARK: Save Anyway (row 1.25)

    func offerSaveAnyway(_ bytes: Int) {
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        let text = String(format: L("Not kept: %@ is over the %d MB limit."), size, model.settings.maxCopyMB)
        if System.selfTest { return System.record("offer save anyway \(bytes)") }
        Notice.show(text, buttons: [(L("Save Anyway"), { [weak self] in self?.saveAnyway() }),
                                    (L("Change Limit…"), { [weak self] in self?.showSettings(tab: .storage) })])
    }

    @discardableResult
    func saveAnyway() -> ClipItem? {
        guard let o = model.oversize else { return nil }
        model.oversize = nil
        let item = model.capture(o.contents, application: o.app, forced: true)
        model.refresh()
        if item != nil { Hint.show(L("Saved")) }
        return item
    }
}

/// A notice near the top right with a few buttons; it goes away after 10 s or a click (row 1.25).
enum Notice {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static func show(_ text: String, buttons: [(String, () -> Void)]) {
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.hidesOnDeactivate = false
            return p
        }()
        panel = p
        let host = NSHostingView(rootView: NoticeView(text: text, buttons: buttons.map { b in (b.0, { hide(); b.1() }) }, close: hide))
        p.contentView = host
        let size = host.fittingSize
        if let screen = NSScreen.main?.visibleFrame {
            p.setFrame(NSRect(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 16, width: size.width, height: size.height), display: true)
        }
        p.orderFrontRegardless()
        hideWork?.cancel()
        let w = DispatchWorkItem { hide() }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: w)
    }

    static func hide() { panel?.orderOut(nil) }
}

struct NoticeView: View {
    let text: String
    let buttons: [(String, () -> Void)]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(L("Ignore"), action: close)
                ForEach(buttons.indices, id: \.self) { i in Button(buttons[i].0, action: buttons[i].1) }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
