import AppKit
import ClipCore
import Combine
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, storage, appearance, privacy, snippets, shortcuts, ignore, advanced
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return L("General")
        case .storage: return L("Storage")
        case .appearance: return L("Appearance")
        case .privacy: return L("Privacy")
        case .snippets: return L("Snippets")
        case .shortcuts: return L("Shortcuts")
        case .ignore: return L("Ignore")
        case .advanced: return L("Advanced")
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .storage: return "internaldrive"
        case .appearance: return "paintbrush"
        case .privacy: return "hand.raised"
        case .snippets: return "text.quote"
        case .shortcuts: return "keyboard"
        case .ignore: return "nosign"
        case .advanced: return "slider.horizontal.3"
        }
    }
}

/// Which Settings tab is showing, so other windows can open Settings on a given tab.
@Observable final class SettingsNav {
    var tab: SettingsTab
    init(_ tab: SettingsTab = .general) { self.tab = tab }
}

/// Settings: eight tabs. Each tab scrolls when the window is shorter than its content, and the window can't be
/// made narrower than its controls (or its tab bar).
struct SettingsView: View {
    @Bindable var model: AppModel
    let app: AppController
    @Bindable var nav: SettingsNav
    /// Wide enough for the controls and for the tab bar in the language in use (Spanish and French titles are
    /// longer than English ones).
    static var minWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let tabs = SettingsTab.allCases.reduce(CGFloat(0)) { $0 + ($1.title as NSString).size(withAttributes: [.font: font]).width + 26 }
        return max(680, (tabs + 60).rounded(.up))
    }

    init(model: AppModel, app: AppController, tab: SettingsTab = .general, nav: SettingsNav? = nil) {
        self.model = model
        self.app = app
        self.nav = nav ?? SettingsNav(tab)
    }

    var body: some View {
        TabView(selection: $nav.tab) {
            ForEach(SettingsTab.allCases) { t in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ManagedBanner(model: model)
                        page(t)
                    }
                    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                }
                .tabItem { Label(t.title, systemImage: t.symbol) }
                .tag(t)
            }
        }
        .frame(minWidth: Self.minWidth, idealWidth: Self.minWidth, minHeight: 360, idealHeight: 560)
    }

    @ViewBuilder func page(_ t: SettingsTab) -> some View {
        switch t {
        case .general: GeneralPane(model: model, app: app)
        case .storage: StoragePane(model: model, app: app)
        case .appearance: AppearancePane(model: model)
        case .privacy: PrivacyPane(model: model)
        case .snippets: SnippetsPane(model: model, app: app)
        case .shortcuts: ShortcutsPane(model: model, app: app)
        case .ignore: IgnorePane(model: model)
        case .advanced: AdvancedPane(model: model, app: app)
        }
    }
}

/// A row with a label column, so the controls line up.
struct SettingRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).frame(width: 170, alignment: .trailing)
            VStack(alignment: .leading, spacing: 6) { content }
            Spacer(minLength: 0)
        }
    }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

// MARK: General

