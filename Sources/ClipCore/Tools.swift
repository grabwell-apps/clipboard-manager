import Foundation

/// Text transforms offered before pasting (M5). Each returns nil when it doesn't apply (e.g. text that isn't JSON).
public enum TextTransform: String, CaseIterable, Identifiable, Sendable {
    case upper, lower, title, sentence, trim, joinLines, stripHTML, urlEncode, urlDecode, formatJSON, compactJSON, removeTracking
    // M14 (row 8.14): case styles, lines, encodings, extracting, colours.
    case invertCase, camel, pascal, snake, kebab, constant, slug, ascii, straightQuotes
    case sortLines, sortLinesDescending, reverseLines, dedupeLines, removeEmptyLines, numberLines, quoteLines, joinWithCommas
    case base64Encode, base64Decode, htmlEscape, htmlUnescape
    case extractLinks, extractEmails, extractNumbers, sumNumbers, windowsPath
    case colorHex, colorRGB, colorHSL

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .upper: return "UPPERCASE"
        case .lower: return "lowercase"
        case .title: return "Title Case"
        case .sentence: return "Sentence case"
        case .trim: return "Trim Whitespace"
        case .joinLines: return "Remove Line Breaks"
        case .stripHTML: return "Strip HTML"
        case .urlEncode: return "URL Encode"
        case .urlDecode: return "URL Decode"
        case .formatJSON: return "Format JSON"
        case .compactJSON: return "Compact JSON"
        case .removeTracking: return "Remove Tracking from Links"
        default: return MoreTransforms.titles[self] ?? rawValue
        }
    }

    public func apply(_ text: String) -> String? {
        switch self {
        case .upper: return text.uppercased()
        case .lower: return text.lowercased()
        case .title: return Self.titleCase(text)
        case .sentence: return Self.sentenceCase(text)
        case .trim:
            // Trims each line and the whole text, and squeezes runs of spaces and tabs inside lines.
            let lines = text.components(separatedBy: .newlines).map {
                $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
            }
            return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        case .joinLines:
            return text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: " ")
        case .stripHTML: return Self.stripHTML(text)
        case .urlEncode:
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            return text.addingPercentEncoding(withAllowedCharacters: allowed)
        case .urlDecode: return text.removingPercentEncoding.map { $0.replacingOccurrences(of: "+", with: " ") }
        case .formatJSON, .compactJSON:
            guard let data = text.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
            let opts: JSONSerialization.WritingOptions = self == .formatJSON ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
                                                                              : [.withoutEscapingSlashes, .fragmentsAllowed]
            return (try? JSONSerialization.data(withJSONObject: obj, options: opts)).flatMap { String(data: $0, encoding: .utf8) }
        case .removeTracking:
            let out = Tracking.cleanLinks(in: text)
            return out == text ? nil : out
        default: return MoreTransforms.apply(self, text)
        }
    }

    /// The transforms that change this text (for showing only useful ones first).
    public static func useful(for text: String) -> [TextTransform] {
        allCases.filter { t in t.apply(text).map { $0 != text } ?? false }
    }

    static let smallWords: Set<String> = ["a", "an", "and", "as", "at", "but", "by", "for", "in", "nor", "of", "on", "or", "the", "to", "up", "via", "vs"]

    static func titleCase(_ text: String) -> String {
        var out = ""
        var wordIndex = 0
        var lineStart = true
        for token in text.split(separator: " ", omittingEmptySubsequences: false) {
            let s = String(token)
            if !out.isEmpty { out += " " }
            let lower = s.lowercased()
            let keepSmall = !lineStart && wordIndex > 0 && smallWords.contains(lower)
            out += keepSmall ? lower : lower.prefix(1).uppercased() + lower.dropFirst()
            if !s.isEmpty { wordIndex += 1; lineStart = s.hasSuffix("\n") || s.hasSuffix(":") }
        }
        return out
    }

    static func sentenceCase(_ text: String) -> String {
        var out = ""
        var capitalizeNext = true
        for ch in text.lowercased() {
            if capitalizeNext, ch.isLetter { out += String(ch).uppercased(); capitalizeNext = false; continue }
            out.append(ch)
            if ".!?\n".contains(ch) { capitalizeNext = true }
        }
        // "i" on its own is always a capital in English.
        return out.replacingOccurrences(of: #"(?<![\p{L}])i(?![\p{L}])"#, with: "I", options: .regularExpression)
    }

    static func stripHTML(_ text: String) -> String {
        var s = text.replacingOccurrences(of: #"(?is)<(script|style)\b.*?</\1>"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)<br\s*/?>|</p>|</div>|</li>|</h[1-6]>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Removes tracking parameters (utm_…, fbclid, gclid and similar) from web links.
public enum Tracking {
    static let exact: Set<String> = ["fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "li_fat_id",
                                     "mc_cid", "mc_eid", "igshid", "si", "_hsenc", "_hsmi", "mkt_tok", "oly_anon_id", "oly_enc_id",
                                     "vero_id", "rb_clickid", "s_cid", "ref_src", "spm", "scm", "_ga", "_gl", "trk", "trkCampaign"]
    static let prefixes = ["utm_", "pk_", "hsa_", "ga_"]

    public static func isTracking(_ name: String) -> Bool {
        let n = name.lowercased()
        return exact.contains(where: { $0.lowercased() == n }) || prefixes.contains { n.hasPrefix($0) }
    }

    /// One link without its tracking parameters (nil when it isn't an http(s) link).
    public static func clean(_ link: String) -> String? {
        guard var c = URLComponents(string: link), let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        guard let items = c.queryItems, !items.isEmpty else { return link }
        let kept = items.filter { !isTracking($0.name) }
        if kept.count == items.count { return link }
        c.queryItems = kept.isEmpty ? nil : kept
        return c.string
    }

    /// Every http(s) link in a text, cleaned in place.
    public static func cleanLinks(in text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #"https?://[^\s<>"']+"#) else { return text }
        let ns = text as NSString
        var out = text
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let link = ns.substring(with: m.range)
            if let cleaned = clean(link), cleaned != link, let r = Range(m.range, in: out) { out.replaceSubrange(r, with: cleaned) }
        }
        return out
    }
}

/// Word split: a text broken into pieces the user can pick from and copy joined.
public enum WordSplit {
    /// Words and numbers, keeping inner dots, @, hyphens and slashes (so emails, links and dates stay whole).
    public static func pieces(_ text: String, limit: Int = 400) -> [String] {
        let cut = String(text.prefix(20_000))
        var out: [String] = []
        for raw in cut.components(separatedBy: .whitespacesAndNewlines) where !raw.isEmpty {
            // Surrounding punctuation and a sentence-ending dot come off, repeatedly ("(today)." → "today").
            let edges = CharacterSet(charactersIn: ",;:!?()[]{}\"'“”‘’«»<>").union(.whitespaces)
            var piece = raw
            while true {
                var next = piece.trimmingCharacters(in: edges)
                while next.hasSuffix(".") { next.removeLast() }
                if next == piece { break }
                piece = next
            }
            if !piece.isEmpty { out.append(piece) }
            if out.count >= limit { break }
        }
        return out
    }

    public static func joined(_ pieces: [String], separator: String = " ") -> String { pieces.joined(separator: separator) }
}

/// Things found in a text (or in a picture's text) that can be copied or acted on by themselves.
public struct Chip: Hashable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case link, email, phone, address, date, amount, tracking, flight
        public var title: String {
            switch self {
            case .link: return "Link"
            case .email: return "Email"
            case .phone: return "Phone"
            case .address: return "Address"
            case .date: return "Date"
            case .amount: return "Amount"
            case .tracking: return "Tracking number"
            case .flight: return "Flight"
            }
        }
        public var symbol: String {
            switch self {
            case .link: return "link"
            case .email: return "envelope"
            case .phone: return "phone"
            case .address: return "map"
            case .date: return "calendar"
            case .amount: return "banknote"
            case .tracking: return "shippingbox"
            case .flight: return "airplane"
            }
        }
    }
    public var kind: Kind
    public var text: String
    public init(kind: Kind, text: String) { self.kind = kind; self.text = text }
}

