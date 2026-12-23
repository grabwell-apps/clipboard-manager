import AppKit
import Charts
import ClipCore
import SwiftUI

// MARK: M21: app housekeeping: starter examples (13.15), What's New (13.18), statistics (13.19), settings files
// (13.20), moving to Applications (13.22), tips (13.23, 15.30), damaged history (13.25), setup cards (13.26),
// a second copy (13.27), the permission re-check (15.36), diagnostics (13.17, 15.37).

extension AppModel {
    /// Row 13.15: the Getting Started collection with a few examples to try. Returns how many items were added.
    @discardableResult
    func addExamples() -> Int {
        let existing = history.collectionTree().map(\.collection).first { $0.name == L(StarterContent.collectionName) }
        guard existing == nil,
              let c = saveCollection(ClipCollection(name: L(StarterContent.collectionName), symbol: StarterContent.symbol, color: "#2E7D32")) else { return 0 }
        let texts = [
            L("Press the open shortcut, type a few letters, then Return: the item pastes where you were."),
            "#3478F6",
            "12.5 * 4 + 10%",
            "https://example.com/grabwell-clipboard",
            L("- [ ] Pin an item with ⌘P\n- [ ] Save an item with ⌘S\n- [ ] Make a snippet with a keyword"),
            L("Select several rows with ⇧↓, then Return pastes them all in order."),
        ]
        var n = 0
        for t in texts.reversed() {
            if addContents([ClipContent(type: ClipType.plainText, data: Data(t.utf8))], into: c.id) != nil { n += 1 }
        }
        refresh()
        return n
    }

    /// The Getting Started collection, if it's there.
    var examplesCollection: ClipCollection? {
        history.collectionTree().map(\.collection).first { $0.name == L(StarterContent.collectionName) && $0.symbol == StarterContent.symbol }
    }

    /// Removes the examples and their collection.
    func removeExamples() {
        guard let c = examplesCollection else { return }
        let ids = items.filter { $0.collections.contains(c.id) }.map(\.id)
        delete(ids)
        deleteCollection(c)
        refresh()
    }

    /// Row 13.19.
    func usageStats() -> UsageStats { UsageStats.compute(history.items, now: clock()) }

    /// Row 13.20: the settings as a file's contents, and back.
    func importSettings(_ data: Data) throws {
        settings = try SettingsFile.read(data, keeping: settings)
    }

    func resetSettings() { settings = SettingsFile.reset(keeping: settings) }

    /// Rows 13.17, 15.37: a plain-text report with no clip contents.
    func diagnosticsReport(storeURL: URL?) -> String {
        let info = ProcessInfo.processInfo
        let df = ISO8601DateFormatter()
        var lines: [String] = []
        lines.append("Grabwell Clipboard diagnostics, \(df.string(from: Date()))")
        lines.append("Version: \(Updates.currentVersion) (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"))")
        lines.append("macOS: \(info.operatingSystemVersionString)")
        var size = 0
        var model = [CChar](repeating: 0, count: 64)
        if sysctlbyname("hw.model", &model, &size, nil, 0) == 0 || size > 0 {
            size = 64; sysctlbyname("hw.model", &model, &size, nil, 0)
            lines.append("Mac: " + String(cString: model))
        }
        lines.append("Accessibility (pasting): \(System.accessibilityGranted ? "allowed" : "not allowed")\(permissionLost ? " (was allowed before)" : "")")
        lines.append("History: \(history.items.count) items; \(memoryOnlyReason != nil || storeURL == nil ? "in memory only" : "on disk")"
                     + (historyLocked ? "; locked" : "") + (settings.paused ? "; paused" : ""))
        if let storeURL, let a = try? FileManager.default.attributesOfItem(atPath: storeURL.path), let n = a[.size] as? NSNumber {
            lines.append("History file: \(ByteCountFormatter.string(fromByteCount: n.int64Value, countStyle: .file))")
        }
        let stats = usageStats()
        lines.append("Kinds: " + stats.byCategory.map { "\($0.0.rawValue) \($0.1)" }.joined(separator: ", "))
        lines.append("Collections: \(collections.count); snippets: \(snippetStore?.library.snippets.count ?? 0)")
        if let d = damagedFile { lines.append("Damaged history put aside as: \(d)") }
        lines.append("")
        lines.append("Settings (text, paths and lists are not shown):")
        for (k, v) in Diagnostics.settingsSummary(settings) { lines.append("  \(k): \(v)") }
        lines.append("")
        lines.append("Refused copies:")
        for r in refusals.prefix(20) { lines.append("  \(df.string(from: r.at))  \(r.reason)") }
        lines.append("")
        lines.append("Events\(diagnostics.isRecording(now: clock()) ? " (recording)" : ""):")
        for e in diagnostics.events.suffix(300) { lines.append("  \(df.string(from: e.at))  \(e.text)") }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Row 15.37: record details (no contents) for ten minutes.
    func recordDiagnostics(_ on: Bool) {
        diagnostics.recordingUntil = on ? clock().addingTimeInterval(600) : nil
        diagnostics.add(on ? "recording started" : "recording stopped", at: clock(), always: true)
        notify()
    }
}