struct GeneralPane: View {
    @Bindable var model: AppModel
    let app: AppController
    @State private var loginEnabled = LaunchAtLogin.isEnabled
    @State private var accessibility = System.accessibilityGranted
    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingRow(label: L("Launch at login:")) {
                Toggle(L("Open Grabwell Clipboard when you log in"), isOn: $loginEnabled)
                    .onChange(of: loginEnabled) { _, on in loginEnabled = LaunchAtLogin.set(on) }
            }
            SettingRow(label: L("Open:")) {
                ShortcutField(shortcut: $model.settings.openShortcut) { app.shortcutWarning($0) }
                Note(L("Opens the history from any app. Keep the modifier keys held and press the key again to move down the list; let go to pick."))
            }
            SettingRow(label: L("Or double-tap:")) {
                Picker("", selection: $model.settings.doubleTapModifier) {
                    Text(L("Off")).tag("")
                    Text(L("⌘ Command")).tag("command")
                    Text(L("⌥ Option")).tag("option")
                    Text(L("⌃ Control")).tag("control")
                    Text(L("⇧ Shift")).tag("shift")
                }
                .labelsHidden().fixedSize()
                Note(L("Tap the key twice quickly to open the history. Works in other apps once Accessibility is allowed."))
            }
            SettingRow(label: L("Press it twice:")) {
                Picker("", selection: $model.settings.doublePress) {
                    Text(L("Closes the history")).tag(DoublePress.close)
                    Text(L("Opens the history window")).tag(DoublePress.historyWindow)
                    Text(L("Shows snippets")).tag(DoublePress.snippets)
                }
                .labelsHidden().fixedSize()
                Note(L("Let go of the keys, then press the shortcut again within half a second. Held down, it still moves down the list."))
            }
            SettingRow(label: L("Pin:")) { ShortcutField(shortcut: $model.settings.pinShortcut, requireModifier: false) }
            SettingRow(label: L("Delete:")) { ShortcutField(shortcut: $model.settings.deleteShortcut, requireModifier: false) }
            SettingRow(label: L("Preview:")) { ShortcutField(shortcut: $model.settings.previewShortcut, requireModifier: false) }
            Divider()
            SettingRow(label: L("Behaviour:")) {
                Toggle(L("Paste automatically"), isOn: $model.settings.pasteAutomatically)
                Toggle(L("Paste without formatting"), isOn: $model.settings.pasteWithoutFormatting)
                Toggle(L("Mark items already pasted"), isOn: $model.settings.markPasted)
                Picker(L("On opening, highlight:"), selection: $model.settings.openSelection) {
                    Text(L("The newest copy")).tag(OpenSelection.newest)
                    Text(L("The one before it")).tag(OpenSelection.second)
                    Text(L("The one after the last pasted")).tag(OpenSelection.afterLastPasted)
                    Text(L("Where I left it")).tag(OpenSelection.lastHighlighted)
                }
                .fixedSize()
                Note(pickNote)
                HStack(spacing: 6) {
                    Image(systemName: accessibility ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(accessibility ? .green : .orange)
                    Text(accessibility ? String(format: L("%@ is allowed: picks can paste."), PastePermission.name)
                                       : String(format: L("Pasting needs %@ permission. Until then, a pick only copies."), PastePermission.name))
                        .font(.callout)
                    if !accessibility {
                        Button(L("Allow…")) { PastePermission.ask() }
                    }
                }
            }
            SettingRow(label: L("Suggestions:")) {
                Toggle(L("Show a Suggested tab for the app you're pasting into"), isOn: $model.settings.suggestions)
                Note(L("Items you've pasted into that app before come first, then items copied from it today. Worked out on this Mac from what you paste here; the screen is never read."))
                Button(L("Forget Paste History")) { try? model.history.store.clearPastes(); model.suggested = [] }
            }
            SettingRow(label: L("Search the Web:")) {
                Picker(L("With:"), selection: $model.settings.searchEngine) {
                    ForEach(SearchEngine.allCases, id: \.self) { e in Text(e == .custom ? L("Other") : e.title).tag(e) }
                }
                .fixedSize()
                if model.settings.searchEngine == .custom {
                    TextField(L("Address with %s for the text, e.g. https://example.com/search?q=%s"), text: $model.settings.customSearch)
                    if !model.settings.customSearch.isEmpty, !WebSearch.isValidTemplate(model.settings.customSearch) {
                        Note(L("The address must start with https:// and contain %s."))
                    }
                }
                Note(L("Search the Web (in an item's menu) opens this site in your browser with the item's text. Nothing is sent until you choose it."))
            }
            SettingRow(label: L("Paste All:")) {
                Picker(L("Between items:"), selection: $model.settings.pasteAllSeparator) {
                    Text(L("New line")).tag(PasteSeparator.newline)
                    Text(L("Space")).tag(PasteSeparator.space)
                    Text(L("Tab")).tag(PasteSeparator.tab)
                    Text(L("Nothing")).tag(PasteSeparator.nothing)
                }
                .fixedSize()
                Note(L("⌘-click items (or ⇧↑/⇧↓) to mark several. Return pastes them all in order, ⌘Return one by one with each ⌘V."))
            }
            SettingRow(label: L("Search:")) {
                Picker("", selection: $model.settings.searchMode) {
                    Text(L("Exact")).tag(SearchMode.exact)
                    Text(L("Fuzzy")).tag(SearchMode.fuzzy)
                    Text(L("Regular expression")).tag(SearchMode.regexp)
                    Text(L("Mixed")).tag(SearchMode.mixed)
                }
                .labelsHidden().fixedSize()
                Note(L("Exact finds the text anywhere, ignoring case. Fuzzy tolerates typos. Regular expressions are case-sensitive. Mixed tries each in turn."))
                Note(L("Outside regular expressions you can also write: \"exact words\", -leave out, a OR b, word* for any ending, ^ at a line's start, $ at its end."))
                Toggle(L("Also find text typed with another keyboard layout"), isOn: $model.settings.searchAcrossLayouts)
                HStack {
                    Text(L("Search after"))
                    Slider(value: $model.settings.searchDelay, in: 0...1, step: 0.1).frame(width: 140)
                    Text(model.settings.searchDelay == 0 ? L("each key") : String(format: L("%.1f s"), model.settings.searchDelay)).monospacedDigit()
                }
            }
            SettingRow(label: L("Sounds and alerts:")) {
                Toggle(L("Play a sound for each new copy"), isOn: $model.settings.soundOnCopy)
                Toggle(L("Play a sound when pasting"), isOn: $model.settings.soundOnPaste)
                Toggle(L("Show a notification for each new copy"), isOn: $model.settings.notifyOnCopy)
                Button(L("Notification settings…")) { System.open(.notifications) }.buttonStyle(.link)
            }
            SettingRow(label: L("Tools:")) {
                Toggle(L("Show links, phone numbers and dates as chips under an item"), isOn: $model.settings.showChips)
                Toggle(L("Offer Translate for text in other languages"), isOn: $model.settings.offerTranslation)
                Picker(L("Addresses open in:"), selection: $model.settings.mapsApp) {
                    Text(L("Apple Maps")).tag(SmartLink.MapsApp.apple)
                    Text(L("Google Maps (in the browser)")).tag(SmartLink.MapsApp.google)
                }
                .fixedSize()
                Picker(L("Links open in:"), selection: $model.settings.linkApp) {
                    Text(L("Default browser")).tag(String?.none)
                    ForEach(Self.browsers, id: \.self) { id in Text(AppIcons.name(id) ?? id).tag(String?.some(id)) }
                }
                .fixedSize()
            }
            SettingRow(label: L("Apple Intelligence:")) {
                if let why = Intelligence.engine.unavailableReason {
                    Label(why, systemImage: "info.circle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(L("Available on this Mac. Summaries, rewrites and answers are made on this Mac."), systemImage: "sparkles")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle(L("Add a one-line summary to long text when it's copied"), isOn: $model.settings.autoSummaries)
            }
            SettingRow(label: L("Spotlight:")) {
                Toggle(L("Let Spotlight find my clips"), isOn: $model.settings.spotlight)
                Note(L("Code, secrets and pictures without text are never added. Turning this off removes every clip from Spotlight."))
            }
            SettingRow(label: L("Solve:")) {
                Toggle(L("Fetch currency rates once a day (uses the network)"), isOn: $model.settings.currencyRates)
                Note(L("Sums, percentages, units, tips and time zones are worked out on this Mac. Currency conversions need rates from the European Central Bank, fetched from api.frankfurter.app."))
            }
            Divider()
            ClipboardAccessRow()
        }
        .onReceive(refresh) { _ in accessibility = System.accessibilityGranted }
    }

    /// Apps that can open web links (for "Links open in").
    static let browsers: [String] = {
        guard let probe = URL(string: "https://example.com") else { return [] }
        return NSWorkspace.shared.urlsForApplications(toOpen: probe).compactMap { Bundle(url: $0)?.bundleIdentifier }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }()

    private var pickNote: String {
        let h = PickAction.hints(model.settings)
        let main = model.settings.pasteAutomatically ? L("Return copies and pastes.") : L("Return copies.")
        return main + " " + String(format: L("%@Return copies only, %@Return pastes, %@Return pastes with the other formatting."), h.copy, h.paste, h.flipped)
    }
}

/// macOS can ask before an app reads the clipboard. Shows what this Mac is set to and how to change it.
struct ClipboardAccessRow: View {
    var body: some View {
        SettingRow(label: L("Clipboard access:")) {
            Text(status).font(.callout)
            if needsAction {
                Button(L("Open Privacy settings…")) { System.open(.pasteboard) }
            }
        }
    }

