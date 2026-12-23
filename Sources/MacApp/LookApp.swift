import AppKit
import ClipCore
import SwiftUI

// MARK: M20: the look: colour themes (12.8), density (12.9), window options (12.10), Dock icons (12.12), the menu
// bar icon blink (12.14), brief notices (15.27), double press (15.22), paste timing (15.18), small dialogs (16.12).

/// The popup's colours: the theme's, or macOS's own when no theme is chosen.
struct Palette {
    let theme: ColorTheme?

    init(_ s: ClipCore.Settings) { theme = ColorTheme.find(s.colorTheme, custom: s.customTheme) }

    static func color(_ hex: String) -> Color? {
        ColorCode.parse(hex).map { Color(.sRGB, red: $0.r, green: $0.g, blue: $0.b, opacity: $0.a) }
    }

    var background: Color? { theme.flatMap { Self.color($0.background) } }
    var text: Color? { theme.flatMap { Self.color($0.text) } }
    var accent: Color { theme.flatMap { Self.color($0.accent) } ?? .accentColor }
    /// The highlighted row: the theme's colour, or the accent colour softened.
    var selection: Color { theme.flatMap { Self.color($0.selection) } ?? Color.accentColor.opacity(0.25) }
    var appearance: NSAppearance? { theme.map { NSAppearance(named: $0.isDark ? .darkAqua : .aqua)! } }
}

/// The highlighted row, filled or outlined (row 12.9).
struct RowHighlight: View {
    let selected: Bool
    let flashing: Bool
    let settings: ClipCore.Settings

    var body: some View {
        let p = Palette(settings)
        let shape = RoundedRectangle(cornerRadius: 5)
        Group {
            if flashing {
                shape.fill(p.accent.opacity(0.7))
            } else if selected, settings.selectionStyle == .outline {
                shape.strokeBorder(p.accent, lineWidth: 1.5)
            } else if selected {
                shape.fill(p.selection)
            } else {
                Color.clear
            }
        }
        .padding(.horizontal, 4)
    }
}

extension View {
    /// The popup's theme: background, text colour, accent, and the matching light or dark look (row 12.8).
    @ViewBuilder func popupTheme(_ s: ClipCore.Settings) -> some View {
        let p = Palette(s)
        if let bg = p.background {
            self.background(bg).foregroundStyle(p.text ?? .primary).tint(p.accent)
        } else {
            self.background(.regularMaterial)
        }
    }
}

extension AppModel {
    /// Row 15.27: a brief note near the pointer for an action that has no window of its own.
    func brief(_ text: String) {
        guard settings.showNotices else { return }
        Hint.show(text)
    }

    /// Row 16.12: a new name for an item ("" goes back to its content).
    func rename(_ item: ClipItem, to raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        change(item.id) { $0.customTitle = name.isEmpty ? nil : name }
        refresh()
    }
}

// MARK: Window options (row 12.10)

/// Keeps the history window on top when asked, and makes our windows see-through while they aren't in front.
final class WindowLook {
    private unowned let model: AppModel
    private var watched: [(window: NSWindow, isHistory: Bool)] = []
    private var observers: [NSObjectProtocol] = []

    init(model: AppModel) { self.model = model }

    func watch(_ w: NSWindow, isHistory: Bool) {
        guard !watched.contains(where: { $0.window === w }) else { return }
        watched.append((w, isHistory))
        let nc = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            observers.append(nc.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.apply() }
            })
        }
        apply()
    }

    /// The opacity a window should have now.
    static func alpha(isKey: Bool, setting: Int) -> CGFloat { isKey ? 1 : CGFloat(min(100, max(20, setting))) / 100 }

    func apply() {
        let s = model.settings
        for (w, isHistory) in watched {
            if isHistory { w.level = s.historyOnTop ? .floating : .normal }
            w.alphaValue = Self.alpha(isKey: w.isKeyWindow, setting: s.inactiveOpacity)
        }
    }
}

// MARK: Dock icons (row 12.12)

enum DockIcons {
    /// The Dock icon for a style: the app's own for Standard, else the clipboard symbol on a coloured tile.
    static func image(_ style: DockIconStyle, size: CGFloat = 512) -> NSImage? {
        guard let (top, bottom) = style.colors, let c1 = ColorCode.parse(top), let c2 = ColorCode.parse(bottom) else { return nil }
        let ns1 = NSColor(srgbRed: c1.r, green: c1.g, blue: c1.b, alpha: 1), ns2 = NSColor(srgbRed: c2.r, green: c2.g, blue: c2.b, alpha: 1)
        let symbol = NSImage(systemSymbolName: "list.clipboard.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size * 0.4, weight: .medium).applying(.init(paletteColors: [.white])))
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let tile = rect.insetBy(dx: size * 0.1, dy: size * 0.1)
            let path = NSBezierPath(roundedRect: tile, xRadius: size * 0.18, yRadius: size * 0.18)
            NSGradient(starting: ns1, ending: ns2)?.draw(in: path, angle: -90)
            if let symbol {
                let s = symbol.size
                symbol.draw(in: NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height))
            }
            return true
        }
    }

    static func apply(_ style: DockIconStyle) {
        if System.selfTest { return System.record("dock icon \(style.rawValue)") }
        NSApp.applicationIconImage = image(style)  // nil puts the app's own icon back
    }
}