// MARK: Tips (rows 13.23, 15.30)

enum TipList {
    static var all: [String] {
        [
            L("Type to search the popup straight away; Tab moves between the tabs."),
            L("Hold ⇧ and press ↓ to mark several items, then Return pastes them all in order."),
            L("Pin an item (⌘P in the popup) and its letter pastes it any time."),
            L("Snippets: type a keyword anywhere and it becomes your saved text."),
            L("The paste queue collects copies and pastes them one by one with ⌘V."),
            L("Right-click an item for tools: Quick Look, QR code, Large Type, Compare and more."),
            L("Rules can skip, change or file new copies as they arrive (Settings › Advanced › Rules)."),
            L("Lock the history or a collection behind Touch ID in Settings › Privacy."),
            L("Settings › Appearance has colour themes and a tighter list for the popup."),
            L("Press the open shortcut twice quickly to open the history window (Settings › General)."),
        ]
    }
}

// MARK: Setup cards (row 13.26)

extension AppModel {
    func setupCandidates(app: AppController) -> Set<SetupCard> {
        var c = Set<SetupCard>()
        if permissionLost { c.insert(.permissionLost) }
        else if !System.accessibilityGranted { c.insert(.accessibility) }
        if damagedFile != nil { c.insert(.damagedHistory) }
        if AppLocation.shouldOffer(bundlePath: Bundle.main.bundlePath, home: NSHomeDirectory(), alreadyOffered: false), !System.selfTest {
            c.insert(.moveToApplications)
        }
        if !LaunchAtLogin.isEnabled { c.insert(.startAtLogin) }
        if history.items.count < 3, examplesCollection == nil { c.insert(.examples) }
        return c
    }
}

struct SetupCardsView: View {
    @Bindable var model: AppModel
    let app: AppController

    var body: some View {
        let cards = SetupCard.visible(model.setupCandidates(app: app), dismissed: model.settings.dismissedCards)
        if !cards.isEmpty {
            VStack(spacing: 6) {
                ForEach(cards, id: \.self) { card in cardView(card) }
            }
            .padding(.horizontal, 12).padding(.top, 8)
        }
    }