    private var behaviour: String {
        if #available(macOS 26, *) {
            switch NSPasteboard.general.accessBehavior {
            case .alwaysAllow: return "allow"
            case .alwaysDeny: return "deny"
            case .ask: return "ask"
            default: return "default"
            }
        }
        return "allow"
    }

    private var needsAction: Bool { behaviour == "deny" || behaviour == "ask" }

    private var status: String {
        switch behaviour {
        case "deny": return L("macOS is set to deny Grabwell Clipboard access to the clipboard, so nothing can be recorded. Allow it in Privacy & Security › Paste from Other Apps.")
        case "ask": return L("macOS asks each time Grabwell Clipboard reads the clipboard. Choose “Allow” in Privacy & Security so copies are recorded without prompts.")
        default: return L("Grabwell Clipboard can read the clipboard.")
        }
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool { !System.selfTest && SMAppService.mainApp.status == .enabled }
    /// Returns the state after the change (it stays off when macOS refuses, e.g. for an app run from a disk image).
    static func set(_ on: Bool) -> Bool {
        if System.selfTest { System.record("launch at login \(on)"); return on }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            System.tell(L("Launch at login couldn't be changed."), info: error.localizedDescription + "\n\n" + fixes)
            return isEnabled
        }
        if on, SMAppService.mainApp.status == .requiresApproval {
            if System.ask(L("macOS needs you to allow Grabwell Clipboard to open at login."),
                          info: L("Turn it on in System Settings › General › Login Items & Extensions."),
                          buttons: [L("Open Login Items"), L("Later")]) == 0 { System.open(.loginItems) }
        }
        return isEnabled
    }

    /// What usually fixes a refusal.
    static var fixes: String {
        var lines = [L("• Check System Settings › General › Login Items & Extensions.")]
        if !Bundle.main.bundlePath.hasPrefix("/Applications") {
            lines.append(L("• Move Grabwell Clipboard to the Applications folder and open it from there."))
        }
        lines.append(L("• A device-management profile from your organisation may block login items."))
        return lines.joined(separator: "\n")
    }
}

// MARK: Storage

struct StoragePane: View {
    @Bindable var model: AppModel
    let app: AppController

    /// Row 10.14: a lower limit that would delete items asks first.
    func guarded(_ kp: WritableKeyPath<ClipCore.Settings, Int>) -> Binding<Int> {
        Binding(get: { model.settings[keyPath: kp] }, set: { v in
            var new = model.settings
            new[keyPath: kp] = v
            let n = model.settings.warnBeforeTrim ? model.history.wouldTrim(with: new) : 0
            if n > 0 {
                var off = false
                let r = System.ask(String(format: L("Delete %d items now?"), n),
                                   info: L("The new limit leaves no room for them. Pinned and saved items stay."),
                                   buttons: [String(format: L("Delete %d Items"), n), L("Cancel")], suppression: L("Don't ask again")) { off = $0 }
                guard r == 0 else { return }
                if off { model.settings.warnBeforeTrim = false }
            }
            model.settings[keyPath: kp] = v
        })
    }

