import AppKit
import ClipCore
import SwiftUI

// MARK: The Rules and Actions window (rows 16.9, 18.1–18.4)

enum RulesPlace: Hashable {
    case rule(UUID), action(UUID), log
    /// Shell commands on events (M15, row 18.5).
    case hooks
}

@Observable
final class RulesWindowState {
    var place: RulesPlace?
    var testText = "https://example.com/page?id=7&utm_source=mail"
    var testApp = ""
    var actionInput = "Hello, world"
    var actionResult: String?
    var running = false
    @ObservationIgnored let model: AppModel
    /// Runs an action for the test field (set by the controller; the self-test records instead).
    @ObservationIgnored var tryAction: (CustomAction, String, @escaping (Result<String, ActionError>) -> Void) -> Void = { _, _, _ in }

    init(model: AppModel) {
        self.model = model
        tryAction = { [weak model] a, s, done in
            let filters = model?.settings.textFilters ?? []
            DispatchQueue.global(qos: .userInitiated).async {
                let r = System.runAction(a, s, filters: filters)
                DispatchQueue.main.async { done(r) }
            }
        }
    }

    func addRule(_ r: CopyRule = CopyRule(name: L("New Rule"), steps: [])) {
        var r = r
        r.id = UUID()
        if r.name.isEmpty { r.name = L("New Rule") }
        model.settings.copyRules.append(r)
        place = .rule(r.id)
    }

    func addAction() {
        let a = CustomAction(name: L("New Action"), kind: .shell, command: "tr '[:lower:]' '[:upper:]'", output: .newItem)
        model.settings.customActions.append(a)
        place = .action(a.id)
    }

    func deleteSelected() {
        switch place {
        case .rule(let id)?: model.settings.copyRules.removeAll { $0.id == id }
        case .action(let id)?: model.settings.customActions.removeAll { $0.id == id }
        default: return
        }
        place = nil
    }

    func moveRule(_ id: UUID, by d: Int) {
        guard let i = model.settings.copyRules.firstIndex(where: { $0.id == id }) else { return }
        let j = i + d
        guard j >= 0, j < model.settings.copyRules.count else { return }
        model.settings.copyRules.swapAt(i, j)
    }

    func runTest(_ a: CustomAction) {
        running = true
        actionResult = nil
        tryAction(a, actionInput) { [weak self] r in
            self?.running = false
            switch r {
            case .success(let s): self?.actionResult = s
            case .failure(let e): self?.actionResult = "⚠︎ " + e.message
            }
            self?.model.logAction(a.name, ok: (try? r.get()) != nil, L("Tried in the editor"))
        }
    }
}

struct RulesView: View {
    @Bindable var state: RulesWindowState
    @Bindable var model: AppModel
    static let minSize = NSSize(width: 820, height: 540)

