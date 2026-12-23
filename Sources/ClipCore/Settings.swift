import Foundation

/// A keyboard shortcut: the physical key, the modifier keys, and the label of the key the user actually pressed
/// (so a German or French layout shows its own letter, not the US one).
public struct Shortcut: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    /// NSEvent.ModifierFlags raw value, limited to ⌃⌥⇧⌘.
    public var modifiers: UInt
    public var keyLabel: String

    public init(keyCode: UInt16, modifiers: UInt, keyLabel: String) {
        self.keyCode = keyCode; self.modifiers = modifiers & Shortcut.mask; self.keyLabel = keyLabel
    }

    public static let control: UInt = 1 << 18, option: UInt = 1 << 19, shift: UInt = 1 << 17, command: UInt = 1 << 20
    public static let mask: UInt = control | option | shift | command

    public var display: String {
        var s = ""
        if modifiers & Shortcut.control != 0 { s += "⌃" }
        if modifiers & Shortcut.option != 0 { s += "⌥" }
        if modifiers & Shortcut.shift != 0 { s += "⇧" }
        if modifiers & Shortcut.command != 0 { s += "⌘" }
        return s + keyLabel
    }

    // Defaults (US key codes; labels are refreshed from the user's layout at run time).
    public static let defaultOpen = Shortcut(keyCode: 8, modifiers: shift | command, keyLabel: "C")
    public static let defaultPin = Shortcut(keyCode: 35, modifiers: option, keyLabel: "P")
    public static let defaultDelete = Shortcut(keyCode: 51, modifiers: option, keyLabel: "⌫")
    public static let defaultPreview = Shortcut(keyCode: 49, modifiers: control, keyLabel: "Space")
}

public enum SearchMode: String, Codable, CaseIterable, Sendable { case exact, fuzzy, regexp, mixed }
public enum SortOrder: String, Codable, CaseIterable, Sendable { case lastCopied, firstCopied, numberOfCopies }
public enum PopupPosition: String, Codable, CaseIterable, Sendable { case cursor, menuIcon, windowCenter, screenCenter, lastPosition }
public enum PinPosition: String, Codable, CaseIterable, Sendable { case top, bottom }
public enum HighlightStyle: String, Codable, CaseIterable, Sendable { case bold, color, italic, underline }
public enum SearchFieldVisibility: String, Codable, CaseIterable, Sendable { case always, duringSearch, never }
public enum PopupLayout: String, Codable, CaseIterable, Sendable { case list, cards }
public enum Theme: String, Codable, CaseIterable, Sendable { case system, light, dark }
public enum DockIcon: String, Codable, CaseIterable, Sendable { case never, whileWindowOpen, always }
public enum MenuIcon: String, Codable, CaseIterable, Sendable { case clipboard, scissors, paperclip, stack }

