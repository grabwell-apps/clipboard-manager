import AppKit
import ClipCore
import SwiftUI
import Combine
import UserNotifications

// MARK: Try it (row 13.4)

extension AppController {
    /// Copies five samples one after another (a sentence, a picture, a link, a file and a test card number) so
    /// each lands in its own place, then opens the popup. The card is masked as a secret (or refused and counted).
    func tryIt() {
        let pb = model.clipboard.pasteboard
        let steps: [() -> Void] = TrySamples.writers(folder: System.selfTest ? FileManager.default.temporaryDirectory.appendingPathComponent("gwc-selftest") : AppPaths.supportDirectory).map { write in
            { [weak self] in write(pb); self?.model.tick() }
        }
        if System.selfTest {
            steps.forEach { $0() }
            System.record("try it")
            return
        }
        for (i, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7 * Double(i), execute: step)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7 * Double(steps.count)) { [weak self] in self?.popup.open(byShortcut: false) }
    }
}

enum TrySamples {
    static let text = "Grabwell Clipboard sample: a line of text lands in Text."
    static let link = "https://example.com/grabwell-clipboard-sample"
    /// A well-known test card number (it passes the card check but belongs to no one).
    static let card = "4242 4242 4242 4242"
    static let fileName = "Grabwell Clipboard sample.txt"

    static func writers(folder: URL) -> [(NSPasteboard) -> Void] {
        [
            { pb in pb.clearContents(); pb.setString(text, forType: .string) },
            { pb in pb.clearContents(); pb.setData(picture(), forType: .png) },
            { pb in pb.clearContents(); pb.setString(link, forType: .string) },
            { pb in
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent(fileName)
                try? Data("This file was copied by Grabwell Clipboard's Try it. You can delete it.\n".utf8).write(to: url)
                pb.clearContents(); pb.writeObjects([url as NSURL])
            },
            { pb in pb.clearContents(); pb.setString(card, forType: .string) },
        ]
    }

    /// A small picture with a line of text (so text reading has something to find).
    static func picture() -> Data {
        let size = NSSize(width: 360, height: 120)
        let img = NSImage(size: size, flipped: false) { r in
            NSColor(calibratedRed: 0.1, green: 0.55, blue: 0.7, alpha: 1).setFill()
            NSBezierPath(roundedRect: r, xRadius: 16, yRadius: 16).fill()
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 28), .foregroundColor: NSColor.white]
            ("Grabwell sample picture" as NSString).draw(at: NSPoint(x: 24, y: 44), withAttributes: attrs)
            return true
        }
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return Data() }
        return png
    }
}

// MARK: Update check (row 13.2)

/// Looks for a newer version at the address in the app's Info.plist ("UpdateFeedURL"; empty = no checking at
/// all). The feed is a small JSON file: {"version": "0.2.0", "url": "https://…", "notes": "…"}.
final class Updates {
    struct Feed: Decodable, Equatable { let version: String; let url: String; let notes: String? }
    enum Result: Equatable { case upToDate, newer(Feed), failed(String) }