    private func chooseArchiveFolder() {
        if System.selfTest { return System.record("choose archive folder") }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.settings.archiveFolder = url.path
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingRow(label: L("History:")) {
                Toggle(L("Keep a clipboard history"), isOn: $model.settings.keepHistory)
                Note(L("When off, nothing new is recorded; what is already kept stays."))
            }
            SettingRow(label: L("Save:")) {
                Toggle(L("Text"), isOn: $model.settings.saveText)
                Toggle(L("Images"), isOn: $model.settings.saveImages)
                Toggle(L("Files"), isOn: $model.settings.saveFiles)
                Note(L("Files are kept as references (their place on disk), not copies, so they take almost no space."))
                Toggle(L("Also keep a copy of copied files, so they still paste after they are moved or deleted"), isOn: $model.settings.keepFileContents)
                    .disabled(!model.settings.saveFiles)
                Picker(L("Only when together they are at most:"), selection: $model.settings.keepFileMB) {
                    ForEach(KeptFiles.sizeChoices, id: \.self) { mb in Text(String(format: L("%d MB"), mb)).tag(mb) }
                }
                .fixedSize()
                .disabled(!model.settings.saveFiles || !model.settings.keepFileContents)
                Toggle(L("Also keep where each copy came from (web page address, window title)"), isOn: $model.settings.keepSourceDetails)
                HStack {
                    Text(L("Largest copy kept:"))
                    TextField("", value: $model.settings.maxCopyMB, format: .number).frame(width: 60)
                    Stepper("", value: $model.settings.maxCopyMB, in: 1...1000, step: 10).labelsHidden()
                    Text(L("MB"))
                }
                Note(L("A bigger copy isn't kept; a notice offers Save Anyway."))
                HStack {
                    Text(L("Files made by Copy as File are removed after:"))
                    Stepper(String(format: L("%d hours"), model.settings.fileCopyHours), value: $model.settings.fileCopyHours, in: 1...720)
                }
                Button(L("Storage by Item…")) { model.openStorage() }
            }
            SettingRow(label: L("Screenshots:")) {
                Toggle(L("Add new screenshots to the history"), isOn: $model.settings.addScreenshots)
                Toggle(L("Then move the screenshot file to the Trash"), isOn: $model.settings.trashScreenshotsAfter)
                    .disabled(!model.settings.addScreenshots)
                Note(String(format: L("Watches %@, where the Mac saves screenshots (set in the Screenshot app's Options)."),
                            FileManager.default.displayName(atPath: app.screenshots.folder.path)))
                Note(L("Screenshots taken to the clipboard (⌃ with the screenshot keys) are added like any copy. Take Screenshot in the menu bar menu does that for you."))
            }
            ProfilesSettings(model: model)
            SettingRow(label: L("Keep at most:")) {
                HStack {
                    TextField("", value: guarded(\.historyLimit), format: .number).frame(width: 70)
                    Stepper("", value: guarded(\.historyLimit), in: 0...1_000_000, step: 50).labelsHidden()
                    Text(L("items (0 = no limit)"))
                }
                HStack {
                    TextField("", value: guarded(\.sizeLimitMB), format: .number).frame(width: 70)
                    Stepper("", value: guarded(\.sizeLimitMB), in: 0...1_000_000, step: 100).labelsHidden()
                    Text(L("MB in total (0 = no limit)"))
                }
                Note(L("The oldest items go first. Pinned items are never removed."))
            }
            SettingRow(label: L("Delete items after:")) {
                Picker("", selection: guarded(\.deleteAfterDays)) {
                    Text(L("Never")).tag(0)
                    Text(L("1 day")).tag(1)
                    Text(L("1 week")).tag(7)
                    Text(L("1 month")).tag(30)
                    Text(L("3 months")).tag(90)
                    Text(L("1 year")).tag(365)
                }
                .labelsHidden().fixedSize()
                Note(L("Counted from the last copy. Pinned and saved items stay."))
                Toggle(L("Ask before a lower limit deletes items"), isOn: $model.settings.warnBeforeTrim)
            }
            SettingRow(label: L("Clear on a timer:")) {
                Picker("", selection: $model.settings.wipeEveryMinutes) {
                    ForEach(WipeChoice.minutes, id: \.self) { m in Text(WipeChoice.title(m)).tag(m) }
                }
                .labelsHidden().fixedSize()
                Note(L("Clears the history on its own; pinned and saved items and snippets stay. The first clear comes one interval after the app starts or the choice changes."))
            }
            SettingRow(label: L("Archive:")) {
                Toggle(L("Write items the limits remove to a text file first"), isOn: $model.settings.archiveTrimmed)
                Text(Archive.folder(model.settings).path).font(.caption).textSelection(.enabled).lineLimit(2)
                HStack {
                    Button(L("Choose…")) { chooseArchiveFolder() }
                    Button(L("Show in Finder")) {
                        try? FileManager.default.createDirectory(at: Archive.folder(model.settings), withIntermediateDirectories: true)
                        System.reveal(Archive.folder(model.settings))
                    }
                    if !model.settings.archiveFolder.isEmpty { Button(L("Use the App's Folder")) { model.settings.archiveFolder = "" } }
                }
                .disabled(!model.settings.archiveTrimmed)
                Note(L("One plain-text file a day, not encrypted. Secrets are never written, and items you delete yourself aren't archived."))
            }
            SettingRow(label: L("Clean up:")) {
                Button(L("Clean Up…")) { app.showCleanUp() }
                Note(L("Find large, old, short or duplicate items, delete them, and compact the history file."))
            }
            SettingRow(label: L("Each kind:")) {
                KindRulesTable(model: model)
                Note(L("Extra limits for text, links, pictures and files. Empty or 0 means no limit of its own. Unticked kinds are forgotten when the app quits."))
            }
            SettingRow(label: L("Pictures and links:")) {
                Toggle(L("Read the text in pictures, so it can be searched"), isOn: $model.settings.recognizeText)
                Note(L("Done on this Mac; screenshots get a caption from their text."))
                Toggle(L("Fetch page titles for copied links"), isOn: $model.settings.linkPreviews)
                Note(L("This contacts the linked website. Off by default; nothing else leaves this Mac."))
            }
            SettingRow(label: L("Sort by:")) {
                Picker("", selection: $model.settings.sortBy) {
                    Text(L("Time of last copy")).tag(SortOrder.lastCopied)
                    Text(L("Time of first copy")).tag(SortOrder.firstCopied)
                    Text(L("Number of copies")).tag(SortOrder.numberOfCopies)
                }
                .labelsHidden().fixedSize()
            }
            Divider()
            SettingRow(label: L("History file:")) {
                Text(model.settings.memoryOnlyHistory && !System.selfTest ? L("In memory only") : app.storeURL?.path ?? L("In memory (self-test)"))
                    .font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(String(format: L("%d items, %@ on disk"), model.items.count,
                            ByteCountFormatter.string(fromByteCount: Int64(model.history.store.fileSize), countStyle: .file)))
                    .font(.callout).foregroundStyle(.secondary)
                Toggle(L("Keep the history in memory only (never written to disk; gone when the app quits)"),
                       isOn: Binding(get: { model.settings.memoryOnlyHistory }, set: { model.setMemoryOnly($0) }))
                HStack {
                    Button(L("Show in Finder")) { app.revealStore() }.disabled(app.storeURL == nil)
                    Button(L("Import from Maccy…")) { app.importFromMaccy() }
                }
                HStack {
                    Button(L("Back Up…")) { model.whenUnlocked { model.afterAuth(for: model.history.ordered, L("back up your clipboard history, secrets included")) { _ = Export.backup(model) } } }
                    Button(L("Restore from Backup…")) { Export.restore(model) }
                }
                HStack {
                    Button(L("Export as JSON…")) { _ = Export.library(model, asCSV: false) }
                    Button(L("Export as CSV…")) { _ = Export.library(model, asCSV: true) }
                }
                Note(L("A backup keeps everything, pictures included; restoring adds its items without removing any. JSON and CSV hold text and details, not pictures."))
            }
            SettingRow(label: L("Clear:")) {
                HStack {
                    Button(L("Clear History…")) { model.clear(includingPinned: false) }
                    Button(L("Clear Everything…")) { model.clear(includingPinned: true) }
                }
            }
        }
    }
}

// MARK: Appearance

