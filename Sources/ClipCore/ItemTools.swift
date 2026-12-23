import Foundation

// MARK: M17: item tools (rows 7.13, 8.17–8.20, 8.23). The parts that need no AppKit, so they can be tested.

/// Row 7.13: character, word and line counts of a text.
public struct TextStats: Equatable, Sendable {
    public var characters: Int
    public var words: Int
    public var lines: Int

    public init(characters: Int, words: Int, lines: Int) {
        self.characters = characters; self.words = words; self.lines = lines
    }

    /// Words are runs of characters between spaces or line breaks. A last line break doesn't start another line.
    public static func of(_ text: String) -> TextStats {
        guard !text.isEmpty else { return TextStats(characters: 0, words: 0, lines: 0) }
        var words = 0, breaks = 0, inWord = false
        var lastWasBreak = false
        for s in text.unicodeScalars {
            lastWasBreak = s == "\n"
            if lastWasBreak { breaks += 1 }
            if CharacterSet.whitespacesAndNewlines.contains(s) {
                inWord = false
            } else if !inWord {
                inWord = true; words += 1
            }
        }
        return TextStats(characters: text.count, words: words, lines: breaks + (lastWasBreak ? 0 : 1))
    }
}

/// Row 8.19: search engines for Search the Web. `%s` stands for the text.
public enum SearchEngine: String, CaseIterable, Codable, Sendable {
    case duckDuckGo, google, bing, ecosia, startpage, custom

    public var title: String {
        switch self {
        case .duckDuckGo: return "DuckDuckGo"
        case .google: return "Google"
        case .bing: return "Bing"
        case .ecosia: return "Ecosia"
        case .startpage: return "Startpage"
        case .custom: return "Other"
        }
    }

    public var template: String? {
        switch self {
        case .duckDuckGo: return "https://duckduckgo.com/?q=%s"
        case .google: return "https://www.google.com/search?q=%s"
        case .bing: return "https://www.bing.com/search?q=%s"
        case .ecosia: return "https://www.ecosia.org/search?q=%s"
        case .startpage: return "https://www.startpage.com/do/search?query=%s"
        case .custom: return nil
        }
    }
}

public enum WebSearch {
    /// The longest text sent; search engines cut longer queries anyway.
    public static let maxLength = 400

    /// A custom address must be a web address with `%s` in it.
    public static func isValidTemplate(_ t: String) -> Bool {
        let s = t.trimmingCharacters(in: .whitespaces).lowercased()
        return (s.hasPrefix("https://") || s.hasPrefix("http://")) && s.contains("%s")
    }

    /// The page that searches for the text, or nil when there's nothing to search for or the address is unusable.
    public static func url(for text: String, engine: SearchEngine, custom: String) -> URL? {
        let words = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        let query = String(words.prefix(maxLength))
        let template = engine.template ?? custom.trimmingCharacters(in: .whitespaces)
        guard isValidTemplate(template) else { return nil }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/;:@$,")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: template.replacingOccurrences(of: "%s", with: encoded))
    }
}

/// Row 8.18: how much a QR code can hold (medium error correction, the largest code).
public enum QRLimits {
    public static let maxBytes = 2331
    public static func fits(_ text: String) -> Bool { !text.isEmpty && text.utf8.count <= maxBytes }
}

// MARK: Comparing texts (row 8.20)

public struct DiffSegment: Equatable, Sendable {
    public var text: String
    public var changed: Bool
    public init(_ text: String, changed: Bool) { self.text = text; self.changed = changed }
}

public struct DiffRow: Equatable, Sendable {
    public enum Kind: String, Sendable { case same, changed, removed, added }
    public var kind: Kind
    /// Line numbers from 1; nil on the side that has no line here.
    public var leftNumber: Int?
    public var rightNumber: Int?
    public var left: [DiffSegment]
    public var right: [DiffSegment]

    public var leftText: String? { leftNumber == nil ? nil : left.map(\.text).joined() }
    public var rightText: String? { rightNumber == nil ? nil : right.map(\.text).joined() }
}

public struct TextDiff: Equatable, Sendable {
    public var rows: [DiffRow]
    /// The first row of each run of differences, for Next and Previous Difference.
    public var differences: [Int]
    public var changed: Int
    public var removed: Int
    public var added: Int
    public var isSame: Bool { differences.isEmpty }

    /// Above this many line pairs the middle is compared as one block, so a huge pair can't stall the app.
    public static let maxCells = 4_000_000

