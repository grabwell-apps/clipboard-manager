import AppKit
import ClipCore
import SwiftUI

extension AppModel {
    /// The text a row shows: the masked title for a secret, and only the kind while the screen is shared.
    func shownTitle(_ item: ClipItem) -> String {
        contentHidden ? L(item.category.title) + " · " + L("hidden while your screen is shared") : item.displayTitle
    }

    /// Thumbnails are left out while the screen is shared.
    var showsPictures: Bool { !contentHidden }

    func secretKindName(_ item: ClipItem) -> String {
        guard let id = item.secret else { return "" }
        return L(SecretDetector.allKindNames[id] ?? id)
    }

    /// Runs `action` at once, or after Touch ID when any of `items` is a secret and the setting asks for it.
    func afterAuth(for items: [ClipItem], _ reason: String, _ action: @escaping () -> Void) {
        guard settings.requireAuthForSecrets, items.contains(where: \.isSecret) else { return action() }
        Auth.run(reason) { ok in if ok { action() } }
    }
}

/// The content area of the preview and the inspector: masked for a secret until revealed, and hidden while
/// the screen is shared.
struct GuardedContent<Shown: View>: View {
    let item: ClipItem
    let model: AppModel
    @ViewBuilder let shown: () -> Shown

    var body: some View {
        if model.contentHidden {
            VStack(alignment: .leading, spacing: 6) {
                Label(L("Hidden while your screen is shared"), systemImage: "eye.slash").font(.headline)
                Note(L("Grabwell Clipboard hides contents while screen sharing or recording seems to be on. You can turn this off in Settings › Privacy."))
            }
        } else if item.isSecret && !model.isRevealed(item) {
            VStack(alignment: .leading, spacing: 8) {
                Label(model.secretKindName(item), systemImage: "lock.fill").font(.headline)
                Text(item.displayTitle).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                Button(L("Reveal")) { model.reveal(item) }
                    .keyboardShortcut("r", modifiers: .command)
                    .help(L("Shows the secret for 30 seconds, after Touch ID or your password"))
                Note(L("This looks like a secret, so it's kept masked. It still pastes in full."))
            }
        } else {
            shown()
            if item.isSecret {
                HStack {
                    Label(model.secretKindName(item), systemImage: "lock.open").font(.caption).foregroundStyle(.secondary)
                    Button(L("Hide")) { model.hide(item) }.controlSize(.small)
                }
            }
        }
    }
}

/// History window: secrets that weren't kept and copies other apps marked private, this session.
struct PrivacyCounters: View {
    let model: AppModel

    var body: some View {
        let refused = model.secretRefusalList
        let skipped = model.privacySkips.values.reduce(0, +)
        if !refused.isEmpty || skipped > 0 {
            VStack(alignment: .leading, spacing: 3) {
                if skipped > 0 {
                    Label(String(format: L("%d private copies skipped this session (marked private by %@)"), skipped,
                                 model.privacySkips.keys.sorted().joined(separator: ", ")), systemImage: "hand.raised")
                }
                ForEach(refused, id: \.kind) { r in
                    HStack(spacing: 6) {
                        Label(String(format: L("%d × %@ not kept"), r.count, r.name) + (r.app.map { " · " + (AppIcons.name($0) ?? $0) } ?? ""),
                              systemImage: "lock.shield")
                        Button(L("Keep Ones Like This")) { model.allowKind(r.kind) }
                            .help(L("Keeps this kind of secret (masked) until Grabwell Clipboard quits"))
                        if let app = r.app {
                            Button(L("Never Capture from This App")) { model.neverCapture(from: app) }
                        }
                    }
                }
            }
            .font(.caption).foregroundStyle(.secondary).controlSize(.small).buttonStyle(.link)
        }
    }
}

// MARK: Settings › Privacy

struct PrivacyPane: View {
    @Bindable var model: AppModel
    @State private var selectedApp: String?
    @State private var networkReport: String?

