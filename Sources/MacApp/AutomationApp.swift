import AppKit
import ClipCore
import Darwin
import SwiftUI

// MARK: M15: command line, AI tools, event hooks, suggestions, managed settings (rows 13.13, 13.14, 18.5, 5.20, 15.34, 13.24)

extension System {
    /// Runs an event hook. The self-test records it instead, so no command runs there.
    static func runHook(_ hook: EventHook, item: ClipItem?, count: Int?, wait: Bool, done: @escaping (Result<String, ActionError>) -> Void) {
        if selfTest { record("hook \(hook.event.rawValue)"); return done(.success("")) }
        DispatchQueue.global(qos: .utility).async {
            let r = hook.run(item: item, count: count, timeout: wait ? 10 : 2)
            DispatchQueue.main.async { done(r) }
        }
    }

    /// Values an organisation forced through a configuration profile (the self-test sets its own).
    nonisolated(unsafe) static var testManaged: [String: Any]?

    static func managedValues(_ defaults: UserDefaults) -> [String: Any] {
        if selfTest { return testManaged ?? [:] }
        let standard = UserDefaults.standard
        var out: [String: Any] = [:]
        for k in ClipCore.Settings.keyNames where standard.objectIsForced(forKey: k) {
            if let v = standard.object(forKey: k) { out[k] = v }
        }
        return out
    }
}

extension AppModel {
    // MARK: Event hooks (row 18.5)

    func fire(_ event: HookEvent, item: ClipItem? = nil, count: Int? = nil) {
        for hook in settings.eventHooks where hook.enabled && hook.event == event && !hook.command.isEmpty {
            System.runHook(hook, item: item, count: count, wait: event != .quitting) { [weak self] r in
                switch r {
                case .success(let out):
                    self?.actionLog.add(ActionLogEntry(date: Date(), source: .hook, name: L(event.title), ok: true,
                                                       message: out.isEmpty ? L("Done") : RowText.make(out, specialSymbols: false, limit: 80)))
                case .failure(let e):
                    self?.actionLog.add(ActionLogEntry(date: Date(), source: .hook, name: L(event.title), ok: false, message: e.message))
                }
            }
        }
    }

    // MARK: Suggestions (rows 5.20, 15.34)

    /// Works out the items that fit the app in front; run each time the popup opens.
    func refreshSuggestions(for app: String?) {
        suggestionApp = app
        guard settings.suggestions, let app, app != AppModel.ownBundleID else { suggested = []; return }
        let stats = (try? history.store.pasteStats(app: app)) ?? [:]
        suggested = Suggestions.rank(history.items, stats: stats, app: app, now: clock())
    }

    /// Notes a paste into the app in front (for Suggestions).
    func notePaste(_ item: ClipItem, into app: String?) {
        guard let app, app != AppModel.ownBundleID, item.id > 0 else { return }
        try? history.store.recordPaste(item: item.id, app: app, at: clock())
    }

    // MARK: Managed settings (row 13.24)

    /// Puts the organisation's values back over the settings (they always win).
    func applyManaged() {
        guard !managedForced.isEmpty else { return }
        let (m, keys) = settings.applyingManaged(managedForced)
        managedKeys = keys
        if m != settings { settings = m }
    }
}

// MARK: The command line's socket (row 13.13)