    func cardView(_ card: SetupCard) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol(card)).font(.title3).foregroundStyle(card == .permissionLost || card == .damagedHistory ? Color.orange : Color.accentColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(title(card)).font(.callout.bold())
                Text(text(card)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack { actions(card) }.controlSize(.small)
            }
            Spacer(minLength: 0)
            if card.dismissible {
                Button { model.settings.dismissedCards.append(card.rawValue) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help(L("Don't show this again")).accessibilityLabel(L("Close"))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
    }

    func symbol(_ c: SetupCard) -> String {
        switch c {
        case .permissionLost: return "exclamationmark.triangle.fill"
        case .damagedHistory: return "externaldrive.badge.exclamationmark"
        case .accessibility: return "hand.tap"
        case .moveToApplications: return "folder"
        case .startAtLogin: return "power"
        case .examples: return "graduationcap"
        }
    }

    func title(_ c: SetupCard) -> String {
        switch c {
        case .permissionLost: return L("Pasting stopped working")
        case .damagedHistory: return L("Your old history couldn't be opened")
        case .accessibility: return L("Let it paste for you")
        case .moveToApplications: return L("Move to Applications")
        case .startAtLogin: return L("Start with your Mac")
        case .examples: return L("New here?")
        }
    }

    func text(_ c: SetupCard) -> String {
        switch c {
        case .permissionLost: return String(format: L("macOS no longer lets Grabwell Clipboard paste, which often happens after an update. Allow it again under %@ (remove it from the list and add it back if it's already ticked)."), PastePermission.name)
        case .damagedHistory: return String(format: L("A new history was started; the old file is kept as %@. A backup can bring items back."), model.damagedFile ?? "")
        case .accessibility: return String(format: L("Allow Grabwell Clipboard under %@ so a pick pastes straight into your app."), PastePermission.name)
        case .moveToApplications: return L("Apps run best from the Applications folder, and starting at login needs it.")
        case .startAtLogin: return L("Copies are only kept while the app runs. Open it when you log in so none are missed.")
        case .examples: return L("Add a Getting Started collection with a few examples to try; remove it with one click.")
        }
    }

    @ViewBuilder func actions(_ c: SetupCard) -> some View {
        switch c {
        case .permissionLost, .accessibility: Button(L("Allow…")) { PastePermission.ask() }
        case .damagedHistory:
            Button(L("Restore from Backup…")) { _ = Export.restore(model) }
            Button(L("Show in Finder")) { app.revealDamaged() }
        case .moveToApplications: Button(L("Move…")) { app.offerMove(force: true) }
        case .startAtLogin: Button(L("Open at Login")) { _ = LaunchAtLogin.set(true); model.notify() }
        case .examples: Button(L("Add Examples")) { model.addExamples() }
        }
    }
}

// MARK: The app controller's part

extension AppController {
    func setUpHousekeeping() {
        let s = model.settings
        if s.firstUseAt == nil { model.settings.firstUseAt = model.clock() }
        // Row 13.18: What's New after an update (a first run only remembers the version).
        let current = Updates.currentVersion
        if !WhatsNew.toShow(current: current, lastSeen: s.lastSeenVersion).isEmpty, s.welcomeDone { showWhatsNew(since: s.lastSeenVersion) }
        if s.lastSeenVersion != current { model.settings.lastSeenVersion = current }
        // Row 15.36 and 13.23: checked now, then every 30 s (permission) and every 6 hours (tips).
        checkPermission()
        housekeepingTimer?.invalidate()
        guard !System.selfTest else { return }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.checkPermission()
            self.tipTick += 1
            if self.tipTick % 720 == 1 { self.showTipIfDue() }
        }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        housekeepingTimer = t
        DistributedNotificationCenter.default().addObserver(forName: .init(SingleInstance.showNotification), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.popup.open(byShortcut: false) }
        }
        if !model.settings.welcomeDone { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.offerMove(force: false) }
    }

    /// Row 15.36: notices when pasting permission goes away (often after an update of an ad-hoc signed app).
    func checkPermission(granted: Bool = System.accessibilityGranted) {
        if granted {
            if !model.settings.accessibilityWasGranted { model.settings.accessibilityWasGranted = true }
            if model.permissionLost { model.permissionLost = false; model.notify() }
        } else if model.settings.accessibilityWasGranted, !model.permissionLost {
            model.permissionLost = true
            model.notify()
            System.notify(title: L("Pasting stopped working"),
                          body: String(format: L("Allow Grabwell Clipboard again under %@."), PastePermission.name))
        }
    }

    /// Rows 13.23, 15.30: the next tip, when one is due.
    func showTipIfDue() {
        let s = model.settings
        guard s.tipsOn, let i = Tips.due(count: TipList.all.count, shown: s.tipsShown, firstUse: s.firstUseAt, lastTip: s.lastTipAt, now: model.clock()) else { return }
        System.notify(title: L("Grabwell Clipboard tip"), body: TipList.all[i])
        model.settings.tipsShown = i + 1
        model.settings.lastTipAt = model.clock()
    }

    func showWhatsNew(since: String) {
        let w = window("whatsnew", title: L("What's New"), content: WhatsNewView(entries: WhatsNew.toShow(current: Updates.currentVersion, lastSeen: since.isEmpty ? "0" : since)) { [weak self] in
            self?.windows["whatsnew"]?.close()
        }, style: [.titled, .closable])
        present(w)
    }

    func showStatistics() {
        windows["stats"]?.close(); windows["stats"] = nil
        let w = window("stats", title: L("Statistics"), content: StatsView(stats: model.usageStats()), style: [.titled, .closable, .resizable])
        w.contentMinSize = StatsView.minSize
        present(w)
    }

    func showDiagnostics() {
        windows["diagnostics"]?.close(); windows["diagnostics"] = nil
        let w = window("diagnostics", title: L("Diagnostics"), content: DiagnosticsView(model: model, make: { [weak self] in
            self?.model.diagnosticsReport(storeURL: self?.storeURL) ?? ""
        }) { [weak self] text in
            self?.saveText(text, name: "Grabwell Clipboard diagnostics.txt")
        }, style: [.titled, .closable, .resizable])
        w.contentMinSize = NSSize(width: 520, height: 360)
        present(w)
    }

    /// Row 13.20.
    func exportSettings() {
        saveData(SettingsFile.export(model.settings), name: "Grabwell Clipboard settings.json")
    }

    func importSettings(from given: URL? = nil) {
        guard let url = given ?? openFile() else { return }
        guard System.ask(L("Replace your settings with the ones in this file?"), info: L("Your history, snippets and collections stay as they are."),
                         buttons: [L("Replace Settings"), L("Cancel")]) == 0 else { return }
        do {
            try model.importSettings(Data(contentsOf: url))
        } catch {
            System.tell(L("That file can't be used."), info: L("It isn't a Grabwell Clipboard settings file, or it comes from a newer version."))
        }
    }

    func resetAllSettings() {
        guard System.ask(L("Reset all settings to their defaults?"), info: L("Your history, snippets and collections stay as they are."),
                         buttons: [L("Reset Settings"), L("Cancel")]) == 0 else { return }
        model.resetSettings()
    }

    private func openFile() -> URL? {
        if System.selfTest { System.record("choose settings file"); return nil }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        return p.runModal() == .OK ? p.url : nil
    }

    func saveText(_ text: String, name: String) { saveData(Data(text.utf8), name: name) }

    func saveData(_ data: Data, name: String) {
        if System.selfTest { return System.record("save \(name) (\(data.count) bytes)") }
        let p = NSSavePanel()
        p.nameFieldStringValue = name
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try data.write(to: url) } catch { model.report(error) }
    }

    /// Row 13.22: offers to move the app into Applications (once, or again from the setup card).
    func offerMove(force: Bool) {
        let path = Bundle.main.bundlePath
        guard AppLocation.shouldOffer(bundlePath: path, home: NSHomeDirectory(), alreadyOffered: !force && model.settings.moveOffered) else { return }
        model.settings.moveOffered = true
        let r = System.ask(L("Move Grabwell Clipboard to the Applications folder?"),
                           info: L("It then opens from there. Starting at login and updates work best that way."),
                           buttons: [L("Move to Applications"), L("Not Now")])
        guard r == 0 else { return }
        moveToApplications(from: path)
    }

    private func moveToApplications(from path: String) {
        let dest = AppLocation.destination(for: path)
        if System.selfTest { return System.record("move to \(dest)") }
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: dest) {
                guard System.ask(L("Replace the copy already in Applications?"), info: "", buttons: [L("Replace"), L("Cancel")]) == 0 else { return }
                try fm.trashItem(at: URL(fileURLWithPath: dest), resultingItemURL: nil)
            }
            if AppLocation.mustCopy(path) { try fm.copyItem(atPath: path, toPath: dest) } else { try fm.moveItem(atPath: path, toPath: dest) }
            // The user chose to keep this app: the copy in Applications opens without the download warning again.
            removexattr(dest, "com.apple.quarantine", XATTR_NOFOLLOW)
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: dest), configuration: cfg) { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        } catch {
            System.tell(L("The app couldn't be moved."), info: error.localizedDescription)
        }
    }

    func revealDamaged() {
        guard let name = model.damagedFile else { return }
        let url = AppPaths.supportDirectory.appendingPathComponent(name)
        if System.selfTest { return System.record("reveal \(name)") }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// Row 13.27: started while another copy runs: say so, bring the other one's history up, and quit.
enum SecondCopy {
    /// Returns true when this copy should quit.
    static func check() -> Bool {
        guard let id = Bundle.main.bundleIdentifier, !System.selfTest else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier)
        guard SingleInstance.shouldStepAside(running: others, me: ProcessInfo.processInfo.processIdentifier) else { return false }
        DistributedNotificationCenter.default().postNotificationName(.init(SingleInstance.showNotification), object: nil, userInfo: nil, deliverImmediately: true)
        System.tell(L("Grabwell Clipboard is already open."), info: L("Its history has been opened for you. Look for its icon in the menu bar."))
        return true
    }
}

