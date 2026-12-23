import Foundation

// MARK: Query syntax (row 5.19)

/// Search words with operators: all words must appear (any order); `"exact phrase"`; `-word` or `NOT word`
/// leaves out; `a OR b` (also `a | b`) takes either; `word*` any ending (`*` inside a word: anything there);
/// `^word` at the start of a line; `word$` at the end of one. Case and accents are ignored.
public struct QuerySyntax: Equatable, Sendable {
    public struct Term: Equatable, Sendable {
        public var text: String
        public var phrase = false
        public var lineStart = false
        public var lineEnd = false
        public init(text: String, phrase: Bool = false, lineStart: Bool = false, lineEnd: Bool = false) {
            self.text = text; self.phrase = phrase; self.lineStart = lineStart; self.lineEnd = lineEnd
        }
    }

    /// Every group must match; a group matches when any of its terms does (OR).
    public var must: [[Term]] = []
    /// None of these may match.
    public var not: [Term] = []

    /// Whether the text uses any operator (plain words keep the ordinary search).
    public static func uses(_ query: String) -> Bool {
        if query.contains("\"") { return true }
        for t in query.split(separator: " ").map(String.init) {
            if t == "OR" || t == "NOT" || t == "|" { return true }
            if t.count > 1, t.hasPrefix("-") || t.hasPrefix("+") || t.hasPrefix("^") || t.hasSuffix("$") { return true }
            if t.count > 1, t.contains("*") { return true }
        }
        return false
    }

    public static func parse(_ query: String) -> QuerySyntax {
        // Tokens: quoted phrases stay whole.
        var tokens: [(String, Bool)] = []
        var current = "", quoted = false
        func flush(_ phrase: Bool) { if !current.isEmpty { tokens.append((current, phrase)) }; current = "" }
        for ch in query {
            if ch == "\"" { flush(quoted); quoted.toggle(); continue }
            if ch == " " && !quoted { flush(false); continue }
            current.append(ch)
        }
        flush(quoted)

        var q = QuerySyntax()
        var negateNext = false, orNext = false
        for (raw, phrase) in tokens {
            if !phrase && (raw == "OR" || raw == "|") { orNext = !q.must.isEmpty; continue }
            if !phrase && raw == "NOT" { negateNext = true; continue }
            var text = raw, negate = negateNext
            negateNext = false
            if !phrase, text.count > 1, text.hasPrefix("-") { negate = true; text.removeFirst() }
            if !phrase, text.count > 1, text.hasPrefix("+") { text.removeFirst() }
            var term = Term(text: text, phrase: phrase)
            if !phrase, text.count > 1, text.hasPrefix("^") { term.lineStart = true; term.text.removeFirst() }
            if !phrase, term.text.count > 1, term.text.hasSuffix("$") { term.lineEnd = true; term.text.removeLast() }
            guard !term.text.isEmpty else { continue }
            if negate { q.not.append(term); orNext = false; continue }
            if orNext, !q.must.isEmpty { q.must[q.must.count - 1].append(term) } else { q.must.append([term]) }
            orNext = false
        }
        return q
    }

    /// The ranges of the words found when the text matches, or nil.
    public func matches(_ text: NSString) -> [NSRange]? {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) as NSString
        let sameLength = folded.length == text.length
        var ranges: [NSRange] = []
        for t in not where !Self.find(t, in: folded).isEmpty { return nil }
        for group in must {
            let hits = group.flatMap { Self.find($0, in: folded) }
            if hits.isEmpty { return nil }
            ranges += hits.prefix(20)
        }
        guard !must.isEmpty || !not.isEmpty else { return nil }
        return sameLength ? ranges : []
    }

    static func find(_ t: Term, in folded: NSString) -> [NSRange] {
        let word = t.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var pattern = NSRegularExpression.escapedPattern(for: word).replacingOccurrences(of: "\\*", with: "[^\\n]*?")
        if t.lineStart { pattern = "^[ \\t]*" + pattern }
        if t.lineEnd { pattern += "[ \\t]*$" }
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return [] }
        return re.matches(in: folded as String, range: NSRange(location: 0, length: folded.length)).prefix(50).map(\.range).filter { $0.length > 0 }
    }
}

// MARK: Typed with the wrong keyboard layout (row 5.16)

public enum LayoutSwap {
    /// Each layout maps a character to the key that types it (any number per key, e.g. key code × 2 + shift).
    /// Returns the query as the same keys would have typed it in each of the other layouts.
    public static func alternatives(_ query: String, layouts: [[Character: Int]]) -> [String] {
        guard layouts.count > 1 else { return [] }
        var out: [String] = []
        for (i, from) in layouts.enumerated() {
            for (j, to) in layouts.enumerated() where i != j {
                var back: [Int: Character] = [:]
                for (c, k) in to where back[k] == nil { back[k] = c }
                var changed = false, s = ""
                for c in query {
                    if let k = from[c], let d = back[k] { s.append(d); if d != c { changed = true } } else { s.append(c) }
                }
                if changed, !out.contains(s), s != query { out.append(s) }
            }
        }
        return out
    }
}

// MARK: Clean up (row 10.18)

public struct CleanUpCriteria: Equatable, Sendable {
    public var kind: Category?
    public var largerThanKB = 0
    public var shorterThan = 0
    public var olderThanDays = 0
    public var app: String?
    public var duplicates = false
    /// Pinned and saved items are left out unless this is on.
    public var includeKept = false
    public init() {}
    public var isEmpty: Bool { kind == nil && largerThanKB == 0 && shorterThan == 0 && olderThanDays == 0 && app == nil && !duplicates }
}

public enum CleanUp {
    /// Items meeting every chosen criterion (none chosen: none found), in the history's order.
    public static func find(_ items: [ClipItem], sizes: [Int64: Int], _ c: CleanUpCriteria, now: Date = Date()) -> [ClipItem] {
        guard !c.isEmpty else { return [] }
        let dupes = c.duplicates ? Set(duplicates(items).map(\.id)) : []
        return items.filter { item in
            if !c.includeKept && item.isKept { return false }
            if let k = c.kind, item.category != k { return false }
            if c.largerThanKB > 0, (sizes[item.id] ?? 0) <= c.largerThanKB * 1024 { return false }
            if c.shorterThan > 0 { guard let t = item.plainText, t.trimmingCharacters(in: .whitespacesAndNewlines).count < c.shorterThan else { return false } }
            if c.olderThanDays > 0, item.lastCopiedAt > now.addingTimeInterval(-Double(c.olderThanDays) * 86_400) { return false }
            if let a = c.app, item.application != a { return false }
            if c.duplicates, !dupes.contains(item.id) { return false }
            return true
        }
    }

    /// Older copies of the same text, ignoring case and spacing; the newest of each is kept out of the list.
    public static func duplicates(_ items: [ClipItem]) -> [ClipItem] {
        var groups: [String: [ClipItem]] = [:]
        for item in items {
            guard let t = item.plainText else { continue }
            let key = t.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard !key.isEmpty else { continue }
            groups[key, default: []].append(item)
        }
        return groups.values.filter { $0.count > 1 }.flatMap { g in
            g.sorted { $0.lastCopiedAt > $1.lastCopiedAt }.dropFirst()
        }
    }
}