struct AppearancePane: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingRow(label: L("Theme:")) {
                Picker("", selection: $model.settings.theme) {
                    Text(L("Same as macOS")).tag(Theme.system)
                    Text(L("Light")).tag(Theme.light)
                    Text(L("Dark")).tag(Theme.dark)
                }
                .labelsHidden().fixedSize()
            }
            ThemeSettings(model: model)
            SettingRow(label: L("Text size:")) {
                HStack {
                    Slider(value: Binding(get: { Double(model.settings.textScale) }, set: { model.settings.textScale = Int($0) }),
                           in: 80...150, step: 10).frame(width: 180)
                    Text("\(model.settings.textScale) %").monospacedDigit()
                }
            }
            SettingRow(label: L("Dock icon:")) {
                Picker("", selection: $model.settings.dockIcon) {
                    Text(L("Never")).tag(DockIcon.never)
                    Text(L("While the history window is open")).tag(DockIcon.whileWindowOpen)
                    Text(L("Always")).tag(DockIcon.always)
                }
                .labelsHidden().fixedSize()
                HStack(spacing: 8) {
                    ForEach(DockIconStyle.allCases, id: \.self) { style in
                        Button { model.settings.dockIconStyle = style } label: {
                            Group {
                                if let img = DockIcons.image(style, size: 64) ?? NSApp.applicationIconImage {
                                    Image(nsImage: img).resizable().frame(width: 36, height: 36)
                                }
                            }
                            .padding(3)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.settings.dockIconStyle == style ? Color.accentColor : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .help(dockStyleName(style))
                        .accessibilityLabel(dockStyleName(style))
                    }
                }
                .disabled(model.settings.dockIcon == .never)
                Note(L("Changes the icon in the Dock only; the Finder keeps the app's own icon."))
            }
            SettingRow(label: L("Windows:")) {
                Toggle(L("Keep the history window above other windows"), isOn: $model.settings.historyOnTop)
                Picker(L("While not in front:"), selection: $model.settings.inactiveOpacity) {
                    Text(L("Solid")).tag(100)
                    Text(L("Slightly see-through")).tag(90)
                    Text(L("See-through")).tag(75)
                    Text(L("Very see-through")).tag(50)
                }
                .fixedSize()
                Note(L("Applies to the history window and to the popup when it is kept open."))
            }
            SettingRow(label: L("Picker layout:")) {
                Picker("", selection: $model.settings.popupLayout) {
                    Text(L("List")).tag(PopupLayout.list)
                    Text(L("Cards along the bottom of the screen")).tag(PopupLayout.cards)
                }
                .labelsHidden().fixedSize()
            }
            SettingRow(label: L("Open the history:")) {
                Picker("", selection: $model.settings.popupPosition) {
                    Text(L("At the mouse pointer")).tag(PopupPosition.cursor)
                    Text(L("Under the menu bar icon")).tag(PopupPosition.menuIcon)
                    Text(L("In the centre of the window")).tag(PopupPosition.windowCenter)
                    Text(L("In the centre of the screen")).tag(PopupPosition.screenCenter)
                    Text(L("Where it was last")).tag(PopupPosition.lastPosition)
                }
                .labelsHidden().fixedSize()
                if model.settings.popupPosition == .screenCenter || model.settings.popupPosition == .lastPosition {
                    Picker(L("Screen:"), selection: $model.settings.popupScreen) {
                        Text(L("The screen in use")).tag(0)
                        ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { i, s in Text(s.localizedName).tag(i + 1) }
                    }
                    .fixedSize()
                }
                Button(L("Reset size and position")) {
                    model.settings.popupWidth = ClipCore.Settings().popupWidth
                    model.settings.popupHeight = ClipCore.Settings().popupHeight
                    model.settings.lastPopupOrigin = nil
                }
            }
            SettingRow(label: L("Rows:")) {
                Picker(L("Height:"), selection: $model.settings.rowDensity) {
                    Text(L("Compact")).tag(RowDensity.compact)
                    Text(L("Regular")).tag(RowDensity.regular)
                    Text(L("Roomy")).tag(RowDensity.roomy)
                }
                .fixedSize()
                Picker(L("Lines of text:"), selection: $model.settings.rowLines) {
                    Text("1").tag(1); Text("2").tag(2); Text("3").tag(3)
                }
                .fixedSize()
                Picker(L("Highlighted row:"), selection: $model.settings.selectionStyle) {
                    Text(L("Filled")).tag(SelectionStyle.filled)
                    Text(L("Outlined")).tag(SelectionStyle.outline)
                }
                .fixedSize()
            }
            SettingRow(label: L("Pinned items:")) {
                Picker("", selection: $model.settings.pinPosition) {
                    Text(L("At the top")).tag(PinPosition.top)
                    Text(L("At the bottom")).tag(PinPosition.bottom)
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
            SettingRow(label: L("Pictures:")) {
                HStack {
                    Text(L("Row height up to"))
                    TextField("", value: $model.settings.imageMaxHeight, format: .number).frame(width: 50)
                    Stepper("", value: $model.settings.imageMaxHeight, in: 16...200, step: 4).labelsHidden()
                    Text(L("points"))
                }
            }
            SettingRow(label: L("Preview:")) {
                Toggle(L("Show the preview by itself after a pause"), isOn: $model.settings.previewAutomatically)
                HStack {
                    TextField("", value: $model.settings.previewDelayMs, format: .number).frame(width: 60)
                    Stepper("", value: $model.settings.previewDelayMs, in: 200...10_000, step: 100).labelsHidden()
                    Text(L("milliseconds"))
                }
                .disabled(!model.settings.previewAutomatically)
                Picker(L("Place:"), selection: $model.settings.previewSide) {
                    Text(L("Beside the list, where there is room")).tag(PreviewSide.auto)
                    Text(L("On the right")).tag(PreviewSide.right)
                    Text(L("On the left")).tag(PreviewSide.left)
                    Text(L("Below the list")).tag(PreviewSide.below)
                }
                .fixedSize()
                Picker(L("Width:"), selection: $model.settings.previewWidth) {
                    Text(L("Narrow")).tag(280)
                    Text(L("Medium")).tag(340)
                    Text(L("Wide")).tag(480)
                }
                .fixedSize()
            }
            SettingRow(label: L("After each copy:")) {
                Picker("", selection: $model.settings.copyPreviewSeconds) {
                    Text(L("Show nothing")).tag(0)
                    ForEach(CopyPreview.choices.filter { $0 > 0 }, id: \.self) { n in
                        Text(n == 1 ? L("Show it for 1 second") : String(format: L("Show it for %d seconds"), n)).tag(n)
                    }
                }
                .labelsHidden().fixedSize()
                Note(L("A small note in the top-right corner of the screen shows what was copied. Secrets show as dots."))
            }
            SettingRow(label: L("Row text:")) {
                Picker("", selection: $model.settings.rowTitleLength) {
                    Text(L("As much as fits")).tag(0)
                    ForEach(RowTitle.choices.filter { $0 > 0 }, id: \.self) { n in Text(String(format: L("Up to %d characters"), n)).tag(n) }
                }
                .labelsHidden().fixedSize()
                Toggle(L("Formatted text as it looks (bold, italics, colour)"), isOn: $model.settings.richRows)
                Note(L("Animated pictures play in the preview."))
            }
            SettingRow(label: L("Search matches:")) {
                Picker("", selection: $model.settings.highlightStyle) {
                    Text(L("Bold")).tag(HighlightStyle.bold)
                    Text(L("Colour")).tag(HighlightStyle.color)
                    Text(L("Italic")).tag(HighlightStyle.italic)
                    Text(L("Underline")).tag(HighlightStyle.underline)
                }
                .labelsHidden().fixedSize()
            }
            SettingRow(label: L("Search field:")) {
                Picker("", selection: $model.settings.searchField) {
                    Text(L("Always shown")).tag(SearchFieldVisibility.always)
                    Text(L("Shown while searching")).tag(SearchFieldVisibility.duringSearch)
                    Text(L("Hidden")).tag(SearchFieldVisibility.never)
                }
                .labelsHidden().fixedSize()
                Note(L("Typing always searches, even when the field is hidden."))
            }
            SettingRow(label: L("Show:")) {
                Toggle(L("Title before the search field"), isOn: $model.settings.showTitle)
                Toggle(L("App icons"), isOn: $model.settings.showAppIcons)
                Toggle(L("Colour swatch beside colour codes"), isOn: $model.settings.showColorSwatch)
                Toggle(L("Symbols for line breaks, tabs and edge spaces"), isOn: $model.settings.showSpecialSymbols)
                Toggle(L("Clear, Settings, About and Quit under the list"), isOn: $model.settings.showFooter)
                Toggle(L("Tabs for Saved, kinds and collections"), isOn: $model.settings.pickerTabs)
                Toggle(L("Item numbers (⌘1–⌘9)"), isOn: $model.settings.showItemNumbers)
                Toggle(L("Kind icons"), isOn: $model.settings.showKindIcons)
                Toggle(L("Time of last copy"), isOn: $model.settings.showTimestamps)
                Toggle(L("Sizes"), isOn: $model.settings.showSizes)
                Toggle(L("Picture thumbnails"), isOn: $model.settings.showThumbnails)
            }
            SettingRow(label: L("Menu bar:")) {
                Toggle(L("Show the menu bar icon"), isOn: $model.settings.showMenuIcon)
                Picker(L("Icon:"), selection: $model.settings.menuIcon) {
                    ForEach(MenuIcon.allCases, id: \.self) { icon in
                        Label(iconName(icon), systemImage: StatusItemController.symbol(icon)).tag(icon)
                    }
                }
                .fixedSize()
                .disabled(!model.settings.showMenuIcon)
                Toggle(L("Blink the icon when a copy is kept"), isOn: $model.settings.animateMenuIcon)
                    .disabled(!model.settings.showMenuIcon)
                Toggle(L("Show the latest copy beside the icon"), isOn: $model.settings.showRecentCopyInMenuBar)
                    .disabled(!model.settings.showMenuIcon)
                HStack {
                    Text(L("Up to"))
                    TextField("", value: $model.settings.recentCopyLength, format: .number).frame(width: 50)
                    Stepper("", value: $model.settings.recentCopyLength, in: 1...100).labelsHidden()
                    Text(L("characters"))
                }
                .disabled(!model.settings.showMenuIcon || !model.settings.showRecentCopyInMenuBar)
                Note(L("With the icon hidden, open the history with the shortcut, or open Grabwell Clipboard again from Finder or Spotlight."))
            }
            SettingRow(label: L("Notices:")) {
                Toggle(L("Brief notes for actions without a window (copied from the menu, paused, concealed …)"), isOn: $model.settings.showNotices)
            }
            SettingRow(label: L("Preview toolbar:")) {
                ToolbarEditor(model: model)
                Note(L("The buttons under the preview panel, in the order shown."))
            }
        }
    }

    func dockStyleName(_ s: DockIconStyle) -> String {
        switch s {
        case .standard: return L("Standard")
        case .blue: return L("Blue")
        case .green: return L("Green")
        case .orange: return L("Orange")
        case .purple: return L("Purple")
        case .graphite: return L("Graphite")
        }
    }

    func iconName(_ i: MenuIcon) -> String {
        switch i {
        case .clipboard: return L("Clipboard")
        case .scissors: return L("Scissors")
        case .paperclip: return L("Paper clip")
        case .stack: return L("Stack")
        }
    }
}

