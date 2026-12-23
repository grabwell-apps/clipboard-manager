import Foundation

// MARK: Global commands and their keys (M10: rows 2.18, 2.19, 3.17, 3.18, 3.21, 3.22, 3.23, 12.11)

/// Something a global shortcut, a mouse trigger or the menu bar icon can do without the popup being open.
public enum GlobalCommand: Hashable, Sendable {
    case open, openSaved, openSnippets, historyWindow, settings, cheatSheet
    case saveClipboard, togglePause, ignoreNext
    case pastePlain, typeClipboard
    case quickPrevious, quickNext
    /// Paste (or copy) the Nth newest item, 1…10.
    case pasteNth(Int)
    /// Open the popup on one collection; pressed twice quickly, copy the selection into it.
    case collection(Int64)
    /// Paste one item from any app.
    case item(Int64)
    // M12: paste queue and sequences (rows 4.7–4.10, 2.20, 2.23)
    case pasteSequence, resetSequence, collect, showQueue, pasteMenu, bezel
    /// Copy the selection into extra clipboard n (1…5), or paste it.
    case slotCopy(Int), slotPaste(Int)
    // M13: rules and actions (rows 18.2, 1.23, 8.26)
    case runRules, runRulesPaste, keepClipboard, keepSelection
    /// Run one of the user's actions on the selection in the app in front.
    case action(UUID)
    // M14 (row 8.15)
    /// Run one of the user's filters on the selection and paste the result over it.
    case filter(UUID)

    /// The fixed commands, in the order the Shortcuts page lists them.
    public static let fixed: [GlobalCommand] = [
        .open, .openSaved, .openSnippets, .historyWindow, .settings, .cheatSheet,
        .saveClipboard, .togglePause, .ignoreNext, .pastePlain, .typeClipboard, .quickPrevious, .quickNext,
    ] + (1...10).map { .pasteNth($0) }
        + [.pasteSequence, .resetSequence, .collect, .showQueue, .pasteMenu, .bezel]
        + (1...ExtraClipboards.count).flatMap { [GlobalCommand.slotCopy($0), .slotPaste($0)] }
        + [.runRules, .runRulesPaste, .keepClipboard, .keepSelection]

    public var id: String {
        switch self {
        case .open: return "open"
        case .openSaved: return "openSaved"
        case .openSnippets: return "openSnippets"
        case .historyWindow: return "historyWindow"
        case .settings: return "settings"
        case .cheatSheet: return "cheatSheet"
        case .saveClipboard: return "saveClipboard"
        case .togglePause: return "togglePause"
        case .ignoreNext: return "ignoreNext"
        case .pastePlain: return "pastePlain"
        case .typeClipboard: return "typeClipboard"
        case .quickPrevious: return "quickPrevious"
        case .quickNext: return "quickNext"
        case .pasteNth(let n): return "paste:\(n)"
        case .collection(let c): return "collection:\(c)"
        case .item(let i): return "item:\(i)"
        case .pasteSequence: return "pasteSequence"
        case .resetSequence: return "resetSequence"
        case .collect: return "collect"
        case .showQueue: return "showQueue"
        case .pasteMenu: return "pasteMenu"
        case .bezel: return "bezel"
        case .slotCopy(let n): return "slotCopy:\(n)"
        case .slotPaste(let n): return "slotPaste:\(n)"
        case .runRules: return "runRules"
        case .runRulesPaste: return "runRulesPaste"
        case .keepClipboard: return "keepClipboard"
        case .keepSelection: return "keepSelection"
        case .action(let a): return "action:\(a.uuidString)"
        case .filter(let f): return "filter:\(f.uuidString)"
        }
    }

    public init?(id: String) {
        if let f = GlobalCommand.fixed.first(where: { $0.id == id }) { self = f; return }
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        if parts.count == 2, parts[0] == "action", let u = UUID(uuidString: parts[1]) { self = .action(u); return }
        if parts.count == 2, parts[0] == "filter", let u = UUID(uuidString: parts[1]) { self = .filter(u); return }
        guard parts.count == 2, let n = Int64(parts[1]) else { return nil }
        switch parts[0] {
        case "collection": self = .collection(n)
        case "item": self = .item(n)
        default: return nil
        }
    }
}

/// One key for one command. A command may have several (row 12.11); a row without a key yet is kept so the
/// Shortcuts page can show it waiting to be recorded.
public struct KeyBinding: Codable, Hashable, Sendable {
    public var command: String
    public var shortcut: Shortcut?
    public init(command: String, shortcut: Shortcut?) { self.command = command; self.shortcut = shortcut }
    public init(_ command: GlobalCommand, _ shortcut: Shortcut?) { self.init(command: command.id, shortcut: shortcut) }
}

