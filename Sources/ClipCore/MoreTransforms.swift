import Foundation

/// The text tools added in M14 (row 8.14).
enum MoreTransforms {
    static let titles: [TextTransform: String] = [
        .invertCase: "iNVERT cASE", .camel: "camelCase", .pascal: "PascalCase", .snake: "snake_case", .kebab: "kebab-case",
        .constant: "CONSTANT_CASE", .slug: "Slug for a Web Address", .ascii: "ASCII Only", .straightQuotes: "Straight Quotes",
        .sortLines: "Sort Lines A–Z", .sortLinesDescending: "Sort Lines Z–A", .reverseLines: "Reverse Line Order",
        .dedupeLines: "Remove Duplicate Lines", .removeEmptyLines: "Remove Empty Lines", .numberLines: "Number the Lines",
        .quoteLines: "Quote Each Line", .joinWithCommas: "Join Lines with Commas",
        .base64Encode: "Base64 Encode", .base64Decode: "Base64 Decode", .htmlEscape: "HTML Escape", .htmlUnescape: "HTML Unescape",
        .extractLinks: "Extract Links", .extractEmails: "Extract Email Addresses", .extractNumbers: "Extract Numbers",
        .sumNumbers: "Add Up the Numbers", .windowsPath: "Windows Path to Mac Path",
        .colorHex: "Colour as Hex", .colorRGB: "Colour as rgb()", .colorHSL: "Colour as hsl()",
    ]