// MARK: Ignore

struct IgnorePane: View {
    @Bindable var model: AppModel
    @State private var newType = ""
    @State private var newPattern = ""
    @State private var selectedApp: String?
    @State private var selectedType: String?
    @State private var selectedPattern: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Note(L("Copies that password managers and private windows mark as concealed or temporary are never kept. These lists add your own rules."))
            GroupBox(L("Applications")) {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("", selection: $model.settings.ignoreAllExceptListed) {
                        Text(L("Ignore copies from the apps listed")).tag(false)
                        Text(L("Ignore copies from all apps except those listed")).tag(true)
                    }
                    .pickerStyle(.radioGroup).labelsHidden()
                    ListBox(items: model.settings.ignoredApps, selection: $selectedApp) { id in
                        HStack {
                            if let icon = AppIcons.icon(id) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                            Text(AppIcons.name(id) ?? id)
                            Text(id).foregroundStyle(.secondary).font(.caption)
                        }
                    }
                    HStack {
                        Button(L("Add App…")) { addApp() }
                        Button(L("Remove")) { model.settings.ignoredApps.removeAll { $0 == selectedApp }; selectedApp = nil }
                            .disabled(selectedApp == nil)
                    }
                }
                .padding(6)
            }
            GroupBox(L("Clipboard types")) {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(L("Ignore copies from your other devices (Universal Clipboard)"), isOn: universalBinding)
                    ListBox(items: model.settings.ignoredTypes, selection: $selectedType) { Text($0).font(.callout.monospaced()) }
                    HStack {
                        TextField(L("Type identifier, e.g. com.example.secret"), text: $newType).frame(minWidth: 220)
                            .onSubmit(addType)
                        Button(L("Add")) { addType() }.disabled(newType.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button(L("Remove")) { model.settings.ignoredTypes.removeAll { $0 == selectedType }; selectedType = nil }
                            .disabled(selectedType == nil)
                        Button(L("Reset")) { model.settings.ignoredTypes = ClipCore.Settings.defaultIgnoredTypes }
                    }
                }
                .padding(6)
            }
            GroupBox(L("Text patterns")) {
                VStack(alignment: .leading, spacing: 6) {
                    Note(L("Copies whose text matches one of these regular expressions are not kept."))
                    ListBox(items: model.settings.ignoredPatterns, selection: $selectedPattern) { Text($0).font(.callout.monospaced()) }
                    HStack {
                        TextField(L("Regular expression, e.g. ^\\d{6}$"), text: $newPattern).frame(minWidth: 220)
                            .onSubmit(addPattern)
                        Button(L("Add")) { addPattern() }.disabled(newPattern.isEmpty || !CaptureRules.isValidPattern(newPattern))
                        Button(L("Remove")) { model.settings.ignoredPatterns.removeAll { $0 == selectedPattern }; selectedPattern = nil }
                            .disabled(selectedPattern == nil)
                    }
                    if !newPattern.isEmpty && !CaptureRules.isValidPattern(newPattern) {
                        Text(L("This isn't a valid regular expression.")).font(.caption).foregroundStyle(.red)
                    }
                }
                .padding(6)
            }
        }
    }

    private var universalBinding: Binding<Bool> {
        Binding(get: { model.settings.ignoredTypes.contains(ClipType.universalClipboard) },
                set: { on in
                    model.settings.ignoredTypes.removeAll { $0 == ClipType.universalClipboard }
                    if on { model.settings.ignoredTypes.append(ClipType.universalClipboard) }
                })
    }

    private func addType() {
        let t = newType.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !model.settings.ignoredTypes.contains(t) else { return }
        model.settings.ignoredTypes.append(t)
        newType = ""
    }

    private func addPattern() {
        guard !newPattern.isEmpty, CaptureRules.isValidPattern(newPattern), !model.settings.ignoredPatterns.contains(newPattern) else { return }
        model.settings.ignoredPatterns.append(newPattern)
        newPattern = ""
    }

    private func addApp() {
        if System.selfTest { return System.record("choose app") }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !model.settings.ignoredApps.contains(id) { model.settings.ignoredApps.append(id) }
        }
    }
}