// MARK: Views

struct WhatsNewView: View {
    let entries: [WhatsNew.Entry]
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage ?? NSImage()).resizable().frame(width: 48, height: 48)
                Text(String(format: L("What's new in Grabwell Clipboard %@"), Updates.currentVersion)).font(.title2.bold())
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(entries, id: \.version) { e in
                        if entries.count > 1 { Text(e.version).font(.headline) }
                        ForEach(e.lines, id: \.self) { line in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "sparkle").foregroundStyle(Color.accentColor).font(.caption)
                                Text(L(line)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack { Spacer(); Button(L("Continue"), action: done).keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 500, height: 480)
    }
}

/// Row 13.19: new items per day, kinds and apps.
struct StatsView: View {
    let stats: UsageStats
    @State private var hovered: Date?
    static let minSize = NSSize(width: 560, height: 520)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    tile(L("Items"), stats.items)
                    tile(L("Copies"), stats.copies)
                    tile(L("Pasted"), stats.pasted)
                    tile(L("Saved or pinned"), stats.saved + stats.pinned)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("New items per day")).font(.headline)
                        Spacer()
                        if let d = hovered, let day = stats.days.first(where: { $0.start == d }) {
                            Text(day.start.formatted(.dateTime.weekday(.abbreviated).day().month()) + " · " + String(format: L("%d items"), day.copies))
                                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    Chart(stats.days, id: \.start) { d in
                        BarMark(x: .value(L("Day"), d.start, unit: .day), y: .value(L("Items"), d.copies), width: .ratio(0.6))
                            .foregroundStyle(Color.accentColor.opacity(hovered == nil || hovered == d.start ? 1 : 0.45))
                            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                            .accessibilityLabel(d.start.formatted(date: .abbreviated, time: .omitted))
                            .accessibilityValue(String(format: L("%d items"), d.copies))
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day, count: 2)) { _ in
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { _ in
                            AxisGridLine().foregroundStyle(.separator.opacity(0.6))
                            AxisValueLabel()
                        }
                    }
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let p):
                                        let x = p.x - (proxy.plotFrame.map { geo[$0].origin.x } ?? 0)
                                        if let date: Date = proxy.value(atX: x) { hovered = Calendar.current.startOfDay(for: date) }
                                    case .ended: hovered = nil
                                    }
                                }
                        }
                    }
                    .frame(height: 180)
                    Text(L("Counted from the items still in your history.")).font(.caption).foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("Kinds")).font(.headline)
                        ForEach(stats.byCategory, id: \.0) { c, n in
                            HStack { Label(L(c.title), systemImage: c.symbol); Spacer(); Text("\(n)").monospacedDigit().foregroundStyle(.secondary) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("Busiest apps")).font(.headline)
                        if stats.topApps.isEmpty { Text(L("None yet")).foregroundStyle(.secondary) }
                        ForEach(stats.topApps, id: \.0) { a, n in
                            HStack {
                                if let icon = AppIcons.icon(a) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                                Text(AppIcons.name(a) ?? a).lineLimit(1)
                                Spacer()
                                Text("\(n)").monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(String(format: L("History size: %@"), ByteCountFormatter.string(fromByteCount: Int64(stats.bytes), countStyle: .file)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
    }

    func tile(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text("\(value)").font(.title.weight(.semibold)).monospacedDigit()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .accessibilityElement(children: .combine)
    }
}

/// Rows 13.17, 15.37: the report, with Copy and Save, and recording for ten minutes.
struct DiagnosticsView: View {
    @Bindable var model: AppModel
    let make: () -> String
    let save: (String) -> Void
    @State private var report: String

    init(model: AppModel, make: @escaping () -> String, save: @escaping (String) -> Void) {
        self.model = model; self.make = make; self.save = save
        _report = State(initialValue: make())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("This report has no clip contents: only versions, counts, sizes, settings (text and paths left out) and events. Read it before sending it to anyone."))
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(report).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(.separator)
            HStack {
                Toggle(L("Record details for 10 minutes"), isOn: Binding(get: { model.diagnostics.isRecording(now: model.clock()) },
                                                                        set: { model.recordDiagnostics($0); report = make() }))
                Spacer()
                Button(L("Refresh")) { report = make() }
                Button(L("Copy")) {
                    if System.selfTest { System.record("copy report"); return }
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(report, forType: .string)
                }
                Button(L("Save…")) { save(report) }
            }
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 360)
    }
}