public enum Chips {
    static let patterns: [(Chip.Kind, String)] = [
        (.amount, #"(?:[$€£¥₹]\s?\d[\d,]*(?:\.\d{1,2})?|\b\d[\d,]*(?:\.\d{1,2})?\s?(?:USD|EUR|GBP|JPY|INR|CAD|AUD|CHF|PKR)\b)"#),
        // UPS (1Z…), USPS (20–22 digits, or two letters, nine digits, US), FedEx (12 or 15 digits) and DHL (10 digits).
        (.tracking, #"\b(?:1Z[0-9A-Z]{16}|9[2-5]\d{18,20}|[A-Z]{2}\d{9}US|\d{12}|\d{15})\b"#),
        (.flight, #"\b(?:[A-Z]{2}|[A-Z]\d|\d[A-Z])\s?\d{2,4}\b(?=[^\d]|$)"#),
    ]

    /// Up to 30 chips, in reading order, without repeats.
    public static func find(in text: String) -> [Chip] {
        let s = String(text.prefix(20_000))
        let ns = s as NSString
        let all = NSRange(location: 0, length: ns.length)
        var found: [(NSRange, Chip)] = []
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber, .address, .date]
        if let dd = try? NSDataDetector(types: types.rawValue) {
            for m in dd.matches(in: s, range: all) {
                let t = ns.substring(with: m.range).trimmingCharacters(in: .whitespacesAndNewlines)
                switch m.resultType {
                case .link:
                    if m.url?.scheme == "mailto" { found.append((m.range, Chip(kind: .email, text: t.replacingOccurrences(of: "mailto:", with: "")))) }
                    else { found.append((m.range, Chip(kind: .link, text: t))) }
                case .phoneNumber: found.append((m.range, Chip(kind: .phone, text: t)))
                case .address: found.append((m.range, Chip(kind: .address, text: t.replacingOccurrences(of: "\n", with: ", "))))
                case .date: if t.count >= 6 { found.append((m.range, Chip(kind: .date, text: t))) }
                default: break
                }
            }
        }
        for (kind, pattern) in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            for m in re.matches(in: s, range: all) where !found.contains(where: { NSIntersectionRange($0.0, m.range).length > 0 }) {
                let t = ns.substring(with: m.range)
                if kind == .flight, !looksLikeFlight(t) { continue }
                found.append((m.range, Chip(kind: kind, text: t)))
            }
        }
        var seen = Set<Chip>()
        return found.sorted { $0.0.location < $1.0.location }.map(\.1).filter { seen.insert($0).inserted }.prefix(30).map { $0 }
    }

    /// A flight number needs letters and a 2–4 digit number, and isn't an ordinary word like "AM 10".
    static func looksLikeFlight(_ t: String) -> Bool {
        let code = t.prefix(2).uppercased()
        return !["AM", "PM", "NO", "ID", "OK", "TV", "PC", "US", "UK", "EU", "MP", "CD", "DJ"].contains(code)
    }
}

/// Tab-separated text (e.g. copied from a spreadsheet or read from a picture's table).
public enum Table {
    /// The rows and cells when every non-empty line has the same number of tabs (at least one), else nil.
    public static func cells(_ text: String) -> [[String]]? {
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2 else { return nil }
        let rows = lines.map { $0.components(separatedBy: "\t") }
        guard let n = rows.first?.count, n >= 2, rows.allSatisfy({ $0.count == n }) else { return nil }
        return rows.map { $0.map { $0.trimmingCharacters(in: .whitespaces) } }
    }

