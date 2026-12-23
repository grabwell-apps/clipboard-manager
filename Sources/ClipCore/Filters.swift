import Foundation

// M14: filters (chains of text steps), splitting one copy into several, and the stored formats of an item.

/// One step of a filter (row 8.13).
public enum FilterStep: Codable, Hashable, Sendable {
    case transform(String)
    case replace(find: String, with: String, regex: Bool)
    /// Keeps only what the pattern finds, one match per line; `template` may use $0, $1 …
    case extract(pattern: String, template: String)
    case prefix(String)
    case suffix(String)
    /// Puts text before and after every line.
    case wrapLines(before: String, after: String)
    /// Keeps lines that contain (or, with `keep` off, don't contain) the text.
    case keepLines(containing: String, keep: Bool)

    public var title: String {
        switch self {
        case .transform: return "Text tool"
        case .replace: return "Replace"
        case .extract: return "Keep only matches"
        case .prefix: return "Add before"
        case .suffix: return "Add after"
        case .wrapLines: return "Wrap each line"
        case .keepLines: return "Keep lines"
        }
    }

    /// The step's result, or nil when the step can't run (a pattern that isn't valid, a tool with no result).
    public func apply(_ text: String) -> String? {
        switch self {
        case .transform(let raw):
            guard let t = TextTransform(rawValue: raw) else { return nil }
            return t.apply(text)
        case .replace(let find, let with, let regex):
            guard !find.isEmpty else { return text }
            if regex {
                guard let re = try? NSRegularExpression(pattern: find) else { return nil }
                return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: with)
            }
            return text.replacingOccurrences(of: find, with: with)
        case .extract(let pattern, let template):
            guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
            let ns = text as NSString
            let found = re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
                template.isEmpty ? ns.substring(with: m.range) : re.replacementString(for: m, in: text, offset: 0, template: template)
            }
            return found.joined(separator: "\n")
        case .prefix(let s): return s + text
        case .suffix(let s): return text + s
        case .wrapLines(let a, let b): return MoreTransforms.lineWise(text) { a + $0 + b }
        case .keepLines(let s, let keep):
            return MoreTransforms.lines(text).filter { s.isEmpty || $0.localizedCaseInsensitiveContains(s) == keep }.joined(separator: "\n")
        }
    }

    public var problem: String? {
        switch self {
        case .replace(let f, _, true), .extract(let f, _):
            return (try? NSRegularExpression(pattern: f)) == nil ? "The pattern isn't a valid regular expression." : nil
        case .transform(let raw): return TextTransform(rawValue: raw) == nil ? "Unknown text tool." : nil
        default: return nil
        }
    }
}

