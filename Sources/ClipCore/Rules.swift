import Foundation

// MARK: Rules on new copies (rows 18.1, 18.2, 15.28, 9.20, 9.22)

/// When a rule runs.
public enum RuleTrigger: String, Codable, CaseIterable, Sendable {
    /// On every copy recorded.
    case everyCopy
    /// Only when ⌘C is pressed twice quickly (the second copy runs it).
    case doubleCopy
    /// Only when asked: Run Rules (a key, the menu bar menu, an item's menu).
    case onDemand
}

/// How a rule looks at the copied text.
public enum TextTest: String, Codable, CaseIterable, Sendable {
    case any, contains, notContains, equals, beginsWith, endsWith, wildcard, regex, isEmpty
}

/// One thing a rule does, in order.
public enum RuleStep: Codable, Hashable, Sendable {
    /// Don't keep the copy (later steps don't run).
    case skip
    /// One of the text tools (a `TextTransform` raw value).
    case transform(String)
    case replace(find: String, with: String, regex: Bool)
    /// New text; `{text}` stands for the copied text.
    case setText(String)
    /// Keep only the plain text (formatting is dropped).
    case plainTextOnly
    case collection(Int64)
    case pin
    case save
    case tag(String)
    /// The item's name; `{text}` stands for its first line.
    case rename(String)
    /// A notification; empty = the copied text.
    case notify(String)
    case sound(String)
    /// Clears the clipboard this many seconds after the copy, unless something else was copied (row 9.22).
    case clearClipboardAfter(Int)
    /// Removes the item from the history this many minutes after the copy, unless pinned (rows 9.22, 15.28).
    case deleteAfter(Int)
    /// Runs one of the user's actions on the copy (row 18.3).
    case action(UUID)
}

public struct CopyRule: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name = ""
    public var enabled = true
    public var trigger: RuleTrigger = .everyCopy
    public var test: TextTest = .any
    public var pattern = ""
    public var matchCase = false
    /// Bundle ids of the apps it applies to (empty: any app).
    public var apps: [String] = []
    /// Part of the window title it applies to (empty: any window).
    public var windowTitle = ""
    /// The kinds it applies to (empty: any).
    public var kinds: [ClipKind] = []
    public var steps: [RuleStep] = []
    /// Changed text goes back on the clipboard, so a paste gets the result.
    public var writeBack = true
    /// No rule after this one runs once this one matched.
    public var stopAfter = false

    public init(name: String = "", steps: [RuleStep] = []) { self.name = name; self.steps = steps }
}

/// What a rule looks at.
public struct RuleInput: Sendable {
    public var text: String?
    public var application: String?
    public var windowTitle: String?
    public var kind: ClipKind
    public init(text: String?, application: String?, windowTitle: String?, kind: ClipKind) {
        self.text = text; self.application = application; self.windowTitle = windowTitle; self.kind = kind
    }
    public init(_ item: ClipItem) {
        self.init(text: item.fileURLs.isEmpty ? item.plainText : item.fileURLs.map(\.path).joined(separator: "\n"),
                  application: item.application, windowTitle: item.windowTitle, kind: item.kind)
    }
}

/// What the matching rules asked for, all steps together.
public struct RuleOutcome: Equatable, Sendable {
    public var matched: [String] = []
    public var skip = false
    /// The new text, when a step changed it.
    public var text: String?
    public var plainOnly = false
    public var collections: Set<Int64> = []
    public var pin = false
    public var save = false
    public var tags: [String] = []
    public var title: String?
    public var notices: [String] = []
    public var sounds: [String] = []
    public var clearAfter: Int?
    public var deleteAfter: Int?
    public var actions: [UUID] = []
    public var writeBack = false

    public init() {}
    public var changesContents: Bool { text != nil || plainOnly }
    public var isEmpty: Bool { matched.isEmpty }

    /// Applies the changes to an item before it is kept: new text replaces the contents (as plain text), and the
    /// name, tags, collections, saved mark and expiry are set.
    public func apply(to item: inout ClipItem, now: Date = Date()) {
        if let text {
            item.contents = [ClipContent(type: ClipType.plainText, data: Data(text.utf8))]
        } else if plainOnly, let plain = item.plainText, item.fileURLs.isEmpty {
            item.contents = [ClipContent(type: ClipType.plainText, data: Data(plain.utf8))]
        }
        if changesContents {
            item.title = ClipItem.makeTitle(item.contents)
            item.savedFingerprint = item.computedFingerprint
            item.category = Category.detect(item)
        }
        if let title { item.customTitle = title }
        for t in tags where !item.tags.contains(t) { item.tags.append(t) }
        item.collections.formUnion(collections)
        if save { item.saved = true }
        if let m = deleteAfter, m > 0 { item.expiresAt = now.addingTimeInterval(Double(m) * 60) }
    }
}