/// Every user setting, with its default. Stored as one JSON value; keys missing from an older save take their
/// default, so new settings never break an existing install.
public struct Settings: Codable, Equatable, Sendable {
    // General
    public var openShortcut: Shortcut? = .defaultOpen
    public var pinShortcut: Shortcut? = .defaultPin
    public var deleteShortcut: Shortcut? = .defaultDelete
    public var previewShortcut: Shortcut? = .defaultPreview
    public var pasteAutomatically = true
    public var pasteWithoutFormatting = false
    public var searchMode: SearchMode = .exact
    public var soundOnCopy = false
    public var soundOnPaste = false
    public var notifyOnCopy = false
    // Storage
    /// Master switch: when off, nothing new is recorded (the history already kept stays).
    public var keepHistory = true
    public var saveText = true
    public var saveImages = true
    public var saveFiles = true
    /// Unpinned items kept; 0 means no limit.
    public var historyLimit = 500
    /// Total size kept, in megabytes; 0 means no limit.
    public var sizeLimitMB = 0
    public var sortBy: SortOrder = .lastCopied
    /// Delete items not copied for this many days; 0 = never.
    public var deleteAfterDays = 0
    /// Each kind's own limits (missing kinds have none).
    public var kindRules: [String: KindRule] = [:]
    /// Run text recognition on pictures (for search and captions); on this Mac only.
    public var recognizeText = true
    /// Fetch the page title of copied links (contacts the linked site).
    public var linkPreviews = false
    // Appearance
    public var theme: Theme = .system
    /// Text size of the lists, in percent (80–150).
    public var textScale = 100
    public var dockIcon: DockIcon = .whileWindowOpen
    public var pickerTabs = true
    /// The picker as a list, or as a strip of cards along the bottom of the screen.
    public var popupLayout: PopupLayout = .list
    /// Double-tapping this modifier opens the picker too ("" = off; "command", "option", "control", "shift").
    public var doubleTapModifier = ""
    /// What goes between items with Paste All.
    public var pasteAllSeparator: PasteSeparator = .newline
    public var showItemNumbers = true
    public var showKindIcons = false
    public var showTimestamps = true
    public var showSizes = false
    public var showThumbnails = true
    /// Search the whole history, not only the open tab or sidebar entry.
    public var searchAllTabs = false
    public var popupPosition: PopupPosition = .cursor
    /// For Screen center and Last position: 0 = the screen with keyboard focus, n = the n-th screen.
    public var popupScreen = 0
    public var pinPosition: PinPosition = .top
    public var imageMaxHeight = 40
    public var previewAutomatically = true
    public var previewDelayMs = 1500
    public var highlightStyle: HighlightStyle = .bold
    public var showSpecialSymbols = true
    public var showMenuIcon = true
    public var menuIcon: MenuIcon = .clipboard
    public var showRecentCopyInMenuBar = false
    public var recentCopyLength = 20
    public var searchField: SearchFieldVisibility = .always
    public var showTitle = true
    public var showAppIcons = true
    public var showColorSwatch = true
    public var showFooter = true
    public var popupWidth = 420.0
    public var popupHeight = 480.0
    public var lastPopupOrigin: [Double]? = nil
    // Privacy
    public var detectSecrets = true
    /// Keep secrets in the history, always masked (off = secrets are never stored).
    public var keepSecretsMasked = true
    /// Re-mark a detected secret on the clipboard as concealed, so other clipboard apps skip it.
    public var concealDetected = true
    /// Empty the clipboard this many seconds after a secret was copied, if nothing else was copied since; 0 = never.
    public var autoClearSecretsSeconds = 90
    public var detectCards = true
    public var detectSSN = true
    public var detectIBAN = false
    public var detectRandomStrings = true
    /// Single-line text copied from these apps is treated as a secret.
    public var concealApps: [String] = Settings.defaultConcealApps
    public var notifyOnConceal = true
    public var requireAuthForSecrets = true
    /// Hide the history's content while the screen is shared or recorded.
    public var hideWhenSharing = true
    /// Keep our windows out of screenshots, recordings and shared screens.
    public var hideFromCaptures = true
    public var askBeforeDelete = true
    // Tools (M5)
    /// Show links, phone numbers, dates and similar as chips under an item's text.
    public var showChips = true
    /// Offer Translate when an item's language isn't one of yours.
    public var offerTranslation = true
    /// Where addresses open.
    public var mapsApp: SmartLink.MapsApp = .apple
    /// The app links open in (nil: the default browser).
    public var linkApp: String? = nil
    // Intelligence (M6)
    /// A one-line summary for long text when it's copied (Apple Intelligence).
    public var autoSummaries = true
    /// Clips findable from macOS Spotlight (code and secrets never are).
    public var spotlight = false
    /// Fetch currency rates once a day for conversions (uses the network).
    public var currencyRates = false
    // Clipboard log and shell history (M7)
    /// Keep a log of every clipboard change (who wrote it, what kind, how long; no content by default).
    public var logEnabled = true
    /// Keep the first 120 characters of each change in the log (never for secrets or concealed copies).
    public var logPreviews = false
    /// Tell your own ⌘C / ⌘X from copies apps make by themselves, and log ⌘V (needs Accessibility).
    public var trackKeys = false
    /// Watch the system's pasteboard service to list apps that opened the clipboard right after a change.
    public var watchServiceLog = false
    /// Check shell history files for secrets when they change.
    public var shellWatch = true
    /// Remove secret-looking commands from shell history as soon as they're found (a backup is kept).
    public var shellAutoScrub = false
    // Finish (M8)
    /// Look for a newer version once a day (only when the app has an update address).
    public var checkForUpdates = true
    /// The preview panel's toolbar buttons, in order (ids; see the app's ToolbarAction).
    public var previewToolbar: [String] = Settings.defaultPreviewToolbar
    public static let defaultPreviewToolbar = ["copy", "pin", "edit", "copyText", "delete"]
    // Snippets (M9)
    /// Opens the popup on its Snippets tab from any app.
    public var snippetsShortcut: Shortcut? = nil
    /// Snippets also turn up in the popup's search on the other tabs.
    public var snippetsInSearch = true
    /// Type a snippet's keyword in any app to replace it (needs Accessibility).
    public var expansionEnabled = false
    public var expansionMode: ExpansionMode = .afterDelimiter
    /// Delimiter mode: the space or punctuation that ended the keyword is typed again after the snippet.
    public var keepDelimiter = true
    /// Keywords also expand right after letters or digits (e.g. "xsig" when the keyword is "sig").
    public var expandInsideWords = false
    public var expansionSound = false
    /// 0 fast, 1 normal, 2 slow (for apps that drop keystrokes).
    public var expansionSpeed = 1
    /// Apps (bundle ids) where keywords never expand.
    public var expansionExcludedApps: [String] = []
    /// After a snippet is pasted or expanded, the clipboard gets back what it held before.
    public var restoreAfterSnippet = true
    /// The same after picking a history item (rows 3.19).
    public var restoreAfterPick = false
    /// Seconds before the clipboard is put back (0.1–0.9).
    public var restoreDelay = 0.5
    /// Folder holding the snippets file ("" = the app's own folder in Application Support).
    public var snippetsFolder = ""
    /// Reload the snippets when the file changes (e.g. edited on another Mac through a shared folder).
    public var watchSnippetsFile = true
    /// Dated backup of the snippets every N days (0 = off), keeping the newest M.
    public var snippetBackupDays = 7
    public var snippetBackupsKept = 10
    public var snippetSort: SnippetSort = .name
    // Global keys and triggers (M10)
    /// Every global key other than the open and snippets ones, several per command allowed (row 12.11).
    public var keyBindings: [KeyBinding] = []
    /// Apps (bundle ids) in front of which our global keys are switched off, so the app gets them (row 2.22).
    public var shortcutsOffIn: [String] = []
    /// "Paste item N" keys paste; off: they only put it on the clipboard (row 3.21).
    public var nthKeysPaste = true
    /// Quick Copy pastes once the keys are let go (row 3.23).
    public var quickCopyPastes = false
    /// Quick Copy shows the item in a card at the bottom centre of the screen (off: a short note near the pointer).
    public var quickCopyPreview = true
    /// Lines of text Quick Copy shows at most, in the card or the note (QuickCopyLines.choices).
    public var quickCopyLines = 6
    /// Seconds between characters when typing an item in (rows 3.18, 15.19).
    public var typeInDelay = 0.01
    /// Mouse button whose hold opens the popup: 0 off, 2 middle, 3 back, 4 forward (row 2.21).
    public var mouseHoldButton = 0
    public var mouseHoldDelay = 1.0
    public var hotCorner: ScreenCorner = .off
    public var hotCornerDelay = 0.3
    /// What a click, ⌥-click and right-click (or ⌃-click) on the menu bar icon do (row 2.26).
    public var iconClick: IconAction = .popup
    public var iconOptionClick: IconAction = .togglePause
    public var iconRightClick: IconAction = .menu
    // Search and safety nets (M11)
    /// Seconds after the last key before the list filters (0 = at once; row 15.16).
    public var searchDelay = 0.0
    /// Text typed with the wrong keyboard layout still finds (row 5.16).
    public var searchAcrossLayouts = true
    /// The newest searches first (row 5.18).
    public var recentSearches: [String] = []
    /// Keep the page address and window title a copy came from (row 1.22).
    public var keepSourceDetails = true
    /// Ask before a lower limit or a shorter keep time deletes items (row 10.14).
    public var warnBeforeTrim = true
    /// Clear the history (pinned and saved items stay) every N minutes; 0 = never (rows 10.16, 15.24).
    public var wipeEveryMinutes = 0
    /// Items the limits remove are written to text files first (row 10.17).
    public var archiveTrimmed = false
    /// Folder for those files ("" = the app's own Archive folder).
    public var archiveFolder = ""
    // Paste queue and sequences (M12)
    /// The paste queue pastes plain text, without formatting (rows 4.7, 16.8).
    public var queuePlainText = false
    /// Paste Sequentially: seconds without a press before it starts over from the newest (0 = never; row 15.23).
    public var sequenceTimeout = 60
    /// Paste Sequentially adds a new line after each text it pastes (row 4.8).
    public var sequenceNewline = true
    /// ⌘C twice quickly joins the copy onto the item before it (row 4.9).
    public var appendOnDoubleCopy = false
    public var appendSeparator: PasteSeparator = .newline
    /// Items kept in the five extra clipboards (0 = empty; row 4.10).
    public var extraClipboards: [Int64] = []
    /// Rows already pasted from the app carry a mark (row 3.20).
    public var markPasted = true
    /// How many of the newest items the paste menu (and the menu bar menu) lists (row 2.20).
    public var pasteMenuCount = 10
    public var menuRecentCount = 5
    /// The big one-item view: its size, and whether letting go of the keys pastes (row 2.23).
    public var bezelWidth = 500.0
    public var bezelHeight = 320.0
    public var bezelPastesOnRelease = true
    /// Which row is highlighted when the popup opens (row 2.24).
    public var openSelection: OpenSelection = .newest
    // Rules and actions (M13)
    /// Rules run on new copies, in order (rows 18.1, 18.2).
    public var copyRules: [CopyRule] = []
    /// All rules on or off at once (menu bar menu).
    public var rulesOn = true
    /// The user's own actions (rows 18.3, 8.26).
    public var customActions: [CustomAction] = []
    /// Our own clipboard writes say they come from us; temporary ones are marked transient (row 9.23).
    public var markOwnWrites = true
    /// The largest copy kept, in MB; a bigger one offers "Save Anyway" (row 1.25).
    public var maxCopyMB = 50
    // Filters and splitting (M14)
    /// The user's filters (row 8.13); new users start with a few examples.
    public var textFilters: [TextFilter] = TextFilter.examples()
    /// How Split into Items last split (row 8.25).
    public var splitter = Splitter()
    /// Items copied or pasted as files are written here and removed after a day (row 3.25).
    public var fileCopyHours = 24
    // Command line, AI tools, hooks, suggestions (M15)
    /// The `gwclip` command-line tool may talk to the app (row 13.13). Off until switched on.
    public var cliEnabled = false
    /// AI tools may use the history through `gwclip mcp` (row 13.14). Off by default; needs `cliEnabled`.
    public var mcpEnabled = false
    /// Shell commands run on events (row 18.5).
    public var eventHooks: [EventHook] = []
    /// The popup's Suggested tab (rows 5.20, 15.34).
    public var suggestions = true
    // Organising (M16)
    /// A colour per tag ("#RRGGBB"), set in the tag manager (row 6.17).
    public var tagColors: [String: String] = [:]
    /// Other histories besides the default one (row 10.20), and the one in use ("" = default).
    public var profiles: [String] = []
    public var activeProfile = ""
    // Item tools (M17)
    /// Search the Web (row 8.19): the search engine, and the address used for "Other" (with %s for the text).
    public var searchEngine: SearchEngine = .duckDuckGo
    public var customSearch = ""
    // Editing, locks and storage modes (M18)
    /// Lock the whole history behind Touch ID or the Mac's password (row 9.21).
    public var lockHistory = false
    /// Minutes away from the app after which the history and locked collections lock again; 0 = only at sleep,
    /// screen lock or Lock Now (row 15.25).
    public var relockMinutes = 3
    /// Lock again when the Mac sleeps or its screen locks.
    public var lockOnSleep = true
    /// Keep the history in memory only: nothing is written to disk and it is gone when the app quits (row 10.19).
    public var memoryOnlyHistory = false
    /// The app Edit in Another App opens items with (its path); "" = the default app for the file (row 6.24).
    public var externalEditor = ""
    // Capture and preview (M19)
    /// Keep copies of copied files inside their items, up to `keepFileMB` for all files of one copy (row 1.24).
    public var keepFileContents = false
    public var keepFileMB = 10
    /// New screenshots in the screenshot folder join the history (rows 1.27, 15.35); optionally the file then goes
    /// to the Trash.
    public var addScreenshots = false
    public var trashScreenshotsAfter = false
    /// Where the preview sits beside the popup, and how wide it is (rows 7.11, 16.11).
    public var previewSide: PreviewSide = .auto
    public var previewWidth = 340
    /// Rows show formatted text with its bold, italics, underline and colour (row 7.14).
    public var richRows = false
    /// Seconds a small preview of each new copy stays on screen; 0 = off (row 7.15).
    public var copyPreviewSeconds = 0
    /// Characters a row's title shows at most; 0 = as much as fits (row 7.16).
    public var rowTitleLength = 0
    // The look (M20)
    /// The popup's colour theme ("" = follow macOS, "custom" = `customTheme`) (row 12.8).
    public var colorTheme = ColorTheme.none
    public var customTheme = ColorTheme.customDefault
    /// Row height, lines of text per row, and how the highlighted row is marked (row 12.9).
    public var rowDensity: RowDensity = .regular
    public var rowLines = 1
    public var selectionStyle: SelectionStyle = .filled
    /// The history window stays above other windows; windows are see-through at this % while not in front (100 =
    /// solid) (row 12.10).
    public var historyOnTop = false
    public var inactiveOpacity = 100
    /// The Dock icon's style, while it is shown (row 12.12).
    public var dockIconStyle: DockIconStyle = .standard
    /// The menu bar icon blinks when a copy is kept (row 12.14).
    public var animateMenuIcon = true
    /// Brief notes for actions that have no window of their own (paused, copied from the menu …) (row 15.27).
    public var showNotices = true
    /// Pressing the open shortcut twice quickly (row 15.22).
    public var doublePress: DoublePress = .close
    /// Milliseconds before ⌘V, and between items in Paste All (row 15.18).
    public var pasteDelayMs = 80
    public var pasteAllGapMs = 180
    /// Ask before quitting (row 16.12).
    public var confirmQuit = false
    // App housekeeping (M21)
    /// The version last opened, for What's New (row 13.18).
    public var lastSeenVersion = ""
    /// Tips as notifications now and then (rows 13.23, 15.30), and how far along they are.
    public var tipsOn = true
    public var tipsShown = 0
    public var lastTipAt: Date?
    public var firstUseAt: Date?
    /// Setup cards closed by the user (row 13.26).
    public var dismissedCards: [String] = []
    /// The offer to move into Applications was made (row 13.22).
    public var moveOffered = false
    /// Pasting was allowed at some point, so losing it is worth a word (row 15.36).
    public var accessibilityWasGranted = false
    // Ignore
    public var ignoredApps: [String] = []
    public var ignoreAllExceptListed = false
    public var ignoredTypes: [String] = Settings.defaultIgnoredTypes
    public var ignoredPatterns: [String] = []
    // Advanced
    public var paused = false
    public var ignoreNextCopy = false
    public var clearOnQuit = false
    public var clearSystemClipboardToo = false
    public var askBeforeClear = true
    /// Seconds between clipboard checks.
    public var checkInterval = 0.5
    // First run
    public var welcomeDone = false
    public var maccyImportOffered = false

