import Foundation

// The look (M20): colour themes, row density, double press, Dock icon styles and paste timing.

/// Row 12.8: a colour theme for the popup: its background, text, highlighted row and accent (search matches, pin
/// keys, marks). Colours are #RRGGBB.
public struct ColorTheme: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var background: String
    public var text: String
    public var selection: String
    public var accent: String

    public init(id: String, name: String, background: String, text: String, selection: String, accent: String) {
        self.id = id; self.name = name; self.background = background; self.text = text; self.selection = selection; self.accent = accent
    }

    /// The id for "follow macOS" (no theme) and for the user's own colours.
    public static let none = ""
    public static let customID = "custom"

    public static let builtIn: [ColorTheme] = [
        ColorTheme(id: "paper", name: "Paper", background: "#FBF8F1", text: "#2B2A27", selection: "#E8DFC8", accent: "#B5651D"),
        ColorTheme(id: "ocean", name: "Ocean", background: "#0F2A3D", text: "#E6F1F8", selection: "#1F5272", accent: "#4FC3F7"),
        ColorTheme(id: "forest", name: "Forest", background: "#1E2B22", text: "#E8F0E5", selection: "#35513D", accent: "#8BC34A"),
        ColorTheme(id: "sunset", name: "Sunset", background: "#FFF3E8", text: "#3A2418", selection: "#FFD5B5", accent: "#E8590C"),
        ColorTheme(id: "graphite", name: "Graphite", background: "#2A2A2C", text: "#EDEDED", selection: "#48484C", accent: "#A0A0A8"),
        ColorTheme(id: "contrast", name: "High Contrast", background: "#000000", text: "#FFFFFF", selection: "#0050C8", accent: "#FFD600"),
    ]

    /// What the user's own theme starts from.
    public static let customDefault = ColorTheme(id: customID, name: "Custom", background: "#FFFFFF", text: "#1D1D1F", selection: "#CCE0FF", accent: "#0A64D6")

    /// The theme in use: nil follows macOS.
    public static func find(_ id: String, custom: ColorTheme) -> ColorTheme? {
        if id == none { return nil }
        if id == customID { var c = custom; c.id = customID; return c }
        return builtIn.first { $0.id == id }
    }

    /// The contrast ratio between two colours (1 to 21), as in the WCAG guidelines; nil if either isn't a colour.
    public static func contrast(_ a: String, _ b: String) -> Double? {
        guard let la = luminance(a), let lb = luminance(b) else { return nil }
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func luminance(_ hex: String) -> Double? {
        guard let c = ColorCode.parse(hex) else { return nil }
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    /// Dark themes get the Mac's dark look for everything they don't colour themselves.
    public var isDark: Bool { (Self.luminance(background) ?? 1) < 0.25 }

    public enum Warning: Equatable, Sendable {
        case textOnBackground(Double), textOnSelection(Double), invalid
    }

    /// Readability problems: text needs 4.5 : 1 against the background and 3 : 1 on the highlighted row.
    public var warnings: [Warning] {
        guard let bg = Self.contrast(text, background), let sel = Self.contrast(text, selection), ColorCode.parse(accent) != nil else { return [.invalid] }
        var w: [Warning] = []
        if bg < 4.5 { w.append(.textOnBackground(bg)) }
        if sel < 3 { w.append(.textOnSelection(sel)) }
        return w
    }
}

/// Row 12.9: how tall rows are.
public enum RowDensity: String, Codable, CaseIterable, Sendable {
    case compact, regular, roomy
    /// Space above and below each row's text, in points.
    public var padding: Double {
        switch self { case .compact: return 1; case .regular: return 3; case .roomy: return 7 }
    }
}

/// Row 12.9: how the highlighted row is marked.
public enum SelectionStyle: String, Codable, CaseIterable, Sendable { case filled, outline }

/// Row 15.22: what pressing the open shortcut twice quickly does (after letting go of the keys in between).
public enum DoublePress: String, Codable, CaseIterable, Sendable {
    case close, historyWindow, snippets
    /// Two presses this close together, in seconds, count as a double press.
    public static let window: TimeInterval = 0.4
}

/// Row 12.12: the Dock icon's style (the Finder keeps the app's own icon).
public enum DockIconStyle: String, Codable, CaseIterable, Sendable {
    case standard, blue, green, orange, purple, graphite
    /// Two colours for the icon's background, top then bottom; nil for the app's own icon.
    public var colors: (String, String)? {
        switch self {
        case .standard: return nil
        case .blue: return ("#4FA3FF", "#1D5FD1")
        case .green: return ("#5FD38A", "#1E8C4E")
        case .orange: return ("#FFB054", "#E2611A")
        case .purple: return ("#B58CFF", "#6A3BD1")
        case .graphite: return ("#8E8E93", "#3A3A3C")
        }
    }
}

/// Row 15.18: the pauses around pasting.
public enum PasteTiming {
    /// Milliseconds between putting the item on the clipboard and pressing ⌘V (choices in Settings).
    public static let pasteDelayChoices = [50, 80, 150, 300, 500]
    /// Milliseconds between items in Paste All.
    public static let gapChoices = [100, 180, 300, 500, 1000]

    /// A stored value, kept within what the settings offer.
    public static func clamp(_ ms: Int, to choices: [Int]) -> Int {
        min(max(ms, choices.first ?? 0), choices.last ?? ms)
    }
}
