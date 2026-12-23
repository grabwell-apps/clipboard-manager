import AppKit
import ClipCore
import SwiftUI

// MARK: Snippets in the app (M9)

/// Where the self-test keeps its snippets file, so the real one is never touched.
enum SnippetPaths {
    static var home: URL {
        System.selfTest
            ? FileManager.default.temporaryDirectory.appendingPathComponent("gwc-selftest-snippets-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            : AppPaths.supportDirectory
    }
}

extension AppController {
    func setUpSnippets() {
        model.snippetStore = snippetStore
        snippetStore.load()
        snippetStore.onChange.append { [weak self] in
            guard let self else { return }
            self.expander.update()
            self.popup.state.refreshResults()
        }
        popup.useSnippet = { [weak self] s, paste, press in self?.snippetPaster.use(s, paste: paste, pressPaste: press) }
        popup.openSnippets = { [weak self] id in self?.showSnippets(id) }
        snippetPaster.ask = { [weak self] title, asks, done in self?.showAskForm(title, asks, done) }
        model.newSnippet = { [weak self] items in self?.newSnippets(from: items) }
        status.openSnippets = { [weak self] in self?.showSnippets(nil) }
        model.onSettingsChange.append { [weak self] old, new in
            guard let self else { return }
            if old.snippetsShortcut != new.snippetsShortcut { self.snippetsHotKey.register(new.snippetsShortcut) }
            if old.watchSnippetsFile != new.watchSnippetsFile { self.snippetStore.updateWatch() }
            if old.expansionEnabled != new.expansionEnabled || old.expansionMode != new.expansionMode
                || old.keepDelimiter != new.keepDelimiter || old.expandInsideWords != new.expandInsideWords {
                if new.expansionEnabled && !old.expansionEnabled && !System.accessibilityGranted { System.requestAccessibility() }
                self.expander.update()
            }
            if old.snippetsInSearch != new.snippetsInSearch { self.popup.state.refreshResults() }
        }
    }

    func startSnippets() {
        snippetsHotKey.register(model.settings.snippetsShortcut)
        snippetStore.updateWatch()
        snippetStore.backupIfDue()
        expander.update()
        if !System.selfTest {
            // Accessibility may be allowed while we run; the expander starts then.
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.expander.update()
            }
            // Once a day: the dated snippet backup, when due.
            let t = Timer(timeInterval: 86400, repeats: true) { [weak self] _ in self?.snippetStore.backupIfDue() }
            RunLoop.main.add(t, forMode: .common)
        }
    }

    func showSnippets(_ id: UUID?) {
        if let id, let s = snippetStore.library.snippets.first(where: { $0.id == id }) {
            snippetsState.folder = nil
            snippetsState.search = ""
            snippetsState.selection = [s.id]
        }
        let w = window("snippets", title: L("Snippets"), content: SnippetsView(state: snippetsState, model: model),
                       style: [.titled, .closable, .resizable, .miniaturizable])
        w.contentMinSize = NSSize(width: 780, height: 460)
        present(w)
    }

    /// One snippet per history item (named after the item), opened in the Snippets window (row 17.4).
    func newSnippets(from items: [ClipItem]) {
        var made: [UUID] = []
        snippetStore.edit { lib in
            for it in items {
                let full = model.history.complete(it)
                guard let text = full.plainText, !full.isSecret else { continue }
                let s = Snippet(name: String((full.customTitle ?? full.title).prefix(60)), text: text)
                lib.snippets.append(s); made.append(s.id)
            }
        }
        guard !made.isEmpty else { return }
        snippetsState.folder = nil
        snippetsState.selection = Set(made)
        showSnippets(nil)
    }

    /// The small form for {ask …} placeholders, floating over the app in front.
    func showAskForm(_ title: String, _ asks: [Placeholders.Ask], _ done: @escaping ([String: String]?) -> Void) {
        if System.selfTest {
            System.record("ask form \(asks.map(\.label).joined(separator: ", "))")
            done(snippetTestAnswers ?? Dictionary(uniqueKeysWithValues: asks.map { ($0.label, $0.choices.first ?? $0.label) }))
            return
        }
        var panel: NSPanel?
        let view = AskFormView(title: title, asks: asks) { answers in
            panel?.close()
            done(answers)
        }
        let p = NSPanel(contentViewController: NSHostingController(rootView: view))
        p.title = title
        p.styleMask = [.titled, .closable]
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.sharingType = model.settings.hideFromCaptures ? .none : .readOnly
        panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.center()
        p.makeKeyAndOrderFront(nil)
    }
}