/// A small bordered list with single selection (fixed height; scrolls inside).
struct ListBox<Row: View>: View {
    let items: [String]
    @Binding var selection: String?
    @ViewBuilder let row: (String) -> Row

    var body: some View {
        List(items, id: \.self, selection: $selection) { row($0) }
            .frame(minHeight: 90, idealHeight: 110, maxHeight: 140)
            .border(Color.secondary.opacity(0.3))
            .overlay { if items.isEmpty { Text(L("None")).foregroundStyle(.secondary) } }
    }
}

// MARK: Advanced

struct AdvancedPane: View {
    @Bindable var model: AppModel
    let app: AppController

    private func chooseEditor() {
        if System.selfTest { return System.record("choose editor") }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.canChooseFiles = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.settings.externalEditor = url.path
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingRow(label: L("Recording:")) {
                Toggle(L("Pause recording"), isOn: Binding(get: { model.settings.paused },
                                                          set: { $0 ? model.pause(for: nil) : model.resume() }))
                HStack {
                    Button(L("Pause for 15 Minutes")) { model.pause(for: 900) }
                    Button(L("Pause for 1 Hour")) { model.pause(for: 3600) }
                }
                Note(L("⌥-click the menu bar icon to pause or resume; ⌥⇧-click it to ignore only the next copy. A pause ends when the app quits."))
            }
            SettingRow(label: L("Rules:")) {
                Toggle(String(format: L("Run rules on new copies (%d set)"), model.settings.copyRules.count), isOn: $model.settings.rulesOn)
                Button(L("Rules and Actions…")) { model.openRules() }
                Note(L("Rules can skip, change, tag, file or forget copies as they arrive. Actions run a shell command or a shortcut on an item or on the selected text. Event hooks run a command when something happens."))
            }
            SettingRow(label: L("Other clipboard apps:")) {
                Toggle(L("Mark what Grabwell Clipboard puts on the clipboard"), isOn: $model.settings.markOwnWrites)
                Note(L("Other clipboard apps can then tell our pastes apart, and skip the moments the clipboard only holds something for a paste."))
            }
            CommandLineSettings(model: model)
            SettingRow(label: L("Clearing:")) {
                Toggle(L("Clear the history when quitting (pinned items stay)"), isOn: $model.settings.clearOnQuit)
                Toggle(L("Empty the system clipboard too when clearing"), isOn: $model.settings.clearSystemClipboardToo)
                Toggle(L("Ask before clearing"), isOn: $model.settings.askBeforeClear)
            }
            SettingRow(label: L("Paste timing:")) {
                Picker(L("Wait before pasting:"), selection: $model.settings.pasteDelayMs) {
                    ForEach(PasteTiming.pasteDelayChoices, id: \.self) { ms in Text(String(format: L("%d ms"), ms)).tag(ms) }
                }
                .fixedSize()
                Picker(L("Between items in Paste All:"), selection: $model.settings.pasteAllGapMs) {
                    ForEach(PasteTiming.gapChoices, id: \.self) { ms in Text(String(format: L("%d ms"), ms)).tag(ms) }
                }
                .fixedSize()
                Note(L("Make these longer if an app sometimes pastes the wrong item or misses one; shorter pastes sooner."))
            }
            SettingRow(label: L("Quitting:")) {
                Toggle(L("Ask before quitting"), isOn: $model.settings.confirmQuit)
            }
            SettingRow(label: L("Settings file:")) {
                HStack {
                    Button(L("Export Settings…")) { app.exportSettings() }
                    Button(L("Import Settings…")) { app.importSettings() }
                    Button(L("Reset All Settings…")) { app.resetAllSettings() }
                }
                Note(L("A settings file moves your choices to another Mac or brings them back. Your history, snippets and collections are not in it."))
            }
            SettingRow(label: L("Tips:")) {
                Toggle(L("Show a tip now and then as a notification"), isOn: $model.settings.tipsOn)
                Note(L("At most one every three days, starting a day after you began, until all ten are shown."))
            }
            SettingRow(label: L("Diagnostics:")) {
                Button(L("Diagnostics Report…")) { app.showDiagnostics() }
                Note(L("A report for finding problems, with no clip contents. Nothing is sent anywhere; you choose whether to share it."))
                if !model.settings.dismissedCards.isEmpty {
                    Button(L("Show Setup Cards Again")) { model.settings.dismissedCards = [] }
                }
            }
            SettingRow(label: L("Check the clipboard every:")) {
                HStack {
                    TextField("", value: $model.settings.checkInterval, format: .number.precision(.fractionLength(0...2))).frame(width: 60)
                    Stepper("", value: $model.settings.checkInterval, in: 0.1...5, step: 0.1).labelsHidden()
                    Text(L("seconds"))
                }
                Note(L("Copies made faster than this keep only the last one."))
            }
            SettingRow(label: L("Clipboard log:")) {
                Toggle(L("Log every clipboard change (app, kind, length; no content)"), isOn: $model.settings.logEnabled)
                Toggle(L("Keep the first 120 characters too (never secrets)"), isOn: $model.settings.logPreviews).disabled(!model.settings.logEnabled)
                Toggle(L("Track ⌘C, ⌘X and ⌘V (needs Accessibility)"), isOn: Binding(get: { model.settings.trackKeys }, set: { on in
                    if on && !System.accessibilityGranted { System.requestAccessibility(); return }
                    model.settings.trackKeys = on
                }))
                .disabled(!model.settings.logEnabled)
                Toggle(L("Watch the pasteboard service to see which apps open the clipboard"), isOn: $model.settings.watchServiceLog)
                    .disabled(!model.settings.logEnabled)
                Note(L("Reads the system log of macOS's pasteboard service while on. It shows apps that opened the clipboard right after a copy, which may have read it."))
            }
            SettingRow(label: L("Edit in another app:")) {
                HStack {
                    Text(model.settings.externalEditor.isEmpty ? L("The default app for each kind of file")
                         : FileManager.default.displayName(atPath: model.settings.externalEditor).replacingOccurrences(of: ".app", with: ""))
                    Button(L("Choose…")) { chooseEditor() }
                    if !model.settings.externalEditor.isEmpty { Button(L("Default")) { model.settings.externalEditor = "" } }
                }
                Note(L("Open in Another App (in an item's menu) opens the item there; each save there updates the item while it stays open."))
            }
            SettingRow(label: L("Scripts:")) {
                Note(L("Pause and resume from Terminal or a script:"))
                Text("defaults write \(Bundle.main.bundleIdentifier ?? "app.grabwell.clipboard") ignoreEvents -bool true")
                    .font(.caption.monospaced()).textSelection(.enabled)
                Note(L("Use false to resume. To ignore only the next copy:"))
                Text("defaults write \(Bundle.main.bundleIdentifier ?? "app.grabwell.clipboard") ignoreOnlyNextEvent -bool true")
                    .font(.caption.monospaced()).textSelection(.enabled)
            }
        }
    }
}