extension AppController {
    func setUpLook() {
        windowLook.watch(popup.panel, isHistory: false)
        DockIcons.apply(model.settings.dockIconStyle)
        popup.panel.appearance = Palette(model.settings).appearance
        model.onSettingsChange.append { [weak self] old, s in
            guard let self else { return }
            if s.dockIconStyle != old.dockIconStyle { DockIcons.apply(s.dockIconStyle) }
            if s.historyOnTop != old.historyOnTop || s.inactiveOpacity != old.inactiveOpacity { self.windowLook.apply() }
            if s.colorTheme != old.colorTheme || s.customTheme != old.customTheme { self.popup.panel.appearance = Palette(s).appearance }
        }
        model.onNewCopy.append { [weak self] _ in self?.status.blink() }
        popup.onDoublePress = { [weak self] choice in
            switch choice {
            case .close: break
            case .historyWindow: self?.showHistory()
            case .snippets: self?.showSnippets(nil)
            }
        }
    }

    /// Row 16.12: with "Ask before quitting" on, quitting asks first.
    func shouldQuit() -> Bool {
        guard model.settings.confirmQuit else { return true }
        return System.ask(L("Quit Grabwell Clipboard?"), info: L("Copies made while it is closed are not kept."),
                          buttons: [L("Quit"), L("Cancel")]) == 0
    }
}

struct RenameView: View {
    let item: ClipItem
    let model: AppModel
    let done: () -> Void
    @State private var name: String

    init(item: ClipItem, model: AppModel, done: @escaping () -> Void) {
        self.item = item; self.model = model; self.done = done
        _name = State(initialValue: item.customTitle ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Name shown for this item:"))
            TextField(item.isSecret ? L("Secret") : String(item.title.prefix(60)), text: $name)
                .frame(minWidth: 300)
                .onSubmit(save)
            Text(L("Leave it empty to show the content again. The content still pastes.")).font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L("Cancel"), role: .cancel, action: done).keyboardShortcut(.cancelAction)
                Button(L("Rename"), action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 360)
    }

    private func save() { model.rename(item, to: name); done() }
}

// MARK: Settings › Appearance › Colours (row 12.8)

struct ThemeSettings: View {
    @Bindable var model: AppModel

    static func name(_ t: ColorTheme) -> String { L(t.name) }

    private func hex(_ kp: WritableKeyPath<ColorTheme, String>) -> Binding<Color> {
        Binding(get: { Palette.color(model.settings.customTheme[keyPath: kp]) ?? .black },
                set: { c in
                    guard let n = NSColor(c).usingColorSpace(.sRGB) else { return }
                    model.settings.customTheme[keyPath: kp] = String(format: "#%02X%02X%02X", Int(round(n.redComponent * 255)),
                                                                   Int(round(n.greenComponent * 255)), Int(round(n.blueComponent * 255)))
                })
    }

    var body: some View {
        SettingRow(label: L("Colours:")) {
            Picker("", selection: $model.settings.colorTheme) {
                Text(L("Same as macOS")).tag(ColorTheme.none)
                ForEach(ColorTheme.builtIn) { t in Text(Self.name(t)).tag(t.id) }
                Text(L("My own colours")).tag(ColorTheme.customID)
            }
            .labelsHidden().fixedSize()
            if model.settings.colorTheme == ColorTheme.customID {
                HStack(spacing: 14) {
                    ColorPicker(L("Background"), selection: hex(\.background), supportsOpacity: false)
                    ColorPicker(L("Text"), selection: hex(\.text), supportsOpacity: false)
                    ColorPicker(L("Highlight"), selection: hex(\.selection), supportsOpacity: false)
                    ColorPicker(L("Accent"), selection: hex(\.accent), supportsOpacity: false)
                }
                .fixedSize()
                Button(L("Start Again")) { model.settings.customTheme = ColorTheme.customDefault }
            }
            if let t = ColorTheme.find(model.settings.colorTheme, custom: model.settings.customTheme) {
                ThemeSample(theme: t)
                ForEach(Array(t.warnings.enumerated()), id: \.offset) { _, w in
                    Label(Self.warning(w), systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                }
            }
            Note(L("Colours the popup. The history window and Settings follow macOS (Theme above)."))
        }
    }

    static func warning(_ w: ColorTheme.Warning) -> String {
        switch w {
        case .textOnBackground(let r): return String(format: L("Text is hard to read on the background (contrast %.1f : 1; aim for 4.5)."), r)
        case .textOnSelection(let r): return String(format: L("Text is hard to read on the highlighted row (contrast %.1f : 1; aim for 3)."), r)
        case .invalid: return L("One of the colours isn't valid.")
        }
    }
}

/// A two-row sample of the popup in a theme.
struct ThemeSample: View {
    let theme: ColorTheme

    var body: some View {
        let bg = Palette.color(theme.background) ?? .clear, fg = Palette.color(theme.text) ?? .primary
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(L("Highlighted row")); Spacer(); Text("⌘1").foregroundStyle(fg.opacity(0.7)) }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Palette.color(theme.selection) ?? .clear))
            HStack(spacing: 0) {
                Text(L("Another row with a ")); Text(L("match")).bold().foregroundStyle(Palette.color(theme.accent) ?? fg)
                Spacer(); Text("⌘2").foregroundStyle(fg.opacity(0.7))
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
        }
        .foregroundStyle(fg)
        .font(.callout)
        .padding(6)
        .frame(width: 300)
        .background(RoundedRectangle(cornerRadius: 8).fill(bg))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.4), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }
}
