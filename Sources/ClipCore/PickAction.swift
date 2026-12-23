import Foundation

/// What picking an item does: put it on the clipboard, and maybe paste it, with or without formatting.
public enum PickAction: Equatable, Sendable {
    case copy, copyPlain, paste, pastePlain

    public var pastes: Bool { self == .paste || self == .pastePlain }
    public var plain: Bool { self == .copyPlain || self == .pastePlain }

    /// The action for Return, a click or a number/letter shortcut, given the modifier keys held
    /// (NSEvent.ModifierFlags raw value) and the two Behavior settings:
    ///
    /// | Paste automatically | Without formatting | none        | copy only | paste (other formatting) | paste (default formatting flipped) |
    /// | off                 | off                | copy        | ⌘         | ⌥ paste                  | ⌥⇧ paste plain |
    /// | off                 | on                 | copy plain  | ⌘         | ⌥ paste plain            | ⌥⇧ paste formatted |
    /// | on                  | off                | paste       | ⌥         | ⌘ paste                  | ⌘⇧ paste plain |
    /// | on                  | on                 | paste plain | ⌥         | ⌘ paste plain            | ⌘⇧ paste formatted |
    ///
    /// Returns nil for combinations that mean nothing (the pick is ignored).
    public static func forModifiers(_ raw: UInt, settings: Settings) -> PickAction? {
        let m = raw & Shortcut.mask
        let auto = settings.pasteAutomatically, plain = settings.pasteWithoutFormatting
        let copyKey = auto ? Shortcut.option : Shortcut.command
        let pasteKey = auto ? Shortcut.command : Shortcut.option
        switch m {
        case 0: return auto ? (plain ? .pastePlain : .paste) : (plain ? .copyPlain : .copy)
        case copyKey: return .copy
        case pasteKey: return plain ? .pastePlain : .paste
        case pasteKey | Shortcut.shift: return plain ? .paste : .pastePlain
        default: return nil
        }
    }

    /// Modifier symbols for each action, for the hints in the popup footer and Settings.
    public static func hints(_ settings: Settings) -> (copy: String, paste: String, flipped: String) {
        settings.pasteAutomatically ? ("⌥", "⌘", "⌘⇧") : ("⌘", "⌥", "⌥⇧")
    }
}