    public static func compare(_ a: String, _ b: String, ignoringSpaces: Bool = false) -> TextDiff {
        let left = lines(a), right = lines(b)
        let key: (String) -> String = ignoringSpaces
            ? { $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ") }
            : { $0 }
        let ops = script(left.map(key), right.map(key))
        var rows: [DiffRow] = []
        var i = 0, j = 0, k = 0
        while k < ops.count {
            if ops[k] == .same {
                rows.append(DiffRow(kind: .same, leftNumber: i + 1, rightNumber: j + 1,
                                    left: [DiffSegment(left[i], changed: false)], right: [DiffSegment(right[j], changed: false)]))
                i += 1; j += 1; k += 1
                continue
            }
            // A run of removals and additions: pair them up as changed lines, the rest stay removed or added.
            var gone: [Int] = [], new: [Int] = []
            while k < ops.count, ops[k] != .same {
                if ops[k] == .remove { gone.append(i); i += 1 } else { new.append(j); j += 1 }
                k += 1
            }
            for n in 0..<max(gone.count, new.count) {
                if n < gone.count, n < new.count {
                    let (l, r) = words(left[gone[n]], right[new[n]])
                    rows.append(DiffRow(kind: .changed, leftNumber: gone[n] + 1, rightNumber: new[n] + 1, left: l, right: r))
                } else if n < gone.count {
                    rows.append(DiffRow(kind: .removed, leftNumber: gone[n] + 1, rightNumber: nil,
                                        left: [DiffSegment(left[gone[n]], changed: true)], right: []))
                } else {
                    rows.append(DiffRow(kind: .added, leftNumber: nil, rightNumber: new[n] + 1,
                                        left: [], right: [DiffSegment(right[new[n]], changed: true)]))
                }
            }
        }
        var differences: [Int] = []
        for (n, r) in rows.enumerated() where r.kind != .same && (n == 0 || rows[n - 1].kind == .same) { differences.append(n) }
        return TextDiff(rows: rows, differences: differences,
                        changed: rows.filter { $0.kind == .changed }.count,
                        removed: rows.filter { $0.kind == .removed }.count,
                        added: rows.filter { $0.kind == .added }.count)
    }

    static func lines(_ s: String) -> [String] {
        guard !s.isEmpty else { return [] }
        var out = s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if out.last == "" { out.removeLast() }
        return out
    }

    enum Op { case same, remove, add }

    /// The shortest list of keeps, removals and additions turning `a` into `b` (longest common subsequence).
    static func script(_ a: [String], _ b: [String]) -> [Op] {
        // Common start and end first: most pairs differ only in the middle.
        var start = 0
        while start < a.count, start < b.count, a[start] == b[start] { start += 1 }
        var end = 0
        while end < a.count - start, end < b.count - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        let x = Array(a[start..<(a.count - end)]), y = Array(b[start..<(b.count - end)])
        var middle: [Op] = []
        if x.isEmpty || y.isEmpty || x.count * y.count > maxCells {
            middle = Array(repeating: .remove, count: x.count) + Array(repeating: .add, count: y.count)
        } else {
            middle = lcsScript(x, y)
        }
        return Array(repeating: .same, count: start) + middle + Array(repeating: .same, count: end)
    }

    static func lcsScript<T: Equatable>(_ x: [T], _ y: [T]) -> [Op] {
        let n = x.count, m = y.count
        // lengths[i][j]: common length of x[i...] and y[j...], kept as one flat array.
        var len = [Int32](repeating: 0, count: (n + 1) * (m + 1))
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                len[i * (m + 1) + j] = x[i] == y[j] ? len[(i + 1) * (m + 1) + j + 1] + 1
                    : max(len[(i + 1) * (m + 1) + j], len[i * (m + 1) + j + 1])
            }
        }
        var ops: [Op] = []
        var i = 0, j = 0
        while i < n, j < m {
            if x[i] == y[j] { ops.append(.same); i += 1; j += 1 }
            else if len[(i + 1) * (m + 1) + j] >= len[i * (m + 1) + j + 1] { ops.append(.remove); i += 1 }
            else { ops.append(.add); j += 1 }
        }
        ops += Array(repeating: .remove, count: n - i) + Array(repeating: .add, count: m - j)
        return ops
    }

    /// Splits a line into words, spaces and punctuation, so a changed line can show which words changed.
    static func tokens(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        var currentIsWord = false
        for c in s {
            let isWord = c.isLetter || c.isNumber || c == "_"
            if isWord, currentIsWord { current.append(c); continue }
            if !current.isEmpty { out.append(current) }
            current = String(c); currentIsWord = isWord
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    static func words(_ a: String, _ b: String) -> ([DiffSegment], [DiffSegment]) {
        let x = tokens(a), y = tokens(b)
        let ops = x.count * y.count > 250_000 ? Array(repeating: Op.remove, count: x.count) + Array(repeating: Op.add, count: y.count)
            : lcsScript(x, y)
        var l: [DiffSegment] = [], r: [DiffSegment] = []
        func add(_ list: inout [DiffSegment], _ t: String, _ changed: Bool) {
            if let last = list.last, last.changed == changed { list[list.count - 1].text += t } else { list.append(DiffSegment(t, changed: changed)) }
        }
        var i = 0, j = 0
        for op in ops {
            switch op {
            case .same: add(&l, x[i], false); add(&r, y[j], false); i += 1; j += 1
            case .remove: add(&l, x[i], true); i += 1
            case .add: add(&r, y[j], true); j += 1
            }
        }
        return (l, r)
    }
}

// MARK: Pictures (rows 8.17, 8.20, 8.23)

public struct PixelRect: Codable, Equatable, Sendable {
    public var x: Int, y: Int, width: Int, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) { self.x = x; self.y = y; self.width = width; self.height = height }

    /// The part of the rectangle inside a picture of that size; nil when nothing of it is inside.
    public func clamped(width w: Int, height h: Int) -> PixelRect? {
        let x0 = max(0, min(x, x + width)), y0 = max(0, min(y, y + height))
        let x1 = min(w, max(x, x + width)), y1 = min(h, max(y, y + height))
        guard x1 > x0, y1 > y0 else { return nil }
        return PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

/// One change made in Edit Picture. Steps are applied in order to the original, so Undo just drops the last one.
public enum PictureStep: Codable, Equatable, Sendable {
    /// Quarter turns clockwise (1 = right, 3 = left).
    case rotate(Int)
    case flipHorizontal, flipVertical, grayscale
    /// A rectangle of the picture as it is at that step, measured from the top left.
    case crop(PixelRect)
    case resize(width: Int, height: Int)

    /// The size of the picture after this step.
    public func size(from w: Int, _ h: Int) -> (Int, Int) {
        switch self {
        case .rotate(let q): return ((q % 4 + 4) % 4) % 2 == 1 ? (h, w) : (w, h)
        case .flipHorizontal, .flipVertical, .grayscale: return (w, h)
        case .crop(let r): return r.clamped(width: w, height: h).map { ($0.width, $0.height) } ?? (w, h)
        case .resize(let nw, let nh): return (max(1, nw), max(1, nh))
        }
    }
}

public enum PictureEdit {
    /// The longest side a picture made here may have.
    public static let maxSide = 16_384

    public static func size(of steps: [PictureStep], from w: Int, _ h: Int) -> (Int, Int) {
        steps.reduce((w, h)) { $1.size(from: $0.0, $0.1) }
    }

    /// Resize keeping the proportions: the other side, rounded, at least 1.
    public static func proportional(_ w: Int, _ h: Int, newWidth: Int) -> Int {
        guard w > 0 else { return h }
        return max(1, Int((Double(h) * Double(newWidth) / Double(w)).rounded()))
    }

    /// Two quarter-turns in a row merge into one step, and four make none, so Undo stays meaningful.
    public static func adding(_ step: PictureStep, to steps: [PictureStep]) -> [PictureStep] {
        var out = steps
        if case .rotate(let q) = step, case .rotate(let p)? = out.last {
            out.removeLast()
            let total = ((p + q) % 4 + 4) % 4
            if total != 0 { out.append(.rotate(total)) }
            return out
        }
        if step == .flipHorizontal, out.last == .flipHorizontal { out.removeLast(); return out }
        if step == .flipVertical, out.last == .flipVertical { out.removeLast(); return out }
        if step == .grayscale, out.contains(.grayscale) { return out }
        out.append(step)
        return out
    }
}

/// Row 8.17: where each picture goes when several are joined, side by side or stacked, centred across.
public enum PictureJoin {
    public struct Layout: Equatable, Sendable {
        public var width: Int
        public var height: Int
        public var frames: [PixelRect]
    }

    public static func layout(_ sizes: [(Int, Int)], stacked: Bool, gap: Int = 0) -> Layout? {
        guard sizes.count >= 2 else { return nil }
        let gaps = gap * (sizes.count - 1)
        let width = stacked ? sizes.map(\.0).max()! : sizes.map(\.0).reduce(0, +) + gaps
        let height = stacked ? sizes.map(\.1).reduce(0, +) + gaps : sizes.map(\.1).max()!
        guard width <= PictureEdit.maxSide, height <= PictureEdit.maxSide else { return nil }
        var frames: [PixelRect] = []
        var along = 0
        for (w, h) in sizes {
            if stacked {
                frames.append(PixelRect(x: (width - w) / 2, y: along, width: w, height: h)); along += h + gap
            } else {
                frames.append(PixelRect(x: along, y: (height - h) / 2, width: w, height: h)); along += w + gap
            }
        }
        return Layout(width: width, height: height, frames: frames)
    }
}

/// Row 8.20: two pictures compared pixel by pixel (RGBA, 8 bits each, same size).
public enum PixelDiff {
    public struct Result: Equatable, Sendable {
        public var differing: Int
        public var total: Int
        /// One flag per pixel, row by row from the top.
        public var mask: [Bool]
        public var share: Double { total == 0 ? 0 : Double(differing) / Double(total) }
    }

    /// A pixel differs when any channel differs by more than `tolerance` (0–255).
    public static func compare(_ a: [UInt8], _ b: [UInt8], width: Int, height: Int, tolerance: Int = 8) -> Result? {
        let n = width * height
        guard n > 0, a.count >= n * 4, b.count >= n * 4 else { return nil }
        var mask = [Bool](repeating: false, count: n)
        var differing = 0
        for p in 0..<n {
            let o = p * 4
            var differs = false
            for c in 0..<4 where abs(Int(a[o + c]) - Int(b[o + c])) > tolerance { differs = true; break }
            if differs { mask[p] = true; differing += 1 }
        }
        return Result(differing: differing, total: n, mask: mask)
    }
}