public enum Rules {
    /// Whether the rule's conditions hold (the trigger is checked by `run`).
    public static func matches(_ rule: CopyRule, _ input: RuleInput) -> Bool {
        if !rule.apps.isEmpty, !rule.apps.contains(input.application ?? "") { return false }
        if !rule.kinds.isEmpty, !rule.kinds.contains(input.kind) { return false }
        if !rule.windowTitle.isEmpty, !(input.windowTitle ?? "").localizedCaseInsensitiveContains(rule.windowTitle) { return false }
        let text = input.text ?? ""
        let opts: String.CompareOptions = rule.matchCase ? [] : [.caseInsensitive]
        let p = rule.pattern
        switch rule.test {
        case .any: return true
        case .isEmpty: return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .contains: return !p.isEmpty && text.range(of: p, options: opts) != nil
        case .notContains: return p.isEmpty || text.range(of: p, options: opts) == nil
        case .equals: return text.compare(p, options: opts) == .orderedSame
        case .beginsWith: return !p.isEmpty && text.range(of: p, options: opts.union(.anchored)) != nil
        case .endsWith: return !p.isEmpty && text.range(of: p, options: opts.union([.anchored, .backwards])) != nil
        case .wildcard: return wildcardRegex(p, matchCase: rule.matchCase).map { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil } ?? false
        case .regex:
            guard let re = try? NSRegularExpression(pattern: p, options: rule.matchCase ? [] : [.caseInsensitive]) else { return false }
            return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
    }

    /// `*` any run of characters, `?` one character; the whole text must match.
    static func wildcardRegex(_ p: String, matchCase: Bool) -> NSRegularExpression? {
        let body = p.map { c -> String in
            switch c { case "*": return ".*"; case "?": return "."; default: return NSRegularExpression.escapedPattern(for: String(c)) }
        }.joined()
        return try? NSRegularExpression(pattern: "^" + body + "$", options: matchCase ? [.dotMatchesLineSeparators] : [.caseInsensitive, .dotMatchesLineSeparators])
    }

    /// Runs the enabled rules for `trigger` (nil: every enabled rule, as Run Rules does), in order. Text steps
    /// work on the text as earlier steps left it, and later rules test that text.
    public static func run(_ rules: [CopyRule], on input: RuleInput, trigger: RuleTrigger?) -> RuleOutcome {
        var out = RuleOutcome()
        var current = input
        for rule in rules where rule.enabled && (trigger == nil || rule.trigger == trigger) {
            guard matches(rule, current) else { continue }
            out.matched.append(rule.name)
            if rule.writeBack { out.writeBack = true }
            for step in rule.steps {
                switch step {
                case .skip:
                    out.skip = true
                    return out
                case .transform(let id):
                    if let t = TextTransform(rawValue: id), let text = current.text, let r = t.apply(text) { setText(r, &current, &out) }
                case .replace(let find, let with, let regex):
                    guard let text = current.text, !find.isEmpty else { break }
                    if regex {
                        guard let re = try? NSRegularExpression(pattern: find, options: rule.matchCase ? [] : [.caseInsensitive]) else { break }
                        setText(re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: with), &current, &out)
                    } else {
                        setText(text.replacingOccurrences(of: find, with: with, options: rule.matchCase ? [] : [.caseInsensitive]), &current, &out)
                    }
                case .setText(let t): setText(t.replacingOccurrences(of: "{text}", with: current.text ?? ""), &current, &out)
                case .plainTextOnly: out.plainOnly = true
                case .collection(let c): out.collections.insert(c)
                case .pin: out.pin = true
                case .save: out.save = true
                case .tag(let t): if !t.isEmpty, !out.tags.contains(t) { out.tags.append(t) }
                case .rename(let t):
                    let first = (current.text ?? "").split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
                    out.title = t.replacingOccurrences(of: "{text}", with: first)
                case .notify(let t): out.notices.append(t.isEmpty ? (current.text ?? "") : t)
                case .sound(let s): out.sounds.append(s)
                case .clearClipboardAfter(let s): if s > 0 { out.clearAfter = s }
                case .deleteAfter(let m): if m > 0 { out.deleteAfter = m }
                case .action(let a): out.actions.append(a)
                }
            }
            if rule.stopAfter { break }
        }
        return out
    }

    private static func setText(_ t: String, _ current: inout RuleInput, _ out: inout RuleOutcome) {
        guard t != current.text else { return }
        current.text = t
        out.text = t
    }

    /// What's wrong with a rule as written (a pattern that isn't a valid regular expression), or nil.
    public static func problem(_ rule: CopyRule) -> String? {
        if rule.test == .regex, (try? NSRegularExpression(pattern: rule.pattern)) == nil { return "pattern" }
        for case .replace(let find, _, true) in rule.steps where (try? NSRegularExpression(pattern: find)) == nil { return "replace" }
        return nil
    }

    /// Ready-made rules the editor offers (row 9.20 among them).
    public static func templates() -> [CopyRule] {
        var noPictures = CopyRule(name: "Don't keep pictures from an app", steps: [.skip])
        noPictures.kinds = [.image]
        var tracking = CopyRule(name: "Remove tracking from copied links", steps: [.transform(TextTransform.removeTracking.rawValue)])
        tracking.test = .beginsWith; tracking.pattern = "http"
        var plain = CopyRule(name: "Keep copies from an app as plain text", steps: [.plainTextOnly])
        plain.test = .any
        var expire = CopyRule(name: "Forget copies from an app after 10 minutes", steps: [.deleteAfter(10), .clearClipboardAfter(60)])
        expire.test = .any
        var trim = CopyRule(name: "Trim spaces around copied text", steps: [.transform(TextTransform.trim.rawValue)])
        trim.kinds = [.text]
        var codes = CopyRule(name: "Tag one-time codes and forget them", steps: [.tag("code"), .clearClipboardAfter(90), .deleteAfter(5)])
        codes.test = .regex; codes.pattern = "^\\s*\\d{4,8}\\s*$"
        return [noPictures, tracking, plain, expire, trim, codes]
    }
}