public enum KeyBindings {
    /// Every key in use: the two kept in their own settings (open, snippets) plus the list.
    public static func all(_ s: Settings) -> [KeyBinding] {
        var out: [KeyBinding] = []
        if let k = s.openShortcut { out.append(KeyBinding(.open, k)) }
        if let k = s.snippetsShortcut { out.append(KeyBinding(.openSnippets, k)) }
        return out + s.keyBindings.filter { $0.shortcut != nil }
    }

    /// Keys bound to more than one command (or twice to the same one); only the first can work.
    public static func clashes(_ s: Settings) -> Set<Shortcut> {
        var seen: Set<Shortcut> = [], twice: Set<Shortcut> = []
        for b in all(s) { if let k = b.shortcut, !seen.insert(k).inserted { twice.insert(k) } }
        return twice
    }

    /// The popup's own keys a global key would take over while the popup is open.
    public static func popupKeys(_ s: Settings) -> [Shortcut] {
        [s.pinShortcut, s.deleteShortcut, s.previewShortcut].compactMap { $0 }
    }

    /// Drops rows that point at items or collections that no longer exist.
    public static func pruned(_ list: [KeyBinding], items: Set<Int64>, collections: Set<Int64>, actions: Set<UUID>? = nil, filters: Set<UUID>? = nil) -> [KeyBinding] {
        list.filter { b in
            switch GlobalCommand(id: b.command) {
            case .item(let i)?: return items.contains(i)
            case .collection(let c)?: return collections.contains(c)
            case .action(let a)?: return actions?.contains(a) ?? true
            case .filter(let f)?: return filters?.contains(f) ?? true
            case nil: return false
            default: return true
            }
        }
    }
}

// MARK: Menu bar icon clicks (row 2.26)

public enum IconAction: String, Codable, CaseIterable, Sendable {
    case popup, menu, historyWindow, saved, snippets, togglePause, ignoreNext, settings, nothing
}

// MARK: Mouse triggers (rows 2.21, 15.21)

public enum ScreenCorner: String, Codable, CaseIterable, Sendable {
    case off, topLeft, topRight, bottomLeft, bottomRight

    /// The corner a point is in (within `slop` points of it) on any of the screens, or `.off`.
    /// Coordinates are AppKit's: y grows upwards.
    public static func at(_ x: Double, _ y: Double, screens: [(x: Double, y: Double, w: Double, h: Double)], slop: Double = 2) -> ScreenCorner {
        for s in screens where x >= s.x - slop && x <= s.x + s.w + slop && y >= s.y - slop && y <= s.y + s.h + slop {
            let left = x <= s.x + slop, right = x >= s.x + s.w - 1 - slop
            let bottom = y <= s.y + slop, top = y >= s.y + s.h - 1 - slop
            if top && left { return .topLeft }
            if top && right { return .topRight }
            if bottom && left { return .bottomLeft }
            if bottom && right { return .bottomRight }
        }
        return .off
    }
}

// MARK: Quick Copy (row 3.23)

/// How many lines of an item Quick Copy shows.
public enum QuickCopyLines {
    public static let choices = [1, 2, 3, 4, 6, 8, 10]
    /// A stored value outside the choices falls back to the nearest one.
    public static func clamp(_ n: Int) -> Int { choices.min { abs($0 - n) < abs($1 - n) } ?? 6 }
    /// The text to show: at most `lines` lines and a few hundred characters (the view adds "…" where it stops).
    public static func excerpt(_ text: String, lines: Int) -> String {
        let kept = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(lines).joined(separator: "\n")
        return String(kept.prefix(120 * lines))
    }
}

/// Steps the clipboard through the history without opening anything: previous goes one older, next one newer.
/// It starts from the newest item and starts over once it has been idle for `idle` seconds.
public struct QuickCopyCursor: Sendable {
    public private(set) var index = 0
    private var last: Date?
    public let idle: TimeInterval
    public init(idle: TimeInterval = 3) { self.idle = idle }

    /// The index of the item to put on the clipboard, or nil at either end.
    public mutating func step(older: Bool, count: Int, now: Date = Date()) -> Int? {
        if let last, now.timeIntervalSince(last) > idle { index = 0 }
        last = now
        guard count > 0 else { return nil }
        let next = index + (older ? 1 : -1)
        guard next >= 0, next < count else { return nil }
        index = next
        return index
    }

    public mutating func reset() { index = 0; last = nil }
}