/// A named chain of steps run on text (rows 8.13–8.16): saved, run from the Tools window, a shortcut, a rule or the menus.
public struct TextFilter: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var steps: [FilterStep]

    public init(id: UUID = UUID(), name: String, steps: [FilterStep] = []) { self.id = id; self.name = name; self.steps = steps }

    /// Runs every step in order. A step with no result (a tool that has nothing to change) passes the text on as it was;
    /// a step that can't run stops the filter and says which.
    public func run(_ text: String) -> Result<String, FilterError> {
        var t = text
        for (i, step) in steps.enumerated() {
            if let p = step.problem { return .failure(FilterError(step: i, message: p)) }
            if let out = step.apply(t) { t = out }
        }
        return .success(t)
    }

    public func output(_ text: String) -> String? { try? run(text).get() }

    /// Examples keep the same ids everywhere, so default settings compare equal and re-adding them is recognised.
    static func example(_ n: Int) -> UUID { UUID(uuidString: String(format: "6A0F1E7E-0000-4000-8000-%012d", n))! }

    /// Filters a new user starts with (examples to copy from).
    public static func examples() -> [TextFilter] {
        [
            TextFilter(id: example(1), name: "Clean Up Pasted Text", steps: [.transform(TextTransform.straightQuotes.rawValue), .replace(find: #"[ \t]+"#, with: " ", regex: true),
                                                             .transform(TextTransform.removeEmptyLines.rawValue), .transform(TextTransform.trim.rawValue)]),
            TextFilter(id: example(2), name: "Markdown Bullet List", steps: [.transform(TextTransform.removeEmptyLines.rawValue), .wrapLines(before: "- ", after: "")]),
            TextFilter(id: example(3), name: "SQL IN List", steps: [.transform(TextTransform.removeEmptyLines.rawValue), .transform(TextTransform.dedupeLines.rawValue),
                                                    .wrapLines(before: "'", after: "'"), .transform(TextTransform.joinWithCommas.rawValue), .prefix("("), .suffix(")")]),
            TextFilter(id: example(4), name: "Domains from Links", steps: [.extract(pattern: #"https?://(?:www\.)?([^/\s:?#]+)"#, template: "$1"), .transform(TextTransform.dedupeLines.rawValue)]),
        ]
    }

    /// Filters as a file to share (row 8.16).
    public static func exportData(_ filters: [TextFilter]) throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(FilterFile(format: FilterFile.formatName, version: 1, filters: filters))
    }

    /// Reads a filters file. Filters whose id is already in `existing` get a new id, so an import never replaces one.
    public static func importData(_ data: Data, existing: [TextFilter]) throws -> [TextFilter] {
        let file = try JSONDecoder().decode(FilterFile.self, from: data)
        guard file.format == FilterFile.formatName else { throw FilterError(step: -1, message: "This isn't a filters file.") }
        let ids = Set(existing.map(\.id))
        return file.filters.map { f in var f = f; if ids.contains(f.id) { f.id = UUID() }; return f }
    }
}

struct FilterFile: Codable {
    static let formatName = "grabwell-clipboard-filters"
    var format: String
    var version: Int
    var filters: [TextFilter]
}

public struct FilterError: Error, Equatable, Sendable {
    public var step: Int
    public var message: String
}

/// Splits one copy into several items (row 8.25).
public struct Splitter: Codable, Hashable, Sendable {
    public enum By: String, Codable, CaseIterable, Sendable { case lines, paragraphs, commas, tabs, semicolons, spaces, custom }
    public var by: By = .lines
    public var custom = ""
    public var trim = true
    public var skipEmpty = true

    public init(by: By = .lines, custom: String = "", trim: Bool = true, skipEmpty: Bool = true) {
        self.by = by; self.custom = custom; self.trim = trim; self.skipEmpty = skipEmpty
    }

    public func split(_ text: String) -> [String] {
        let parts: [String]
        switch by {
        case .lines: parts = text.components(separatedBy: .newlines)
        case .paragraphs:
            let unix = text.replacingOccurrences(of: "\r\n", with: "\n")
            parts = unix.replacingOccurrences(of: #"\n[ \t]*\n\s*"#, with: "\u{1E}", options: .regularExpression).components(separatedBy: "\u{1E}")
        case .commas: parts = text.components(separatedBy: ",")
        case .tabs: parts = text.components(separatedBy: "\t")
        case .semicolons: parts = text.components(separatedBy: ";")
        case .spaces: parts = text.components(separatedBy: .whitespacesAndNewlines)
        case .custom: parts = custom.isEmpty ? [text] : text.components(separatedBy: custom.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t"))
        }
        return parts.map { trim ? $0.trimmingCharacters(in: .whitespacesAndNewlines) : $0 }
            .filter { !skipEmpty || !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// Friendly names for the formats a copy is stored in (rows 3.24, 7.18).
public enum Formats {
    static let names: [String: String] = [
        ClipType.plainText: "Plain text", ClipType.legacyString: "Plain text (old style)", ClipType.rtf: "Rich text (RTF)",
        "com.apple.flat-rtfd": "Rich text with pictures (RTFD)", ClipType.html: "Web page (HTML)", ClipType.png: "PNG picture",
        ClipType.tiff: "TIFF picture", ClipType.jpeg: "JPEG picture", ClipType.heic: "HEIC picture", "com.adobe.pdf": "PDF",
        ClipType.fileURL: "File", ClipType.url: "Link", "public.utf16-plain-text": "Plain text (UTF-16)",
        "public.utf16-external-plain-text": "Plain text (UTF-16)", "com.apple.webarchive": "Web archive", "public.svg-image": "SVG picture",
    ]

    /// An English name for the type; unknown types show their identifier.
    public static func name(_ type: String) -> String { names[type] ?? type }

    public static func isText(_ type: String) -> Bool {
        type == ClipType.plainText || type == ClipType.legacyString || type == ClipType.html || type == ClipType.rtf
            || type.contains("plain-text") || type == ClipType.fileURL || type == ClipType.url || type == "public.svg-image"
    }

    public static func isPicture(_ type: String) -> Bool { ClipType.images.contains(type) || type == "com.adobe.pdf" }

    /// The source of a rich format as text (row 3.24 "Paste as RTF/HTML code").
    public static func source(_ c: ClipContent) -> String? {
        if c.type.contains("utf16") { return String(data: c.data, encoding: .utf16) }
        return String(data: c.data, encoding: .utf8)
    }

    /// Bytes as a hex dump: offset, 16 bytes, printable characters (the formats view; at most `limit` bytes).
    public static func hexDump(_ d: Data, limit: Int = 4096) -> String {
        var lines: [String] = []
        let bytes = [UInt8](d.prefix(limit))
        for start in stride(from: 0, to: bytes.count, by: 16) {
            let row = bytes[start..<min(start + 16, bytes.count)]
            let hex = row.map { String(format: "%02x", $0) }.joined(separator: " ")
            let text = String(row.map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : "." })
            lines.append(String(format: "%08x  ", start) + hex.padding(toLength: 48, withPad: " ", startingAt: 0) + " " + text)
        }
        if d.count > limit { lines.append("…") }
        return lines.joined(separator: "\n")
    }

    /// A file name for an item saved as a file (row 3.25): its first words, made safe, with an extension for the format.
    public static func fileName(for item: ClipItem) -> String {
        let ext: String
        if item.plainText != nil { ext = "txt" } else if item.data(ClipType.png) != nil { ext = "png" } else if item.data(ClipType.jpeg) != nil { ext = "jpg" }
        else if item.data(ClipType.tiff) != nil { ext = "tiff" } else if item.data(ClipType.rtf) != nil { ext = "rtf" } else { ext = "dat" }
        let base = (item.customTitle ?? item.plainText ?? "")
            .split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var clean = base.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>\0")).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if clean.count > 60 { clean = String(clean.prefix(60)).trimmingCharacters(in: .whitespaces) }
        if clean.isEmpty { clean = ext == "txt" || ext == "rtf" ? "Clipping" : "Picture" }
        return clean + "." + ext
    }

    /// The data written for an item saved as a file: text as UTF-8, else the first picture or rich text.
    public static func fileData(for item: ClipItem) -> Data? {
        if let t = item.plainText { return Data(t.utf8) }
        for t in [ClipType.png, ClipType.jpeg, ClipType.tiff, ClipType.rtf] { if let d = item.data(t) { return d } }
        return item.contents.first?.data
    }
}

/// One row of the storage window (row 16.10).
public struct StorageRow: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var title: String
    public var bytes: Int
    public var formats: [String]
    public var lastCopiedAt: Date
    public var kept: Bool
}