    /// A Markdown table (first row as the header).
    public static func markdown(_ rows: [[String]]) -> String {
        guard let head = rows.first else { return "" }
        func line(_ cells: [String]) -> String { "| " + cells.map { $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |" }
        return ([line(head), "|" + String(repeating: " --- |", count: head.count)] + rows.dropFirst().map(line)).joined(separator: "\n")
    }
}

/// The link used by a smart action for each kind of item.
public enum SmartLink {
    public enum MapsApp: String, Codable, CaseIterable, Sendable { case apple, google }

    public static func phone(_ number: String, facetime: Bool = false, message: Bool = false) -> URL? {
        let digits = number.filter { $0.isNumber || $0 == "+" }
        guard digits.count >= 3 else { return nil }
        return URL(string: (message ? "sms:" : facetime ? "facetime:" : "tel:") + digits)
    }

    public static func mail(_ address: String) -> URL? {
        URL(string: "mailto:" + address.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func map(_ address: String, app: MapsApp) -> URL? {
        let q = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        switch app {
        case .apple: return URL(string: "https://maps.apple.com/?q=" + q)
        case .google: return URL(string: "https://www.google.com/maps/search/?api=1&query=" + q)
        }
    }

    public static func web(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(" "), let u = URL(string: t.hasPrefix("www.") ? "https://" + t : t), u.scheme != nil else { return nil }
        return u
    }
}
