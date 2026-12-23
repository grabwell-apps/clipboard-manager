import Foundation

/// How an item's text is shown on one row of the popup.
public enum RowText {
    /// The row's text: at most `limit` characters (UTF-16), with line breaks and tabs either shown as symbols
    /// (⏎ ⇥, and · for spaces at the start or end) or turned into plain spaces. Every replacement is one character
    /// for one, so search highlight ranges stay valid.
    public static func make(_ title: String, specialSymbols: Bool, limit: Int = 300) -> String {
        let ns = title as NSString
        let cut = ns.length > limit ? ns.substring(to: limit) : title
        var units = Array(cut.utf16)
        let newline = specialSymbols ? Array("⏎".utf16)[0] : 0x20
        let tab = specialSymbols ? Array("⇥".utf16)[0] : 0x20
        for i in units.indices {
            switch units[i] {
            case 0x0A, 0x0D, 0x2028, 0x2029: units[i] = newline
            case 0x09: units[i] = tab
            default: break
            }
        }
        if specialSymbols {
            let dot = Array("·".utf16)[0]
            var i = 0
            while i < units.count, units[i] == 0x20 { units[i] = dot; i += 1 }
            // Trailing spaces only when the whole text fit (otherwise the cut made them up).
            if ns.length <= limit {
                var j = units.count - 1
                while j >= i, j >= 0, units[j] == 0x20 { units[j] = dot; j -= 1 }
            }
        }
        return String(utf16CodeUnits: units, count: units.count)
    }
}

/// Colour codes shown with a swatch: #RGB, #RRGGBB, #RRGGBBAA and rgb()/rgba() with 0–255 values. The # is
/// required, so plain numbers such as 202612 get no swatch.
public enum ColorCode {
    public struct RGBA: Equatable, Sendable {
        public var r, g, b, a: Double
        public init(r: Double, g: Double, b: Double, a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }
    }

    public static func parse(_ text: String) -> RGBA? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count <= 32 else { return nil }
        if let m = s.range(of: #"^#([0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3})$"#, options: .regularExpression), m == s.startIndex..<s.endIndex {
            var hex = String(s.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard let v = UInt64(hex, radix: 16) else { return nil }
            if hex.count == 8 {
                return RGBA(r: Double((v >> 24) & 0xFF) / 255, g: Double((v >> 16) & 0xFF) / 255,
                            b: Double((v >> 8) & 0xFF) / 255, a: Double(v & 0xFF) / 255)
            }
            return RGBA(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255, a: 1)
        }
        let lower = s.lowercased()
        if lower.hasPrefix("hsl") { return parseHSL(lower) }
        guard lower.hasPrefix("rgb"), let open = lower.firstIndex(of: "("), lower.hasSuffix(")") else { return nil }
        let inner = lower[lower.index(after: open)..<lower.index(before: lower.endIndex)]
        let parts = inner.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3 || parts.count == 4 else { return nil }
        let nums = parts.prefix(3).compactMap(Double.init)
        guard nums.count == 3, nums.allSatisfy({ (0...255).contains($0) }) else { return nil }
        var a = 1.0
        if parts.count == 4 {
            let p = parts[3]
            if p.hasSuffix("%"), let v = Double(p.dropLast()) { a = v / 100 } else if let v = Double(p) { a = v } else { return nil }
            guard (0...1).contains(a) else { return nil }
        }
        return RGBA(r: nums[0] / 255, g: nums[1] / 255, b: nums[2] / 255, a: a)
    }
}
