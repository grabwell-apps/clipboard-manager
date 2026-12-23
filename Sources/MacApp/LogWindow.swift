import AppKit
import ClipCore
import SwiftUI

enum LogTab: String, CaseIterable, Identifiable {
    case log, leaks, shell
    var id: String { rawValue }
    var title: String {
        switch self {
        case .log: return L("Log")
        case .leaks: return L("Leaks")
        case .shell: return L("Shell")
        }
    }
}

@Observable
final class LogState {
    var tab: LogTab = .log
    var query = ""
    var flags: Set<LogEntry.Flag> = []
    var selection: LogEntry.ID?
    @ObservationIgnored let model: AppModel
    let shell: ShellState
    init(model: AppModel, shell: ShellState) { self.model = model; self.shell = shell }

    var rows: [LogEntry] {
        _ = model.logVersion
        return model.logBook.entries.filter { LogFilter.matches($0, query: query, flags: flags, appName: AppIcons.name) }
    }
}

struct LogWindowView: View {
    @Bindable var state: LogState
    private var model: AppModel { state.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $state.tab) {
                ForEach(LogTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            switch state.tab {
            case .log: LogPane(state: state)
            case .leaks: LeaksPane(state: state)
            case .shell: ShellPane(shell: state.shell, model: model)
            }
        }
        .padding(12)
        .frame(minWidth: 640, idealWidth: 760, maxWidth: .infinity, minHeight: 420, idealHeight: 560, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct LogPane: View {
    @Bindable var state: LogState
    private var model: AppModel { state.model }

    var body: some View {
        let rows = state.rows
        VStack(alignment: .leading, spacing: 8) {
            if !model.settings.logEnabled {
                Label(L("The log is off. Turn it on in Settings › Advanced."), systemImage: "pause.circle").foregroundStyle(.orange)
            }
            HStack {
                TextField(L("Search the log: app, kind, chip"), text: $state.query).textFieldStyle(.roundedBorder)
                Toggle(L("Show text"), isOn: Binding(get: { model.settings.logPreviews }, set: { model.settings.logPreviews = $0 }))
                    .help(L("Keeps the first 120 characters of new changes (never secrets or concealed copies)"))
                Button(L("Delete the Log…")) {
                    if System.ask(L("Delete the whole clipboard log?"), info: L("Your clipboard history isn't affected."),
                                  buttons: [L("Delete"), L("Cancel")]) == 0 { model.clearLog() }
                }
            }
            FlowLayout(spacing: 4) {
                ForEach(LogEntry.Flag.allCases, id: \.self) { f in
                    let on = state.flags.contains(f)
                    Button { if on { state.flags.remove(f) } else { state.flags.insert(f) } } label: {
                        Text(f.title).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(on ? Color.accentColor : Color.secondary.opacity(0.15)))
                            .foregroundStyle(on ? .white : .primary)
                    }
                    .buttonStyle(.plain).help(Self.help(f))
                }
            }
            List(selection: $state.selection) {
                ForEach(rows.prefix(1000)) { e in LogRow(entry: e).tag(e.id) }
                if rows.count > 1000 { Text(String(format: L("%d more; search or filter to narrow."), rows.count - 1000)).foregroundStyle(.secondary) }
                if rows.isEmpty { Text(L("No changes logged yet.")).foregroundStyle(.secondary) }
            }
            Text(String(format: L("%d changes shown · the newest 5,000 are kept"), rows.count)).font(.caption).foregroundStyle(.secondary)
        }
    }

    static func help(_ f: LogEntry.Flag) -> String {
        switch f {
        case .you: return L("Copied with ⌘C or ⌘X (needs “Track ⌘C, ⌘X and ⌘V”)")
        case .programmatic: return L("An app wrote to the clipboard without ⌘C or ⌘X")
        case .missed: return L("More changes happened between two checks; these were missed")
        case .burst: return L("Three or more changes within two seconds")
        case .background: return L("Written by an app that wasn't in front")
        case .restore: return L("The same content as an earlier change, put back")
        case .remote: return L("From another device (Universal Clipboard)")
        case .concealed, .transient, .auto: return L("Marked private by the app that wrote it")
        case .secret: return L("Looked like a secret; only its kind is logged")
        case .cleared: return L("The clipboard was left empty (e.g. after auto-clear)")
        case .paste: return L("You pressed ⌘V")
        }
    }
}

struct LogRow: View {
    let entry: LogEntry

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(entry.at.formatted(date: .omitted, time: .standard)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
            if let icon = AppIcons.icon(entry.app) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(AppIcons.name(entry.app) ?? L("Unknown app")).bold()
                    Text(entry.flags.contains(.paste) ? L("pasted") : L(Category(rawValue: entry.kind)?.title ?? (entry.kind == "empty" ? "Empty" : entry.kind)))
                        .foregroundStyle(.secondary)
                    if entry.kind != "empty" { Text(String(format: L("%d characters"), entry.length)).foregroundStyle(.secondary) }
                    ForEach(entry.chips, id: \.self) { c in
                        Text(c).font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(c == "SECRET" || c == "CLEARED" ? Color.orange.opacity(0.25) : Color.secondary.opacity(0.15)))
                    }
                }
                if let p = entry.preview { Text(p).font(.caption).lineLimit(1).foregroundStyle(.secondary) }
                if let k = entry.secretKind { Text(String(format: L("Detected as %@"), L(k))).font(.caption).foregroundStyle(.secondary) }
                if let r = entry.restoredFrom { Text(String(format: L("Restored from %@"), r.formatted(date: .abbreviated, time: .shortened))).font(.caption).foregroundStyle(.secondary) }
                if !entry.readers.isEmpty {
                    Text(L("Opened by: ") + entry.readers.map { AppIcons.name($0) ?? $0 }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 1)
        .accessibilityElement(children: .combine)
    }
}

private struct LeaksPane: View {
    let state: LogState
    var body: some View {
        let _ = state.model.logVersion
        let leaks = state.model.logBook.leaks
        VStack(alignment: .leading, spacing: 8) {
            Note(L("Concealed or secret copies that another app opened the clipboard for right after. macOS doesn't say which app read what, so these apps may have read the copy, not certainly."))
            if !state.model.settings.watchServiceLog {
                Label(L("Turn on “Watch the pasteboard service” in Settings › Advanced to fill this list."), systemImage: "info.circle").font(.caption)
            }
            List {
                ForEach(leaks) { LogRow(entry: $0) }
                if leaks.isEmpty { Text(L("No leaks seen.")).foregroundStyle(.secondary) }
            }
        }
    }
}

private struct ShellPane: View {
    @Bindable var shell: ShellState
    let model: AppModel
    @State private var hookError: String?
    @State private var refresh = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GroupBox(L("Shell history")) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button(L("Scan Now")) { shell.scan() }
                            if shell.total > 0 {
                                Button(String(format: L("Scrub %d and Continue…"), shell.total)) {
                                    if System.ask(String(format: L("Remove %d secret-looking commands from your shell history?"), shell.total),
                                                  info: L("A backup of each file is kept next to it."), buttons: [L("Scrub"), L("Cancel")]) == 0 {
                                        _ = shell.scrubAll()
                                    }
                                }
                            }
                            Spacer()
                            if let t = shell.scannedAt { Text(String(format: L("Scanned %@"), Browse.age(t))).font(.caption).foregroundStyle(.secondary) }
                        }
                        if let m = shell.message { Text(m).font(.caption) }
                        ForEach(shell.reports) { r in
                            DisclosureGroup {
                                ForEach(r.findings, id: \.line) { f in
                                    Text(String(format: L("Line %d · %@ · %@"), f.line, L(f.kind), f.masked)).font(.caption.monospaced())
                                }
                            } label: {
                                HStack {
                                    Text("~/" + r.path).font(.callout.monospaced())
                                    Spacer()
                                    Text(r.findings.isEmpty ? L("clean") : String(format: L("%d found"), r.findings.count))
                                        .foregroundStyle(r.findings.isEmpty ? Color.secondary : Color.orange)
                                }
                            }
                            .disabled(r.findings.isEmpty)
                        }
                        if shell.scannedAt != nil && shell.reports.isEmpty { Text(L("No shell history files found.")).foregroundStyle(.secondary) }
                        Toggle(L("Watch shell history and tell me when a secret shows up"), isOn: Binding(get: { model.settings.shellWatch }, set: { model.settings.shellWatch = $0 }))
                        Toggle(L("Remove them at once (backups kept)"), isOn: Binding(get: { model.settings.shellAutoScrub }, set: { model.settings.shellAutoScrub = $0 }))
                            .disabled(!model.settings.shellWatch)
                        Note(L("Terminal's restored windows, iTerm2 and Warp keep their own copies of what you typed; clear those in each app."))
                    }
                    .padding(6)
                }
                GroupBox(L("Keep secrets out as you type")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Note(L("Adds a small hook to your shell's startup file, so commands that look like they hold a secret are never saved to history. Remove takes it out again."))
                        let _ = refresh
                        ForEach(ShellHistory.Shell.allCases, id: \.self) { s in
                            HStack {
                                Text(s.title).frame(width: 90, alignment: .leading)
                                let on = shell.files.isInstalled(s)
                                Text(on ? L("Installed") : L("Not installed")).foregroundStyle(on ? .green : .secondary)
                                Text("~/" + s.rcFile).font(.caption.monospaced()).foregroundStyle(.secondary)
                                Spacer()
                                Button(on ? L("Remove") : L("Install…")) { toggle(s, installed: on) }
                            }
                        }
                        if let hookError { Text(hookError).foregroundStyle(.red).font(.caption) }
                        Note(L("nushell and xonsh have no hook for this; their history files are still scanned above."))
                    }
                    .padding(6)
                }
            }
        }
        .onAppear { if shell.scannedAt == nil { shell.scan() } }
    }

    func toggle(_ s: ShellHistory.Shell, installed: Bool) {
        do {
            if installed { try shell.files.uninstall(s) } else {
                guard System.ask(String(format: L("Add the Grabwell Clipboard hook to ~/%@?"), s.rcFile),
                                 info: L("It takes effect in new shell windows. You can remove it here at any time."),
                                 buttons: [L("Install"), L("Cancel")]) == 0 else { return }
                try shell.files.install(s)
            }
            hookError = nil
        } catch { hookError = error.localizedDescription }
        refresh += 1
    }
}