    var body: some View {
        HSplitView {
            sidebar.frame(minWidth: 220, idealWidth: 240, maxWidth: 320)
            detail.frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $state.place) {
                Section(L("Rules on new copies")) {
                    if model.settings.copyRules.isEmpty { Text(L("No rules yet.")).foregroundStyle(.secondary) }
                    ForEach(model.settings.copyRules) { r in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.name.isEmpty ? L("Untitled") : r.name).lineLimit(1)
                            Text(RuleText.trigger(r.trigger)).font(.caption).foregroundStyle(.secondary)
                        }
                        .opacity(r.enabled ? 1 : 0.5)
                        .tag(RulesPlace.rule(r.id))
                    }
                }
                Section(L("Actions")) {
                    if model.settings.customActions.isEmpty { Text(L("No actions yet.")).foregroundStyle(.secondary) }
                    ForEach(model.settings.customActions) { a in
                        Label(a.name.isEmpty ? L("Untitled") : a.name, systemImage: RuleText.symbol(a.kind)).lineLimit(1).tag(RulesPlace.action(a.id))
                    }
                }
                Section {
                    Label(L("Event Hooks"), systemImage: "bolt.circle").tag(RulesPlace.hooks)
                    Label(L("Log"), systemImage: "list.bullet.rectangle").tag(RulesPlace.log)
                }
            }
            .listStyle(.sidebar)
            Divider()
            HStack(spacing: 6) {
                Menu {
                    Button(L("New Rule")) { state.addRule() }
                    Menu(L("From a Template")) {
                        ForEach(Rules.templates(), id: \.name) { t in Button(L(t.name)) { var t = t; t.name = L(t.name); state.addRule(t) } }
                    }
                    Divider()
                    Button(L("New Action")) { state.addAction() }
                } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel(L("Add"))
                Button { state.deleteSelected() } label: { Image(systemName: "minus") }
                    .buttonStyle(.borderless)
                    .disabled(state.place == nil || state.place == .log || state.place == .hooks)
                    .accessibilityLabel(L("Delete"))
                Spacer()
                Toggle(L("Rules on"), isOn: $model.settings.rulesOn).toggleStyle(.switch).controlSize(.mini)
            }
            .padding(8)
        }
    }

    @ViewBuilder private var detail: some View {
        switch state.place {
        case .rule(let id)?:
            if let i = model.settings.copyRules.firstIndex(where: { $0.id == id }) {
                RuleEditor(rule: $model.settings.copyRules[i], state: state, model: model)
            }
        case .action(let id)?:
            if let i = model.settings.customActions.firstIndex(where: { $0.id == id }) {
                ActionEditor(action: $model.settings.customActions[i], state: state)
            }
        case .log?: LogView(model: model)
        case .hooks?: HooksEditor(model: model, state: state)
        case nil:
            VStack(spacing: 10) {
                Image(systemName: "wand.and.stars").font(.largeTitle).foregroundStyle(.secondary)
                Text(L("Rules change, file or skip new copies as they arrive. Actions run a command or shortcut on an item, or on the text selected in any app."))
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 380)
                HStack {
                    Button(L("New Rule")) { state.addRule() }
                    Button(L("New Action")) { state.addAction() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Words for rules and steps, shared by the editor and the log.
enum RuleText {
    static func trigger(_ t: RuleTrigger) -> String {
        switch t {
        case .everyCopy: return L("On every copy")
        case .doubleCopy: return L("When ⌘C is pressed twice")
        case .onDemand: return L("Only with Run Rules")
        }
    }

    static func test(_ t: TextTest) -> String {
        switch t {
        case .any: return L("is anything")
        case .contains: return L("contains")
        case .notContains: return L("doesn't contain")
        case .equals: return L("is exactly")
        case .beginsWith: return L("begins with")
        case .endsWith: return L("ends with")
        case .wildcard: return L("matches (* and ?)")
        case .regex: return L("matches the regular expression")
        case .isEmpty: return L("is empty")
        }
    }

    static func symbol(_ k: CustomAction.Kind) -> String {
        switch k { case .shell: return "terminal"; case .shortcut: return "square.2.layers.3d"; case .transform: return "textformat"; case .filter: return "line.3.horizontal.decrease" }
    }

    static func kind(_ k: CustomAction.Kind) -> String {
        switch k { case .shell: return L("Shell command"); case .shortcut: return L("Shortcut (Shortcuts app)"); case .transform: return L("Text tool"); case .filter: return L("Filter (from the Tools window)") }
    }

    static func output(_ o: CustomAction.Output) -> String {
        switch o {
        case .newItem: return L("A new item")
        case .replace: return L("Replace the item (or the selection)")
        case .clipboard: return L("The clipboard only")
        case .paste: return L("Paste it")
        case .nothing: return L("Nothing")
        }
    }

    static func step(_ s: RuleStep, model: AppModel) -> String {
        switch s {
        case .skip: return L("Don't keep the copy")
        case .transform(let t): return String(format: L("Text tool: %@"), TextTransform(rawValue: t).map { L($0.title) } ?? t)
        case .replace: return L("Replace text")
        case .setText: return L("Set the text")
        case .plainTextOnly: return L("Keep plain text only")
        case .collection(let c): return String(format: L("Add to “%@”"), model.collectionName(c) ?? "?")
        case .pin: return L("Pin it")
        case .save: return L("Save it")
        case .tag: return L("Add a tag")
        case .rename: return L("Name it")
        case .notify: return L("Show a notification")
        case .sound: return L("Play a sound")
        case .clearClipboardAfter: return L("Clear the clipboard after")
        case .deleteAfter: return L("Forget it after")
        case .action(let a): return String(format: L("Run “%@”"), model.action(a)?.name ?? "?")
        }
    }

    static let sounds = ["Tink", "Pop", "Glass", "Ping", "Purr", "Submarine", "Funk", "Hero"]
}

struct RuleEditor: View {
    @Binding var rule: CopyRule
    let state: RulesWindowState
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingRow(label: L("Name:")) {
                    TextField("", text: $rule.name).frame(maxWidth: 320)
                    Toggle(L("On"), isOn: $rule.enabled)
                }
                SettingRow(label: L("Runs:")) {
                    Picker("", selection: $rule.trigger) {
                        ForEach(RuleTrigger.allCases, id: \.self) { Text(RuleText.trigger($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    if rule.trigger == .doubleCopy && model.settings.appendOnDoubleCopy {
                        Text(L("⌘C twice is set to add copies to the item before (Settings › Shortcuts); that comes first, so this rule won't run."))
                            .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                SettingRow(label: L("If the text:")) {
                    Picker("", selection: $rule.test) {
                        ForEach(TextTest.allCases, id: \.self) { Text(RuleText.test($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    if rule.test != .any && rule.test != .isEmpty {
                        TextField(L("Text"), text: $rule.pattern).frame(maxWidth: 320)
                        Toggle(L("Match case"), isOn: $rule.matchCase)
                    }
                    if Rules.problem(rule) != nil {
                        Text(L("That isn't a valid regular expression.")).font(.caption).foregroundStyle(.orange)
                    }
                }
                SettingRow(label: L("Copied in:")) {
                    if rule.apps.isEmpty { Text(L("Any app")).foregroundStyle(.secondary) }
                    ForEach(rule.apps, id: \.self) { id in
                        HStack {
                            if let icon = AppIcons.icon(id) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                            Text(AppIcons.name(id) ?? id)
                            Button { rule.apps.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).accessibilityLabel(L("Remove"))
                        }
                    }
                    Menu(L("Add App")) {
                        ForEach(knownApps, id: \.self) { id in Button(AppIcons.name(id) ?? id) { rule.apps.append(id) } }
                        Divider()
                        Button(L("Choose…")) { if let id = AppPicker.choose() { rule.apps.append(id) } }
                    }
                    .fixedSize()
                    TextField(L("Window title contains (optional)"), text: $rule.windowTitle).frame(maxWidth: 320)
                }
                SettingRow(label: L("Kinds:")) {
                    HStack {
                        kindToggle(L("Text"), .text)
                        kindToggle(L("Pictures"), .image)
                        kindToggle(L("Files"), .file)
                    }
                    Note(L("None ticked: any kind."))
                }
                Divider()
                SettingRow(label: L("Then:")) {
                    if rule.steps.isEmpty { Text(L("Add a step: what the rule does.")).foregroundStyle(.secondary) }
                    ForEach(rule.steps.indices, id: \.self) { i in
                        StepRow(step: $rule.steps[i], model: model, number: i + 1,
                                move: { d in let j = i + d; if j >= 0, j < rule.steps.count { rule.steps.swapAt(i, j) } },
                                remove: { rule.steps.remove(at: i) })
                    }
                    StepMenu(model: model) { rule.steps.append($0) }
                    Toggle(L("Put changed text back on the clipboard"), isOn: $rule.writeBack)
                    Toggle(L("Stop here: later rules don't run"), isOn: $rule.stopAfter)
                }
                Divider()
                SettingRow(label: L("Try it:")) {
                    TextEditor(text: Bindable(state).testText).font(.body.monospaced()).frame(height: 60)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                    tryResult
                }
                HStack {
                    Spacer()
                    Button(L("Move Up")) { state.moveRule(rule.id, by: -1) }
                    Button(L("Move Down")) { state.moveRule(rule.id, by: 1) }
                }
            }
            .padding(20)
        }
    }

    private var knownApps: [String] {
        Array(Set(model.items.compactMap(\.application))).filter { !rule.apps.contains($0) }.sorted { (AppIcons.name($0) ?? $0) < (AppIcons.name($1) ?? $1) }.prefix(30).map { $0 }
    }

    private func kindToggle(_ title: String, _ k: ClipKind) -> some View {
        Toggle(title, isOn: Binding(get: { rule.kinds.contains(k) }, set: { on in
            if on { if !rule.kinds.contains(k) { rule.kinds.append(k) } } else { rule.kinds.removeAll { $0 == k } }
        }))
    }

    @ViewBuilder private var tryResult: some View {
        var one = rule
        let _ = one.enabled = true
        let input = RuleInput(text: state.testText, application: rule.apps.first, windowTitle: rule.windowTitle.isEmpty ? nil : rule.windowTitle, kind: rule.kinds.first ?? .text)
        let out = Rules.run([one], on: input, trigger: nil)
        if out.isEmpty {
            Label(L("Doesn't match."), systemImage: "xmark.circle").foregroundStyle(.secondary)
        } else if out.skip {
            Label(L("Matches: the copy isn't kept."), systemImage: "checkmark.circle").foregroundStyle(.green)
        } else {
            Label(String(format: L("Matches: %@"), AppModel.describe(out)), systemImage: "checkmark.circle").foregroundStyle(.green)
            if let t = out.text {
                Text(t).font(.body.monospaced()).textSelection(.enabled).padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }
}

/// The "Add Step" menu.
struct StepMenu: View {
    let model: AppModel
    let add: (RuleStep) -> Void

    var body: some View {
        Menu(L("Add Step")) {
            Button(L("Don't keep the copy")) { add(.skip) }
            Menu(L("Text tool")) {
                ForEach(TextTransform.allCases) { t in Button(L(t.title)) { add(.transform(t.rawValue)) } }
            }
            Button(L("Replace text")) { add(.replace(find: "", with: "", regex: false)) }
            Button(L("Set the text")) { add(.setText("{text}")) }
            Button(L("Keep plain text only")) { add(.plainTextOnly) }
            Divider()
            if !model.collections.isEmpty {
                Menu(L("Add to Collection")) {
                    ForEach(model.collections) { c in Button(c.name) { add(.collection(c.id)) } }
                }
            }
            Button(L("Pin it")) { add(.pin) }
            Button(L("Save it")) { add(.save) }
            Button(L("Add a tag")) { add(.tag("")) }
            Button(L("Name it")) { add(.rename("{text}")) }
            Divider()
            Button(L("Show a notification")) { add(.notify("")) }
            Button(L("Play a sound")) { add(.sound("Tink")) }
            Button(L("Clear the clipboard after")) { add(.clearClipboardAfter(30)) }
            Button(L("Forget it after")) { add(.deleteAfter(10)) }
            if !model.settings.customActions.isEmpty {
                Menu(L("Run an Action")) {
                    ForEach(model.settings.customActions) { a in Button(a.name) { add(.action(a.id)) } }
                }
            }
        }
        .fixedSize()
    }
}

/// One step, with the fields it needs.
struct StepRow: View {
    @Binding var step: RuleStep
    let model: AppModel
    let number: Int
    let move: (Int) -> Void
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(RuleText.step(step, model: model))
                fields
            }
            Spacer()
            Button { move(-1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).accessibilityLabel(L("Move Up"))
            Button { move(1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless).accessibilityLabel(L("Move Down"))
            Button(action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel(L("Remove"))
        }
        .padding(6)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder private var fields: some View {
        switch step {
        case .replace(let find, let with, let regex):
            HStack {
                TextField(L("Find"), text: Binding(get: { find }, set: { step = .replace(find: $0, with: with, regex: regex) }))
                TextField(L("Replace with"), text: Binding(get: { with }, set: { step = .replace(find: find, with: $0, regex: regex) }))
            }
            .frame(maxWidth: 360)
            Toggle(L("Regular expression ($1 for groups)"), isOn: Binding(get: { regex }, set: { step = .replace(find: find, with: with, regex: $0) }))
        case .setText(let t):
            TextField(L("Text ({text} is the copy)"), text: Binding(get: { t }, set: { step = .setText($0) })).frame(maxWidth: 360)
        case .tag(let t):
            TextField(L("Tag"), text: Binding(get: { t }, set: { step = .tag($0) })).frame(maxWidth: 200)
        case .rename(let t):
            TextField(L("Name ({text} is the first line)"), text: Binding(get: { t }, set: { step = .rename($0) })).frame(maxWidth: 360)
        case .notify(let t):
            TextField(L("Message (empty: the copied text)"), text: Binding(get: { t }, set: { step = .notify($0) })).frame(maxWidth: 360)
        case .sound(let s):
            Picker("", selection: Binding(get: { s }, set: { step = .sound($0) })) {
                ForEach(RuleText.sounds, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden().fixedSize()
        case .clearClipboardAfter(let secs):
            Stepper(String(format: L("%d seconds"), secs), value: Binding(get: { secs }, set: { step = .clearClipboardAfter(max(1, $0)) }), in: 1...3600, step: 5)
        case .deleteAfter(let m):
            Stepper(String(format: L("%d min"), m), value: Binding(get: { m }, set: { step = .deleteAfter(max(1, $0)) }), in: 1...10_080)
        default: EmptyView()
        }
    }
}

struct ActionEditor: View {
    @Binding var action: CustomAction
    @Bindable var state: RulesWindowState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingRow(label: L("Name:")) { TextField("", text: $action.name).frame(maxWidth: 320) }
                SettingRow(label: L("Runs:")) {
                    Picker("", selection: $action.kind) {
                        ForEach(CustomAction.Kind.allCases, id: \.self) { Text(RuleText.kind($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    switch action.kind {
                    case .shell:
                        TextEditor(text: $action.command).font(.body.monospaced()).frame(height: 80)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                        Note(L("Run with zsh. The text comes in on standard input; what the command prints is the result."))
                    case .shortcut:
                        TextField(L("The shortcut's name"), text: $action.command).frame(maxWidth: 320)
                        Note(L("The text is the shortcut's input; its output is the result."))
                    case .transform:
                        Picker("", selection: $action.command) {
                            ForEach(TextTransform.allCases) { Text(L($0.title)).tag($0.rawValue) }
                        }
                        .labelsHidden().fixedSize()
                    case .filter:
                        Picker("", selection: $action.command) {
                            if state.model.settings.textFilters.isEmpty { Text(L("No filters yet")).tag(action.command) }
                            ForEach(state.model.settings.textFilters) { Text($0.name).tag($0.id.uuidString) }
                        }
                        .labelsHidden().fixedSize()
                        Note(L("Filters are made in the Tools window (Filters tab)."))
                    }
                    Stepper(String(format: L("Stop after %d seconds"), Int(action.timeout)), value: $action.timeout, in: 1...120)
                }
                SettingRow(label: L("Result goes to:")) {
                    Picker("", selection: $action.output) {
                        ForEach(CustomAction.Output.allCases, id: \.self) { Text(RuleText.output($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    Note(L("Run it from an item's menu (Actions), from a rule, or give it a key in Settings › Shortcuts to run it on the text selected in any app."))
                }
                Divider()
                SettingRow(label: L("Try it:")) {
                    TextField(L("Input"), text: $state.actionInput).frame(maxWidth: 360)
                    HStack {
                        Button(L("Run")) { state.runTest(action) }.disabled(state.running)
                        if state.running { ProgressView().controlSize(.small) }
                    }
                    if let r = state.actionResult {
                        Text(r).font(.body.monospaced()).textSelection(.enabled).padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .padding(20)
        }
        .onChange(of: action.kind) { _, k in
            if k == .transform, TextTransform(rawValue: action.command) == nil { action.command = TextTransform.upper.rawValue }
            if k == .filter, !state.model.settings.textFilters.contains(where: { $0.id.uuidString == action.command }) {
                action.command = state.model.settings.textFilters.first?.id.uuidString ?? ""
            }
            if k != .transform, TextTransform(rawValue: action.command) != nil { action.command = "" }
            if k != .filter, UUID(uuidString: action.command) != nil { action.command = "" }
        }
    }
}

struct LogView: View {
    @Bindable var model: AppModel

    static func symbol(_ s: ActionLogEntry.Source) -> String {
        switch s {
        case .rule: return "wand.and.stars"
        case .action: return "play.circle"
        case .hook: return "bolt.circle"
        case .commandLine: return "terminal"
        case .ai: return "sparkles"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("What rules and actions did since the app started.")).foregroundStyle(.secondary)
                Spacer()
                Button(L("Clear")) { model.actionLog.clear() }.disabled(model.actionLog.entries.isEmpty)
            }
            .padding(12)
            Divider()
            if model.actionLog.entries.isEmpty {
                Text(L("Nothing yet.")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.actionLog.entries) { e in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: e.ok ? LogView.symbol(e.source) : "exclamationmark.triangle.fill")
                            .foregroundStyle(e.ok ? Color.secondary : Color.orange)
                        Text(e.date.formatted(date: .omitted, time: .standard)).monospacedDigit().foregroundStyle(.secondary)
                        Text(e.name).bold().lineLimit(1)
                        Text(e.message).lineLimit(2).foregroundStyle(e.ok ? Color.primary : Color.orange)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Picks an app in /Applications and gives its bundle id.
enum AppPicker {
    static func choose() -> String? {
        if System.selfTest { System.record("choose app"); return nil }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        guard p.runModal() == .OK, let url = p.url else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
}