/// The four kinds' own limits, in a small table.
struct KindRulesTable: View {
    @Bindable var model: AppModel

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
            GridRow {
                Text(L("Kind")).font(.caption).foregroundStyle(.secondary)
                Text(L("Max items")).font(.caption).foregroundStyle(.secondary)
                Text(L("Max MB")).font(.caption).foregroundStyle(.secondary)
                Text(L("Keep for")).font(.caption).foregroundStyle(.secondary)
                Text(L("After quitting")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(RuleKind.allCases, id: \.self) { kind in
                GridRow {
                    Text(name(kind)).fixedSize()
                    TextField("", value: field(kind, \.maxItems), format: .number).frame(width: 60).accessibilityLabel(name(kind) + " " + L("Max items"))
                    TextField("", value: field(kind, \.maxMB), format: .number).frame(width: 60).accessibilityLabel(name(kind) + " " + L("Max MB"))
                    Picker("", selection: field(kind, \.keepForHours)) {
                        ForEach(Browse.keepForChoices, id: \.self) { Text(Browse.keepForText($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize().accessibilityLabel(name(kind) + " " + L("Keep for"))
                    Toggle(L("Keep"), isOn: field(kind, \.keepAcrossRestart)).accessibilityLabel(name(kind) + " " + L("Keep after quitting"))
                }
            }
        }
    }

    func name(_ k: RuleKind) -> String {
        switch k {
        case .text: return L("Text")
        case .link: return L("Links")
        case .image: return L("Pictures")
        case .file: return L("Files")
        }
    }

    func field<T>(_ kind: RuleKind, _ path: WritableKeyPath<KindRule, T>) -> Binding<T> {
        Binding(get: { model.settings.rule(for: kind)[keyPath: path] },
                set: { var r = model.settings.rule(for: kind); r[keyPath: path] = $0; model.settings.setRule(r, for: kind) })
    }
}
