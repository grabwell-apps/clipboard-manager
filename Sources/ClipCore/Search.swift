import Foundation

/// One search result: the item and the character ranges (UTF-16, for highlighting) that matched.
public struct SearchResult: Sendable {
    public var item: ClipItem
    public var ranges: [NSRange]
    public init(item: ClipItem, ranges: [NSRange]) { self.item = item; self.ranges = ranges }
}

/// Searches item titles (custom title if set, otherwise the text, file names or text read from an image).
public enum Search {
    /// Only the start of very long items is searched, so typing stays instant with huge clips.
    static let searchedLength = 20_000

    public static func run(_ query: String, in items: [ClipItem], mode: SearchMode) -> [SearchResult] {
        guard !query.isEmpty else { return items.map { SearchResult(item: $0, ranges: []) } }
        if mode != .regexp, QuerySyntax.uses(query) {
            let q = QuerySyntax.parse(query)
            return items.compactMap { item in q.matches(haystack(item)).map { SearchResult(item: item, ranges: $0) } }
        }
        switch mode {
        case .exact: return exact(query, items)
        case .regexp: return regexp(query, items)
        case .fuzzy: return fuzzy(query, items)
        case .mixed:
            for f in [exact, regexp, fuzzy] { let r = f(query, items); if !r.isEmpty { return r } }
            return []
        }
    }

    /// What is searched: the shown title first (so highlight ranges match the row), then the text behind a name,
    /// the note, tags, link title and text read from a picture.
    public static func haystack(_ item: ClipItem) -> NSString {
        // A masked secret is found only by its kind and its first characters, never by the rest.
        if let s = item.secret {
            return [item.displayTitle, SecretDetector.allKindNames[s] ?? s, String(item.title.prefix(10)), item.note ?? "", item.tags.joined(separator: " ")]
                .joined(separator: "\n") as NSString
        }
        var parts = [item.displayTitle]
        if item.displayTitle != item.title, !item.title.isEmpty { parts.append(item.title) }
        if let n = item.note, !n.isEmpty { parts.append(n) }
        if !item.tags.isEmpty { parts.append(item.tags.joined(separator: " ")) }
        if let l = item.linkTitle, !l.isEmpty { parts.append(l) }
        if let s = item.summary, !s.isEmpty { parts.append(s) }
        if let t = item.imageText, !t.isEmpty, item.displayTitle != t { parts.append(t) }
        if let w = item.windowTitle, !w.isEmpty { parts.append(w) }
        if let u = item.sourceURL, !u.isEmpty { parts.append(u) }
        let s = parts.joined(separator: "\n") as NSString
        return s.length > searchedLength ? s.substring(to: searchedLength) as NSString : s
    }

    /// The typed text anywhere in the title, ignoring case and accents; keeps the list order.
    static func exact(_ query: String, _ items: [ClipItem]) -> [SearchResult] {
        items.compactMap { item in
            let h = haystack(item)
            var ranges: [NSRange] = []
            var from = 0
            while from < h.length {
                let r = h.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                range: NSRange(location: from, length: h.length - from))
                if r.location == NSNotFound { break }
                ranges.append(r); from = r.location + max(r.length, 1)
                if ranges.count > 50 { break }
            }
            return ranges.isEmpty ? nil : SearchResult(item: item, ranges: ranges)
        }
    }

    /// A regular expression (case-sensitive, as typed); an invalid one finds nothing.
    static func regexp(_ query: String, _ items: [ClipItem]) -> [SearchResult] {
        guard let re = try? NSRegularExpression(pattern: query) else { return [] }
        return items.compactMap { item in
            let h = haystack(item) as String
            let ranges = re.matches(in: h, range: NSRange(location: 0, length: (h as NSString).length))
                .prefix(50).map(\.range).filter { $0.length > 0 }
            return ranges.isEmpty ? nil : SearchResult(item: item, ranges: Array(ranges))
        }
    }

    /// Tolerates typos: finds the place in the title closest to the query (fewest letters changed, added or
    /// left out), allowing about one mistake per four letters. Best matches first.
    static func fuzzy(_ query: String, _ items: [ClipItem]) -> [SearchResult] {
        let q = Array(fold(query).utf16)
        let allowed = q.count <= 3 ? 0 : max(1, q.count / 4)
        var scored: [(Int, Int, SearchResult)] = []
        for (index, item) in items.enumerated() {
            let h = haystack(item)
            let t = Array(fold(h as String).utf16)
            guard t.count == h.length, let (distance, end) = closest(q, in: t), distance <= allowed else { continue }
            let start = max(0, end - q.count + 1)
            scored.append((distance, index, SearchResult(item: item, ranges: [NSRange(location: start, length: end - start + 1)])))
        }
        return scored.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// Smallest edit distance between `q` and any stretch of `t` (a swap of two neighbouring letters counts as one
    /// mistake), and where that stretch ends.
    static func closest(_ q: [UInt16], in t: [UInt16]) -> (Int, Int)? {
        guard !q.isEmpty, !t.isEmpty else { return nil }
        var before = Array(repeating: 0, count: q.count + 1)
        var prev = Array(0...q.count), cur = Array(repeating: 0, count: q.count + 1)
        var best = (Int.max, 0)
        for j in 0..<t.count {
            cur[0] = 0
            for i in 1...q.count {
                let cost = q[i - 1] == t[j] ? 0 : 1
                cur[i] = min(prev[i - 1] + cost, prev[i] + 1, cur[i - 1] + 1)
                if i > 1, j > 0, q[i - 1] == t[j - 1], q[i - 2] == t[j] { cur[i] = min(cur[i], before[i - 2] + 1) }
            }
            if cur[q.count] < best.0 { best = (cur[q.count], j) }
            if best.0 == 0 { break }
            (before, prev, cur) = (prev, cur, before)
        }
        return best
    }
}