    static func apply(_ t: TextTransform, _ text: String) -> String? {
        switch t {
        case .invertCase:
            return String(text.map { c in c.isUppercase ? Character(c.lowercased()) : c.isLowercase ? Character(c.uppercased()) : c })
        case .camel, .pascal, .snake, .kebab, .constant, .slug:
            return lineWise(text) { line in
                let w = words(line)
                guard !w.isEmpty else { return line }
                switch t {
                case .camel: return w[0].lowercased() + w.dropFirst().map { $0.lowercased().capitalizedFirst }.joined()
                case .pascal: return w.map { $0.lowercased().capitalizedFirst }.joined()
                case .snake: return w.map { $0.lowercased() }.joined(separator: "_")
                case .constant: return w.map { $0.uppercased() }.joined(separator: "_")
                case .kebab: return w.map { $0.lowercased() }.joined(separator: "-")
                default: return words(ascii(line)).map { $0.lowercased() }.joined(separator: "-")
                }
            }
        case .ascii: return ascii(text)
        case .straightQuotes:
            var s = text
            for (a, b) in [("\u{2018}", "'"), ("\u{2019}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2032}", "'"), ("\u{2033}", "\"")] {
                s = s.replacingOccurrences(of: a, with: b)
            }
            return s
        case .sortLines: return lines(text).sorted { $0.localizedStandardCompare($1) == .orderedAscending }.joined(separator: "\n")
        case .sortLinesDescending: return lines(text).sorted { $0.localizedStandardCompare($1) == .orderedDescending }.joined(separator: "\n")
        case .reverseLines: return lines(text).reversed().joined(separator: "\n")
        case .dedupeLines:
            var seen = Set<String>()
            return lines(text).filter { seen.insert($0).inserted }.joined(separator: "\n")
        case .removeEmptyLines: return lines(text).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n")
        case .numberLines: return lines(text).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        case .quoteLines: return lines(text).map { "\"" + $0.replacingOccurrences(of: "\"", with: "\\\"") + "\"" }.joined(separator: "\n")
        case .joinWithCommas:
            return lines(text).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
        case .base64Encode: return Data(text.utf8).base64EncodedString()
        case .base64Decode:
            let clean = text.filter { !$0.isWhitespace }
            let padded = clean + String(repeating: "=", count: (4 - clean.count % 4) % 4)
            return Data(base64Encoded: padded).flatMap { String(data: $0, encoding: .utf8) }
        case .htmlEscape:
            return text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;")
        case .htmlUnescape:
            var s = text
            for (k, v) in ["&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " "] { s = s.replacingOccurrences(of: k, with: v) }
            s = s.replacingOccurrences(of: "&amp;", with: "&")
            return s
        case .extractLinks, .extractEmails:
            guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
            let found = d.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url).filter {
                t == .extractEmails ? $0.scheme == "mailto" : $0.scheme != "mailto"
            }.map { t == .extractEmails ? String($0.absoluteString.dropFirst("mailto:".count)) : $0.absoluteString }
            return found.isEmpty ? nil : unique(found).joined(separator: "\n")
        case .extractNumbers:
            let n = numbers(text)
            return n.isEmpty ? nil : n.map(\.text).joined(separator: "\n")
        case .sumNumbers:
            let n = numbers(text)
            guard n.count >= 2 else { return nil }
            let sum = n.reduce(Decimal(0)) { $0 + $1.value }
            return NSDecimalNumber(decimal: sum).stringValue
        case .windowsPath:
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.contains("\\") else { return nil }
            var s = t.replacingOccurrences(of: "\\", with: "/")
            if let r = s.range(of: #"^[A-Za-z]:/"#, options: .regularExpression) { s.replaceSubrange(r, with: "/") }
            return s
        case .colorHex, .colorRGB, .colorHSL:
            guard let c = ColorCode.parse(text) else { return nil }
            return ColorCode.format(c, t == .colorHex ? .hex : t == .colorRGB ? .rgb : .hsl)
        default: return nil
        }
    }

    static func lines(_ t: String) -> [String] { t.components(separatedBy: .newlines) }

    static func lineWise(_ t: String, _ f: (String) -> String) -> String { lines(t).map(f).joined(separator: "\n") }

    /// Words of an identifier or a phrase: split at spaces, punctuation and lower→upper changes.
    static func words(_ s: String) -> [String] {
        var out: [String] = [], cur = ""
        var prev: Character?
        for c in s {
            if c.isLetter || c.isNumber {
                if let p = prev, p.isLowercase || p.isNumber, c.isUppercase, !cur.isEmpty { out.append(cur); cur = "" }
                cur.append(c)
            } else if !cur.isEmpty { out.append(cur); cur = "" }
            prev = c
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    static func ascii(_ s: String) -> String {
        (s.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? s).filter(\.isASCII)
    }

    static func unique(_ a: [String]) -> [String] { var seen = Set<String>(); return a.filter { seen.insert($0).inserted } }

    /// Numbers written in the text (1,234.5 and -3 included).
    static func numbers(_ s: String) -> [(text: String, value: Decimal)] {
        guard let re = try? NSRegularExpression(pattern: #"(?<![\w.])-?\d{1,3}(?:,\d{3})+(?:\.\d+)?(?![\w])|(?<![\w.])-?\d+(?:\.\d+)?(?![\w])"#) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { m in
            let t = (s as NSString).substring(with: m.range)
            return Decimal(string: t.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")).map { (t, $0) }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

extension ColorCode {
    public enum Style: Sendable { case hex, rgb, hsl }

    public static func format(_ c: RGBA, _ style: Style) -> String {
        let r = Int((c.r * 255).rounded()), g = Int((c.g * 255).rounded()), b = Int((c.b * 255).rounded())
        let alpha = c.a < 1 ? (c.a * 100).rounded() / 100 : nil
        switch style {
        case .hex:
            let a = alpha.map { String(format: "%02X", Int(($0 * 255).rounded())) } ?? ""
            return String(format: "#%02X%02X%02X", r, g, b) + a
        case .rgb:
            return alpha.map { "rgba(\(r), \(g), \(b), \(trim($0)))" } ?? "rgb(\(r), \(g), \(b))"
        case .hsl:
            let (h, s, l) = hsl(c)
            return alpha.map { "hsla(\(h), \(s)%, \(l)%, \(trim($0)))" } ?? "hsl(\(h), \(s)%, \(l)%)"
        }
    }

    static func trim(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(d) }

    static func hsl(_ c: RGBA) -> (Int, Int, Int) {
        let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b), l = (mx + mn) / 2
        guard mx != mn else { return (0, 0, Int((l * 100).rounded())) }
        let d = mx - mn
        let s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        var h: Double
        if mx == c.r { h = (c.g - c.b) / d + (c.g < c.b ? 6 : 0) } else if mx == c.g { h = (c.b - c.r) / d + 2 } else { h = (c.r - c.g) / d + 4 }
        h *= 60
        return (Int(h.rounded()) % 360, Int((s * 100).rounded()), Int((l * 100).rounded()))
    }

    /// hsl(210, 50%, 40%) and hsla(…, 0.5), as CSS writes them.
    static func parseHSL(_ lower: String) -> RGBA? {
        guard lower.hasPrefix("hsl"), let open = lower.firstIndex(of: "("), lower.hasSuffix(")") else { return nil }
        let inner = lower[lower.index(after: open)..<lower.index(before: lower.endIndex)]
        let parts = inner.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3 || parts.count == 4 else { return nil }
        guard let h = Double(parts[0].replacingOccurrences(of: "deg", with: "")),
              parts[1].hasSuffix("%"), parts[2].hasSuffix("%"),
              let s = Double(parts[1].dropLast()), let l = Double(parts[2].dropLast()),
              (0...100).contains(s), (0...100).contains(l) else { return nil }
        var a = 1.0
        if parts.count == 4 {
            let p = parts[3]
            if p.hasSuffix("%"), let v = Double(p.dropLast()) { a = v / 100 } else if let v = Double(p) { a = v } else { return nil }
            guard (0...1).contains(a) else { return nil }
        }
        let S = s / 100, L = l / 100
        let C = (1 - abs(2 * L - 1)) * S
        let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let X = C * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1))
        let (r1, g1, b1): (Double, Double, Double)
        switch hh {
        case ..<1: (r1, g1, b1) = (C, X, 0)
        case ..<2: (r1, g1, b1) = (X, C, 0)
        case ..<3: (r1, g1, b1) = (0, C, X)
        case ..<4: (r1, g1, b1) = (0, X, C)
        case ..<5: (r1, g1, b1) = (X, 0, C)
        default: (r1, g1, b1) = (C, 0, X)
        }
        let m = L - C / 2
        return RGBA(r: r1 + m, g: g1 + m, b: b1 + m, a: a)
    }

    /// Row 8.24: the text is a colour and nothing else ("#123" alone counts only with a letter, as issue numbers look the same).
    public static func isColorItem(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard parse(t) != nil else { return false }
        if t.hasPrefix("#"), t.count <= 5, t.dropFirst().allSatisfy(\.isNumber) { return false }
        return true
    }
}