    private unowned let model: AppModel
    private var timer: Timer?
    static let lastCheckKey = "lastUpdateCheck"
    var defaults: UserDefaults = .standard
    /// The self-test hands in a feed instead of fetching one.
    var fetch: (URL, @escaping (Data?) -> Void) -> Void = { url, done in
        URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 15)) { d, r, _ in
            let ok = (r as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            DispatchQueue.main.async { done(ok ? d : nil) }
        }.resume()
    }

    init(model: AppModel) { self.model = model }

    static var feedURL: URL? {
        (Bundle.main.object(forInfoDictionaryKey: "UpdateFeedURL") as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }
    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// Once a day while the setting is on (checked hourly, so a Mac that sleeps still checks).
    func start() {
        timer?.invalidate()
        guard Self.feedURL != nil, !System.selfTest else { return }
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        t.tolerance = 300
        RunLoop.main.add(t, forMode: .common)
        timer = t
        checkIfDue()
    }

    func checkIfDue() {
        guard model.settings.checkForUpdates else { return }
        let last = defaults.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 86_400 else { return }
        check(url: Self.feedURL, current: Self.currentVersion) { r in
            if case .newer(let f) = r {
                System.notify(title: L("Grabwell Clipboard update"), body: String(format: L("Version %@ is available. Open About to download it."), f.version))
            }
        }
    }

    func check(url: URL?, current: String, done: @escaping (Result) -> Void) {
        guard let url else { return done(.failed(L("This copy of the app has no update address."))) }
        fetch(url) { [weak self] data in
            self?.defaults.set(Date(), forKey: Self.lastCheckKey)
            guard let data, let feed = try? JSONDecoder().decode(Feed.self, from: data) else {
                return done(.failed(L("The update information couldn't be read. Try again later.")))
            }
            done(Self.isNewer(feed.version, than: current) ? .newer(feed) : .upToDate)
        }
    }

    /// Compares dotted versions number by number ("0.10.0" is newer than "0.9.3").
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }
}

struct UpdateBox: View {
    let updates: Updates
    @Bindable var model: AppModel
    @State private var result: Updates.Result?
    @State private var checking = false

    var body: some View {
        if Updates.feedURL != nil {
            VStack(spacing: 6) {
                Toggle(L("Check for updates once a day"), isOn: $model.settings.checkForUpdates)
                HStack {
                    Button(L("Check Now")) {
                        checking = true
                        updates.check(url: Updates.feedURL, current: Updates.currentVersion) { result = $0; checking = false }
                    }
                    .disabled(checking)
                    if checking { ProgressView().controlSize(.small) }
                }
                switch result {
                case .upToDate: Text(L("You have the newest version.")).font(.caption)
                case .newer(let f):
                    VStack(spacing: 4) {
                        Text(String(format: L("Version %@ is available."), f.version)).font(.caption.bold())
                        if let n = f.notes { Text(n).font(.caption).multilineTextAlignment(.center) }
                        if let u = URL(string: f.url) { Button(L("Download")) { System.open(u) } }
                    }
                case .failed(let why): Text(why).font(.caption).foregroundStyle(.orange)
                case nil: EmptyView()
                }
            }
        }
    }
}

// MARK: Preview toolbar (row 12.4)

enum ToolbarAction: String, CaseIterable, Identifiable {
    case copy, paste, pin, edit, copyText, transform, open, save, delete
    var id: String { rawValue }
    var title: String {
        switch self {
        case .copy: return L("Copy")
        case .paste: return L("Paste")
        case .pin: return L("Pin")
        case .edit: return L("Edit…")
        case .copyText: return L("Copy Text")
        case .transform: return L("Transform…")
        case .open: return L("Open / Call / Mail")
        case .save: return L("Save")
        case .delete: return L("Delete")
        }
    }
    var help: String {
        switch self {
        case .copyText: return L("Copies the text read from a picture (pictures only)")
        case .open: return L("The item's smart action: open a link, call a number, mail an address, show a place")
        default: return ""
        }
    }
}

/// Settings › Appearance: which buttons the preview panel shows, and in what order.
struct ToolbarEditor: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            let shown = model.settings.previewToolbar.compactMap(ToolbarAction.init(rawValue:))
            ForEach(Array(shown.enumerated()), id: \.element) { i, a in
                HStack {
                    Toggle(a.title, isOn: Binding(get: { true }, set: { _ in model.settings.previewToolbar.removeAll { $0 == a.rawValue } }))
                    Spacer()
                    Button { move(i, by: -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0).buttonStyle(.borderless)
                        .accessibilityLabel(L("Move up"))
                    Button { move(i, by: 1) } label: { Image(systemName: "chevron.down") }.disabled(i == shown.count - 1).buttonStyle(.borderless)
                        .accessibilityLabel(L("Move down"))
                }
                .help(a.help)
            }
            ForEach(ToolbarAction.allCases.filter { !shown.contains($0) }) { a in
                Toggle(a.title, isOn: Binding(get: { false }, set: { _ in model.settings.previewToolbar.append(a.rawValue) })).help(a.help)
            }
            Button(L("Reset")) { model.settings.previewToolbar = ClipCore.Settings.defaultPreviewToolbar }.padding(.top, 4)
        }
        .frame(maxWidth: 300, alignment: .leading)
    }

    func move(_ i: Int, by d: Int) {
        var list = model.settings.previewToolbar.filter { ToolbarAction(rawValue: $0) != nil }
        let j = i + d
        guard list.indices.contains(i), list.indices.contains(j) else { return }
        list.swapAt(i, j)
        model.settings.previewToolbar = list
    }
}