    static let autoClearChoices: [(Int, String)] = [(0, L("Never")), (30, L("After 30 seconds")), (90, L("After 90 seconds")),
                                                     (180, L("After 3 minutes")), (600, L("After 10 minutes"))]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingRow(label: L("Secrets:")) {
                Toggle(L("Spot passwords, keys and tokens when they're copied"), isOn: $model.settings.detectSecrets)
                Picker("", selection: $model.settings.keepSecretsMasked) {
                    Text(L("Keep them in the history, masked")).tag(true)
                    Text(L("Don't keep them at all")).tag(false)
                }
                .pickerStyle(.radioGroup).labelsHidden().disabled(!model.settings.detectSecrets)
                Toggle(L("Mark them concealed on the clipboard, so other clipboard apps skip them"), isOn: $model.settings.concealDetected)
                    .disabled(!model.settings.detectSecrets)
                Note(L("Spotted from the shape of the text only, such as a key's known prefix or a card number's check digit. Nothing is sent anywhere."))
            }
            SettingRow(label: L("Also spot:")) {
                Toggle(L("Card numbers"), isOn: $model.settings.detectCards)
                Toggle(L("US Social Security numbers"), isOn: $model.settings.detectSSN)
                Toggle(L("Bank account numbers (IBAN)"), isOn: $model.settings.detectIBAN)
                Toggle(L("Long random-looking strings"), isOn: $model.settings.detectRandomStrings)
            }
            .disabled(!model.settings.detectSecrets)
            SettingRow(label: L("Empty the clipboard:")) {
                Picker("", selection: $model.settings.autoClearSecretsSeconds) {
                    ForEach(Self.autoClearChoices, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden().fixedSize()
                Note(L("After a secret is copied or pasted. Skipped if you copy something else first."))
                Toggle(L("Show a notification when a secret is concealed"), isOn: $model.settings.notifyOnConceal)
            }
            SettingRow(label: L("Password apps:")) {
                Note(L("Single-line text copied from these apps is treated as a secret, even if it doesn't look like one."))
                ListBox(items: model.settings.concealApps, selection: $selectedApp) { id in
                    HStack {
                        if let icon = AppIcons.icon(id) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                        Text(AppIcons.name(id) ?? id)
                    }
                }
                .frame(minWidth: 240)
                HStack {
                    Button(L("Add App…")) { addApp() }
                    Button(L("Remove")) { model.settings.concealApps.removeAll { $0 == selectedApp }; selectedApp = nil }
                        .disabled(selectedApp == nil)
                    Button(L("Reset")) { model.settings.concealApps = ClipCore.Settings.defaultConcealApps }
                }
            }
            SettingRow(label: L("Protection:")) {
                Toggle(L("Ask for Touch ID or your password to show, paste or export a secret"), isOn: $model.settings.requireAuthForSecrets)
                Toggle(L("Hide contents while the screen is shared or recorded"), isOn: $model.settings.hideWhenSharing)
                Toggle(L("Keep Grabwell Clipboard's windows out of screenshots and recordings"), isOn: $model.settings.hideFromCaptures)
                Toggle(L("Ask before deleting an item in the history window"), isOn: $model.settings.askBeforeDelete)
            }
            SettingRow(label: L("Lock:")) {
                Toggle(L("Lock the history: Touch ID or your password before it shows"),
                       isOn: Binding(get: { model.settings.lockHistory }, set: { model.setLockHistory($0) }))
                Picker(L("Lock again after leaving the app for:"), selection: $model.settings.relockMinutes) {
                    ForEach(LockPolicy.choices, id: \.self) { m in
                        Text(m == 0 ? L("Only at sleep, screen lock or Lock Now") : String(format: L(m == 1 ? "%d minute" : "%d minutes"), m)).tag(m)
                    }
                }
                .fixedSize()
                Toggle(L("Lock again when the Mac sleeps or its screen locks"), isOn: $model.settings.lockOnSleep)
                Button(L("Lock Now")) { model.lockNow() }.disabled(!model.usesLocks)
                Note(L("Also applies to collections you lock (in a collection's sheet); one unlock opens everything. New copies are kept while locked. The command line and AI tools see nothing locked."))
            }
            SettingRow(label: L("Encryption:")) {
                if let why = model.memoryOnlyReason {
                    Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(L("The history file is encrypted with a key kept in your login Keychain."), systemImage: "lock.fill")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Note(L("Backups are not encrypted, so they can be restored on another Mac. Keep them somewhere safe."))
            }
            SettingRow(label: L("Network:")) {
                Note(L("Grabwell Clipboard works offline. It only goes online to fetch a link's page title when you turn on link previews (Storage), and currency rates when you turn them on (General › Solve)."))
                Button(L("Check Network Use")) { networkReport = Self.networkUse(model.settings) }
                if let networkReport { Text(networkReport).font(.caption).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    static func networkUse(_ s: ClipCore.Settings) -> String {
        var on: [String] = []
        if s.linkPreviews { on.append(L("Link previews are on: when you copy a link, its page is fetched once to read the title.")) }
        if s.currencyRates { on.append(L("Currency rates are on: the day's rates are fetched once a day from api.frankfurter.app.")) }
        return on.isEmpty ? L("Nothing goes online: link previews and currency rates are off, and the app has no other network use.")
                          : (on + [L("Nothing else goes online.")]).joined(separator: " ")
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
            if let id = Bundle(url: url)?.bundleIdentifier, !model.settings.concealApps.contains(id) { model.settings.concealApps.append(id) }
        }
    }
}