    public init() {}

    public func rule(for kind: RuleKind) -> KindRule { kindRules[kind.rawValue] ?? KindRule() }
    public mutating func setRule(_ r: KindRule, for kind: RuleKind) { kindRules[kind.rawValue] = r.isDefault ? nil : r }

    /// Password apps whose single-line copies are treated as secrets (removable; Reset brings them back).
    public static let defaultConcealApps = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "org.keepassxc.keepassxc", "com.lastpass.LastPass",
    ]

    public var secretOptions: SecretDetector.Options {
        var o = SecretDetector.Options()
        o.cards = detectCards; o.ssn = detectSSN; o.iban = detectIBAN; o.randomStrings = detectRandomStrings
        return o
    }

    /// App-specific marker types that mean "don't keep this", removable by the user.
    public static let defaultIgnoredTypes = [
        "com.agilebits.onepassword", "com.typeit4me.clipping", "de.petermaurer.TransientPasteboardType",
        "Pasteboard generator type", "net.antelle.keeweb",
    ]

    /// Loads settings saved as JSON, filling every missing key with its default.
    public static func decode(_ data: Data?) -> Settings {
        guard let data, let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONEncoder().encode(Settings()),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any] else { return Settings() }
        for (k, v) in stored where merged.keys.contains(k) || k == "lastPopupOrigin" || k.hasSuffix("Shortcut") { merged[k] = v }
        guard let json = try? JSONSerialization.data(withJSONObject: merged),
              let s = try? JSONDecoder().decode(Settings.self, from: json) else { return Settings() }
        return s
    }

    /// Saves as JSON, writing cleared values (a removed shortcut) as null so they stay cleared after a relaunch.
    public func encoded() -> Data {
        guard let data = try? JSONEncoder().encode(self),
              var dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return Data() }
        let optionals: [(String, Any?)] = [("openShortcut", openShortcut), ("pinShortcut", pinShortcut),
                                           ("deleteShortcut", deleteShortcut), ("previewShortcut", previewShortcut),
                                           ("snippetsShortcut", snippetsShortcut),
                                           ("lastPopupOrigin", lastPopupOrigin)]
        for (key, value) in optionals where value == nil { dict[key] = NSNull() }
        return (try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])) ?? data
    }
}