// MARK: First-run guide (row 13.3)

enum GuidePage: Int, CaseIterable {
    case welcome, tryIt, accessibility, notifications, privacy, shell, start, done
}

/// Eight pages: what it does, try it (opens the popup), Accessibility, notifications, privacy promises, shell
/// history, start at login (and Maccy), done. Only Done marks the guide as seen and opens the history window;
/// Return presses each page's main button.
struct WelcomeView: View {
    @Bindable var model: AppModel
    let app: AppController
    let done: () -> Void
    @State private var page: GuidePage
    @State private var accessibility = System.accessibilityGranted
    @State private var notifications: Bool?
    @State private var login = LaunchAtLogin.isEnabled
    private let refresh = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    init(model: AppModel, app: AppController, page: GuidePage = .welcome, done: @escaping () -> Void) {
        self.model = model; self.app = app; self.done = done
        _page = State(initialValue: page)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage ?? NSImage()).resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title2.bold())
                    Text(String(format: L("Step %d of %d"), page.rawValue + 1, GuidePage.allCases.count)).font(.caption).foregroundStyle(.secondary)
                }
            }
            ScrollView {
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                if page != .welcome { Button(L("Back")) { go(-1) } }
                Spacer()
                if page == .shell && app.shellState.total > 0 { Button(L("Skip")) { go(1) } }
                Button(mainTitle) { main() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 500, idealWidth: 540, minHeight: 380, idealHeight: 440)
        .onReceive(refresh) { _ in accessibility = System.accessibilityGranted }
        .onAppear { checkNotifications() }
    }

    var title: String {
        switch page {
        case .welcome: return L("Welcome to Grabwell Clipboard")
        case .tryIt: return L("Try it")
        case .accessibility: return L("Let it paste for you")
        case .notifications: return L("Notifications")
        case .privacy: return L("Your privacy")
        case .shell: return L("Shell history")
        case .start: return L("Start with your Mac")
        case .done: return L("You're all set")
        }
    }

    var mainTitle: String {
        switch page {
        case .tryIt: return L("Try It")
        case .shell where app.shellState.total > 0: return String(format: L("Scrub %d"), app.shellState.total)
        case .done: return L("Done")
        default: return L("Continue")
        }
    }

    @ViewBuilder var content: some View {
        let open = KeyLabel.refreshed(model.settings.openShortcut)?.display ?? L("your shortcut")
        switch page {
        case .welcome:
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Everything you copy is kept, so you can find it and paste it again."))
                bullet("magnifyingglass", String(format: L("Press %@ in any app to open your history; type to search, Return to paste."), open))
                bullet("lock.shield", L("Passwords and keys are spotted and kept masked, or not kept at all."))
                bullet("wand.and.stars", L("Tools change text before you paste it; Apple Intelligence can summarize, rewrite and answer questions about your clips."))
                bullet("list.bullet.rectangle", L("A clipboard log shows which app wrote each copy."))
            }
        case .tryIt:
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Try It copies a sentence, a picture, a link, a file and a test card number, then opens the popup so you see each land. The card number is masked as a secret."))
                Note(L("The samples are ordinary history items; delete them whenever you like."))
            }
        case .accessibility:
            VStack(alignment: .leading, spacing: 8) {
                Text(String(format: L("To paste straight into the app you're in, macOS asks you to allow Grabwell Clipboard under %@. Without it, a pick copies and you press ⌘V yourself."), PastePermission.name))
                HStack {
                    Image(systemName: accessibility ? "checkmark.circle.fill" : "circle").foregroundStyle(accessibility ? .green : .secondary)
                    Text(accessibility ? L("Allowed") : L("Not allowed yet"))
                    if !accessibility { Button(L("Allow…")) { PastePermission.ask() } }
                }
            }
        case .notifications:
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Notifications tell you when a secret was concealed and when secrets turn up in your shell history. Nothing else notifies unless you turn it on."))
                HStack {
                    Image(systemName: notifications == true ? "checkmark.circle.fill" : "circle").foregroundStyle(notifications == true ? .green : .secondary)
                    Text(notifications == true ? L("Allowed") : L("Not allowed yet"))
                    if notifications != true { Button(L("Allow Notifications")) { askNotifications() } }
                }
            }
        case .privacy:
            VStack(alignment: .leading, spacing: 10) {
                bullet("lock.fill", L("Your history is encrypted on this Mac with a key in your login Keychain."))
                bullet("wifi.slash", L("Nothing goes online, unless you turn on link previews or currency rates."))
                bullet("hand.raised", L("Copies password managers mark as private are skipped; secrets are masked and need Touch ID to show."))
                bullet("eye.slash", L("Contents hide while your screen is shared, and our windows stay out of screenshots."))
            }
        case .shell:
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Commands you type can hold passwords and keys, and shells save them in history files."))
                if app.shellState.scannedAt == nil {
                    ProgressView().controlSize(.small)
                } else if app.shellState.total == 0 {
                    Label(L("No secrets found in your shell history."), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label(String(format: L("%d secret-looking commands found. Scrub removes them and keeps a backup of each file."), app.shellState.total),
                          systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Note(L("The clipboard log's Shell tab can also keep new ones out as you type."))
            }
            .onAppear { if app.shellState.scannedAt == nil { app.shellState.scan() } }
        case .start:
            VStack(alignment: .leading, spacing: 8) {
                Toggle(L("Open Grabwell Clipboard when you log in"), isOn: $login).onChange(of: login) { _, on in login = LaunchAtLogin.set(on) }
                if MaccyImport.findStore() != nil && !model.settings.maccyImportOffered {
                    Text(L("Your Maccy history and pins can be copied in. Maccy itself is left as it is."))
                    Button(L("Import from Maccy…")) { app.importFromMaccy() }
                }
            }
        case .done:
            VStack(alignment: .leading, spacing: 8) {
                Text(String(format: L("Press %@ any time to open your history. The menu bar icon has everything else."), open))
                Label(L("Protection only works while the app is running. If you quit it, copies aren't checked."), systemImage: "info.circle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func bullet(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(Color.accentColor)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    func go(_ d: Int) { page = GuidePage(rawValue: page.rawValue + d) ?? page }

    func main() {
        switch page {
        case .tryIt: app.tryIt(); go(1)
        case .shell where app.shellState.total > 0:
            if System.ask(String(format: L("Remove %d secret-looking commands from your shell history?"), app.shellState.total),
                          info: L("A backup of each file is kept next to it."), buttons: [L("Scrub"), L("Cancel")]) == 0 {
                _ = app.shellState.scrubAll()
                go(1)
            }
        case .done: done(); app.showHistory()
        default: go(1)
        }
    }

    func checkNotifications() {
        if System.selfTest { notifications = false; return }
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let ok = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
            DispatchQueue.main.async { notifications = ok }
        }
    }

    func askNotifications() {
        if System.selfTest { System.record("ask notifications"); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            DispatchQueue.main.async { notifications = ok }
        }
    }

    // For the self-test.
    var currentPage: GuidePage { page }
}