/// Listens on a Unix socket in the support folder (this user only; nothing on the network) while the command
/// line is switched on. Each connection sends one request line and gets one response line.
final class CLIServer: @unchecked Sendable {
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "gwclip.socket")
    let url: URL
    /// Answers a request on the main thread.
    var handle: @MainActor (CLIRequest) -> CLIResponse = { _ in .fail("Not ready.") }

    init(url: URL) { self.url = url }

    var isRunning: Bool { fd >= 0 }

    func start() {
        guard fd < 0 else { return }
        unlink(url.path)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = Array(url.path.utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: addr.sun_path) else { close(s); return }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in path.withUnsafeBytes { raw.copyMemory(from: $0) } }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, len) } }
        guard bound == 0, listen(s, 8) == 0 else { close(s); return }
        chmod(url.path, 0o600)
        fd = s
        let src = DispatchSource.makeReadSource(fileDescriptor: s, queue: queue)
        src.setEventHandler { [weak self] in self?.accept() }
        src.setCancelHandler { close(s) }
        source = src
        src.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
        fd = -1
        unlink(url.path)
    }

    private func accept() {
        let c = Darwin.accept(fd, nil, nil)
        guard c >= 0 else { return }
        // Only this user's programs may talk to us.
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else { close(c); return }
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65_536)
        while data.count < 8_000_000 {
            let n = read(c, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
            if buf[n - 1] == 10 { break }
        }
        guard let req = try? JSONDecoder().decode(CLIRequest.self, from: data) else {
            CLIServer.reply(c, .fail("Bad request."))
            return
        }
        DispatchQueue.main.async { [weak self] in
            let resp = MainActor.assumeIsolated { self?.handle(req) } ?? .fail("Not ready.")
            self?.queue.async { CLIServer.reply(c, resp) }
        }
    }

    private static func reply(_ c: Int32, _ r: CLIResponse) {
        var out = (try? JSONEncoder().encode(r)) ?? Data()
        out.append(10)
        out.withUnsafeBytes { p in
            var off = 0
            while off < p.count {
                let n = write(c, p.baseAddress!.advanced(by: off), p.count - off)
                if n <= 0 { break }
                off += n
            }
        }
        close(c)
    }
}

extension AppController {
    func setUpAutomation() {
        // Suggestions and hooks follow pastes and copies.
        model.onPasted.append { [weak self] item in
            self?.model.notePaste(item, into: AppModel.frontmostBundleID())
            self?.model.fire(.pasted, item: item)
        }
        model.onNewCopy.append { [weak self] item in self?.model.fire(.copied, item: item) }
        cli.handle = { [weak self] r in self?.answer(r) ?? .fail("Not ready.") }
        updateCLI()
        model.onSettingsChange.append { [weak self] old, new in
            if old.cliEnabled != new.cliEnabled { self?.updateCLI() }
            if old.paused != new.paused { self?.model.fire(new.paused ? .paused : .resumed) }
        }
    }

    /// Starts or stops the socket with the setting.
    func updateCLI() {
        if System.selfTest { return }
        if model.settings.cliEnabled { cli.start() } else { cli.stop() }
    }

    /// One request from `gwclip` or an AI tool.
    func answer(_ r: CLIRequest) -> CLIResponse {
        guard model.settings.cliEnabled else { return .fail(L("The command line is switched off (Settings › Advanced).")) }
        let ai = r.client == "mcp"
        if ai, !model.settings.mcpEnabled { return .fail(L("AI tools are switched off (Settings › Advanced).")) }
        if model.historyLocked { return .fail(L("The clipboard history is locked. Unlock it in the app first.")) }
        let (resp, effect) = CLIService.handle(r, history: model.history, settings: model.settings, paused: model.settings.paused,
                                               hidden: model.hiddenIDs)
        var resp2 = resp
        switch effect {
        case .none: break
        case .changed: model.refresh()
        case .copy(let id), .paste(let id):
            guard let it = model.history.item(id), !it.isSecret else {
                resp2 = .fail(L("Secrets aren't shared outside the app.")); break
            }
            model.clipboard.write(model.history.complete(it))
            if case .paste = effect { System.pressPaste(); model.onPasted.forEach { $0(it) } }
        case .copyText(let t):
            if let added = model.newItem(text: t, name: nil, saved: false, collection: nil) { model.clipboard.write(added) } else { model.clipboard.write(text: t) }
            model.refresh()
        case .delete(let ids): model.delete(ids)
        }
        let what = r.command + (r.query.map { " “\($0)”" } ?? "") + (r.item.map { " \($0)" } ?? "")
        model.actionLog.add(ActionLogEntry(date: Date(), source: ai ? .ai : .commandLine, name: ai ? L("AI tool") : L("Command line"),
                                           ok: resp2.ok, message: resp2.ok ? what : (resp2.error ?? what)))
        return resp2
    }

    /// Where the bundled tool is, and the line that links it into the PATH.
    static var cliToolPath: String { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/gwclip").path }
    static var cliInstallCommand: String { "sudo mkdir -p /usr/local/bin && sudo ln -sf '\(cliToolPath)' /usr/local/bin/gwclip" }
    static var mcpConfig: String {
        """
        {
          "mcpServers": {
            "grabwell-clipboard": { "command": "\(cliToolPath)", "args": ["mcp"] }
          }
        }
        """
    }
}

// MARK: Event hooks editor

struct HooksEditor: View {
    @Bindable var model: AppModel
    let state: RulesWindowState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("Event Hooks")).font(.title3.weight(.semibold))
                Note(L("Run a shell command (zsh) when something happens. It gets GWCLIP_EVENT, GWCLIP_ITEM_ID, GWCLIP_KIND, GWCLIP_APP and GWCLIP_TITLE; copies and pastes of text also come in on standard input. Secrets never do. What each hook did shows in the Log."))
                if model.settings.eventHooks.isEmpty { Text(L("No hooks yet.")).foregroundStyle(.secondary) }
                ForEach($model.settings.eventHooks) { $hook in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Toggle("", isOn: $hook.enabled).labelsHidden()
                            Picker("", selection: $hook.event) {
                                ForEach(HookEvent.allCases, id: \.self) { Text(L($0.title)).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                            Spacer()
                            Button(L("Try")) { model.fire(hook.event, item: model.items.first(where: { !$0.isSecret })) }
                                .disabled(hook.command.isEmpty)
                            Button { model.settings.eventHooks.removeAll { $0.id == hook.id } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary).help(L("Remove"))
                        }
                        TextField(L("Command, e.g. say \"Copied\""), text: $hook.command).font(.body.monospaced())
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                }
                Button(L("Add Hook")) { model.settings.eventHooks.append(EventHook(event: .copied, command: "")) }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Settings › Advanced › Command line and AI tools

struct CommandLineSettings: View {
    @Bindable var model: AppModel

    var body: some View {
        SettingRow(label: L("Command line:")) {
            Toggle(L("Let the gwclip command-line tool use the history"), isOn: $model.settings.cliEnabled)
            Note(L("gwclip lists, searches, copies, pastes and adds items from Terminal (gwclip help). It talks to the app through a file only you can open; nothing listens on the network. Secrets are never shared."))
            HStack {
                Button(L("Copy Install Command")) { copy(AppController.cliInstallCommand) }
                    .help(L("Links gwclip into /usr/local/bin; paste it in Terminal (it asks for your password)."))
                Button(L("Copy Path")) { copy(AppController.cliToolPath) }
            }
        }
        SettingRow(label: L("AI tools:")) {
            Toggle(L("Let AI tools read and add items (MCP)"), isOn: $model.settings.mcpEnabled)
                .disabled(!model.settings.cliEnabled)
            Note(L("For AI apps that speak the Model Context Protocol, such as Claude Desktop: they run “gwclip mcp” and can list, search, read and add items. Off by default; every request shows in Rules and Actions › Log."))
            Button(L("Copy MCP Configuration")) { copy(AppController.mcpConfig) }
                .disabled(!model.settings.cliEnabled)
        }
    }

    func copy(_ s: String) {
        model.clipboard.write(text: s)
        Hint.show(L("Copied"))
    }
}

/// The banner at the top of Settings when an organisation set some of them (row 13.24).
struct ManagedBanner: View {
    let model: AppModel
    var body: some View {
        if !model.managedKeys.isEmpty {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: L("%d settings are set by your organisation and can't be changed here."), model.managedKeys.count))
                    Text(model.managedKeys.sorted().joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            } icon: { Image(systemName: "building.2") }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}
