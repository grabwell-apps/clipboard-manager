import Foundation

// MARK: Library (rows 17.1, 17.4, 6.21)

/// A reusable text kept apart from the history: pasted from the popup's Snippets tab, or typed out by its keyword.
public struct Snippet: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Typed in any app to expand (with its folder's prefix and suffix); empty: no expansion.
    public var keyword: String
    /// The text, with placeholders such as {date} or {clipboard} (see `Placeholders`).
    public var text: String
    public var folder: UUID?
    /// Off: kept, but greyed, out of the popup and never expanded.
    public var enabled: Bool
    /// Paste the text exactly as written, braces and all.
    public var ignorePlaceholders: Bool
    public var created: Date

    public init(id: UUID = UUID(), name: String, keyword: String = "", text: String, folder: UUID? = nil,
                enabled: Bool = true, ignorePlaceholders: Bool = false, created: Date = Date()) {
        self.id = id; self.name = name; self.keyword = keyword; self.text = text; self.folder = folder
        self.enabled = enabled; self.ignorePlaceholders = ignorePlaceholders
        // Whole seconds, as the file keeps them.
        self.created = Date(timeIntervalSince1970: created.timeIntervalSince1970.rounded(.down))
    }

    enum CodingKeys: String, CodingKey { case id, name, keyword, text, folder, enabled, ignorePlaceholders, created }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        keyword = (try? c.decode(String.self, forKey: .keyword)) ?? ""
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        folder = try? c.decode(UUID.self, forKey: .folder)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        ignorePlaceholders = (try? c.decode(Bool.self, forKey: .ignorePlaceholders)) ?? false
        created = (try? c.decode(Date.self, forKey: .created)) ?? Date()
    }

    /// The name shown in lists: the name, or the first line of the text.
    public var title: String {
        if !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return first.isEmpty ? "—" : String(first.prefix(60))
    }
}

/// A folder of snippets. Its prefix and suffix go around every keyword in it (e.g. prefix ";" makes "sig" ";sig").
public struct SnippetFolder: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var prefix: String
    public var suffix: String
    /// Off: its snippets are kept but greyed, hidden from the popup and never expanded.
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String, prefix: String = "", suffix: String = "", enabled: Bool = true) {
        self.id = id; self.name = name; self.prefix = prefix; self.suffix = suffix; self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey { case id, name, prefix, suffix, enabled }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        prefix = (try? c.decode(String.self, forKey: .prefix)) ?? ""
        suffix = (try? c.decode(String.self, forKey: .suffix)) ?? ""
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
    }
}

public enum SnippetSort: String, Codable, CaseIterable, Sendable { case name, created }

/// Every folder and snippet; saved as one plain JSON file so it can live in a shared folder (row 17.6).
public struct SnippetLibrary: Codable, Equatable, Sendable {
    public var format = 1
    public var folders: [SnippetFolder] = []
    public var snippets: [Snippet] = []

    public init(folders: [SnippetFolder] = [], snippets: [Snippet] = []) { self.folders = folders; self.snippets = snippets }

    enum CodingKeys: String, CodingKey { case format, folders, snippets }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        format = (try? c.decode(Int.self, forKey: .format)) ?? 1
        folders = (try? c.decode([SnippetFolder].self, forKey: .folders)) ?? []
        snippets = (try? c.decode([Snippet].self, forKey: .snippets)) ?? []
    }

    public static func decode(_ data: Data) throws -> SnippetLibrary {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return try d.decode(SnippetLibrary.self, from: data)
    }

    public func encoded() -> Data {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? e.encode(self)) ?? Data()
    }

    public func folder(_ id: UUID?) -> SnippetFolder? { id.flatMap { f in folders.first { $0.id == f } } }

    /// A snippet is in use when it and its folder are switched on.
    public func isActive(_ s: Snippet) -> Bool { s.enabled && (folder(s.folder)?.enabled ?? true) }

    /// The keyword as typed: folder prefix + keyword + folder suffix (empty when the snippet has no keyword).
    public func fullKeyword(_ s: Snippet) -> String {
        guard !s.keyword.isEmpty else { return "" }
        let f = folder(s.folder)
        return (f?.prefix ?? "") + s.keyword + (f?.suffix ?? "")
    }

    /// Snippets in a folder (nil: all), sorted; disabled ones are included (the editor greys them).
    public func list(in folder: UUID?, sort: SnippetSort) -> [Snippet] {
        let some = folder == nil ? snippets : snippets.filter { $0.folder == folder }
        switch sort {
        case .name: return some.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .created: return some.sorted { $0.created < $1.created }
        }
    }

    public func snippet(named name: String) -> Snippet? {
        snippets.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Keyword problems for one snippet: the same keyword elsewhere, or one keyword starting another (the
    /// shorter one would always win when expanding as you type).
    public func keywordClashes(for s: Snippet) -> [(other: Snippet, sameKeyword: Bool)] {
        let mine = fullKeyword(s)
        guard !mine.isEmpty else { return [] }
        var out: [(Snippet, Bool)] = []
        for o in snippets where o.id != s.id {
            let theirs = fullKeyword(o)
            guard !theirs.isEmpty else { continue }
            if theirs == mine { out.append((o, true)) }
            else if theirs.hasPrefix(mine) || mine.hasPrefix(theirs) { out.append((o, false)) }
        }
        return out
    }

    /// Adds imported folders and snippets. Snippets already here (same name and text) are skipped; an imported
    /// keyword that clashes with one in use is dropped (the snippet still comes in, without a keyword).
    public mutating func add(_ imported: SnippetImport) -> (added: Int, skipped: Int, keywordsDropped: Int) {
        var added = 0, skipped = 0, dropped = 0
        for group in imported.groups {
            var folderID: UUID?
            if let name = group.folder {
                var f = SnippetFolder(name: name, prefix: group.prefix, suffix: group.suffix)
                if let existing = folders.first(where: { $0.name == name && $0.prefix == group.prefix && $0.suffix == group.suffix }) {
                    f = existing
                } else {
                    folders.append(f)
                }
                folderID = f.id
            }
            for var s in group.snippets {
                if snippets.contains(where: { $0.name == s.name && $0.text == s.text }) { skipped += 1; continue }
                s.id = UUID(); s.folder = folderID
                if !s.keyword.isEmpty {
                    let full = (group.prefix) + s.keyword + (group.suffix)
                    if snippets.contains(where: { fullKeyword($0) == full }) { s.keyword = ""; dropped += 1 }
                }
                snippets.append(s); added += 1
            }
        }
        return (added, skipped, dropped)
    }
}

// MARK: Import and export (rows 17.5, 13.21)

/// Snippets read from a file, grouped by the folder or collection they came in.
public struct SnippetImport: Equatable, Sendable {
    public struct Group: Equatable, Sendable {
        public var folder: String?
        public var prefix = ""
        public var suffix = ""
        public var snippets: [Snippet] = []
        public init(folder: String?, prefix: String = "", suffix: String = "", snippets: [Snippet] = []) {
            self.folder = folder; self.prefix = prefix; self.suffix = suffix; self.snippets = snippets
        }
    }
    public var groups: [Group] = []
    public var count: Int { groups.reduce(0) { $0 + $1.snippets.count } }
    public init(groups: [Group] = []) { self.groups = groups }

    public enum Failure: Error { case unreadable }

    /// Reads our own library file, a JSON list of {name, text, keyword} objects, a macOS Text Replacements
    /// export (.plist), a Clipy snippets file (.xml) or an Espanso match file (.yml). Alfred collections are
    /// read from the folder their file unpacks to (`fromAlfredFolder`).
    public static func read(_ data: Data, fileName: String) throws -> SnippetImport {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let base = ((fileName as NSString).lastPathComponent as NSString).deletingPathExtension
        switch ext {
        case "plist": return try textReplacements(data)
        case "xml": return try clipyXML(data)
        case "yml", "yaml": return espanso(String(decoding: data, as: UTF8.self), name: base)
        default: return try json(data, name: base)
        }
    }

    static func json(_ data: Data, name: String) throws -> SnippetImport {
        if let lib = try? SnippetLibrary.decode(data), !lib.snippets.isEmpty || !lib.folders.isEmpty,
           (try? JSONSerialization.jsonObject(with: data)) is [String: Any] {
            var groups: [Group] = [Group(folder: nil)]
            for f in lib.folders { groups.append(Group(folder: f.name, prefix: f.prefix, suffix: f.suffix)) }
            for s in lib.snippets {
                let i = lib.folders.firstIndex { $0.id == s.folder }.map { $0 + 1 } ?? 0
                groups[i].snippets.append(s)
            }
            return SnippetImport(groups: groups.filter { !$0.snippets.isEmpty })
        }
        guard let any = try? JSONSerialization.jsonObject(with: data) else { throw Failure.unreadable }
        var list: [[String: Any]] = []
        if let a = any as? [[String: Any]] { list = a }
        else if let d = any as? [String: Any] {
            if let a = d["snippets"] as? [[String: Any]] { list = a }
            else if let inner = d["alfredsnippet"] as? [String: Any] { list = [inner] }
        }
        let snippets: [Snippet] = list.compactMap { o in
            let text = (o["text"] ?? o["snippet"] ?? o["phrase"] ?? o["content"]) as? String
            guard let text else { return nil }
            let keyword = (o["keyword"] ?? o["shortcut"] ?? o["abbreviation"]) as? String ?? ""
            return Snippet(name: (o["name"] ?? o["title"]) as? String ?? "", keyword: keyword, text: text)
        }
        guard !snippets.isEmpty else { throw Failure.unreadable }
        return SnippetImport(groups: [Group(folder: nil, snippets: snippets)])
    }

    /// macOS Text Replacements (System Settings › Keyboard › Text Replacements, dragged out as a .plist):
    /// a list of {phrase, shortcut}.
    static func textReplacements(_ data: Data) throws -> SnippetImport {
        guard let list = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [[String: Any]] else {
            throw Failure.unreadable
        }
        let snippets = list.compactMap { o -> Snippet? in
            guard let phrase = o["phrase"] as? String else { return nil }
            let short = o["shortcut"] as? String ?? ""
            return Snippet(name: short.isEmpty ? "" : short, keyword: short, text: phrase)
        }
        guard !snippets.isEmpty else { throw Failure.unreadable }
        return SnippetImport(groups: [Group(folder: "Text Replacements", snippets: snippets)])
    }

    /// Clipy's export: folders with a title, each with snippets that have a title and content.
    static func clipyXML(_ data: Data) throws -> SnippetImport {
        let p = ClipyParser()
        let x = XMLParser(data: data)
        x.delegate = p
        guard x.parse(), !p.groups.isEmpty else { throw Failure.unreadable }
        return SnippetImport(groups: p.groups)
    }

    /// Espanso: `- trigger: ":sig"` followed by `replace: "…"` (single-line values, or `|` blocks).
    static func espanso(_ text: String, name: String) -> SnippetImport {
        var out: [Snippet] = []
        var trigger: String?
        var block: [String]?
        var blockIndent = 0
        func unquote(_ s: String) -> String {
            var v = s.trimmingCharacters(in: .whitespaces)
            if v.count >= 2, let f = v.first, f == v.last, f == "\"" || f == "'" {
                v = String(v.dropFirst().dropLast())
                if f == "\"" { v = v.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\"") }
            }
            return v
        }
        func flush() {
            if let t = trigger, var b = block {
                while b.last?.isEmpty == true { b.removeLast() }
                out.append(Snippet(name: t, keyword: t, text: b.joined(separator: "\n")))
            }
            trigger = nil; block = nil
        }
        for line in text.components(separatedBy: "\n") {
            let indent = line.prefix { $0 == " " }.count
            let body = line.trimmingCharacters(in: .whitespaces)
            if var b = block, trigger != nil, blockIndent > 0 {
                if indent >= blockIndent || body.isEmpty { b.append(String(line.dropFirst(min(indent, blockIndent)))); block = b; continue }
                while block?.last?.isEmpty == true { block?.removeLast() }
                flush()
            }
            if body.hasPrefix("- trigger:") || body.hasPrefix("trigger:") {
                flush()
                trigger = unquote(String(body.drop { $0 != ":" }.dropFirst()))
            } else if body.hasPrefix("replace:"), trigger != nil {
                let v = String(body.dropFirst("replace:".count)).trimmingCharacters(in: .whitespaces)
                if v == "|" || v == ">" || v == "|-" { block = []; blockIndent = indent + 2 }
                else { block = [unquote(v)]; blockIndent = 0; flush() }
            }
        }
        flush()
        return SnippetImport(groups: out.isEmpty ? [] : [Group(folder: name, snippets: out)])
    }

    /// An Alfred collection, once its file is unpacked: one JSON file per snippet, and an info.plist with the
    /// collection's keyword prefix and suffix.
    public static func fromAlfredFolder(_ files: [(name: String, data: Data)], collection: String) -> SnippetImport {
        var group = Group(folder: collection)
        for f in files {
            if f.name.lowercased().hasSuffix("info.plist"),
               let d = (try? PropertyListSerialization.propertyList(from: f.data, format: nil)) as? [String: Any] {
                group.prefix = d["snippetkeywordprefix"] as? String ?? ""
                group.suffix = d["snippetkeywordsuffix"] as? String ?? ""
            } else if f.name.lowercased().hasSuffix(".json"), let one = try? json(f.data, name: collection) {
                group.snippets += one.groups.flatMap(\.snippets)
            }
        }
        return SnippetImport(groups: group.snippets.isEmpty ? [] : [group])
    }

    /// The library as a macOS Text Replacements list (only snippets with a keyword; placeholders stay as typed).
    public static func textReplacementsExport(_ lib: SnippetLibrary) -> Data {
        let list = lib.snippets.filter { !$0.keyword.isEmpty }.map { ["phrase": $0.text, "shortcut": lib.fullKeyword($0)] }
        return (try? PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0)) ?? Data()
    }
}

private final class ClipyParser: NSObject, XMLParserDelegate {
    var groups: [SnippetImport.Group] = []
    private var path: [String] = []
    private var text = ""
    private var snippet: (title: String, content: String)?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        path.append(name.lowercased()); text = ""
        if name.lowercased() == "folder" { groups.append(.init(folder: L10n.untitledFolder)) }
        if name.lowercased() == "snippet" { snippet = ("", "") }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { text += String(decoding: CDATABlock, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let n = name.lowercased()
        let parent = path.dropLast().last
        if n == "title", parent == "snippet" { snippet?.title = text }
        else if n == "content", parent == "snippet" { snippet?.content = text }
        else if n == "title", parent == "folder", !groups.isEmpty, !text.isEmpty { groups[groups.count - 1].folder = text }
        else if n == "snippet", let s = snippet {
            if groups.isEmpty { groups.append(.init(folder: L10n.untitledFolder)) }
            groups[groups.count - 1].snippets.append(Snippet(name: s.title.isEmpty ? L10n.untitledSnippet : s.title, text: s.content))
            snippet = nil
        }
        path.removeLast(); text = ""
    }
}

/// Names ClipCore gives things (the app translates what it shows; these are only defaults for imports).
enum L10n {
    static let untitledFolder = "Untitled folder"
    static let untitledSnippet = "Untitled snippet"
}

// MARK: Placeholders (row 17.2)

/// Placeholders filled in when a snippet is pasted or expanded. Our own syntax, in braces:
/// {clipboard}, {clipboard 2} (the 2nd newest history item), {date}, {time}, {datetime} with an optional offset
/// (+3d, -1w, +2h, +30min, +1mo, +1y) and an optional format (e.g. {date +1d EEEE d MMMM}), {cursor},
/// {snippet Name}, {random}, {random 1-6}, {random red, green, blue}, {uuid}, {env HOME}, {selection},
/// {ask Label} or {ask Label: A, B, C} (a small form asks before pasting), {# comment}; and modifiers after "|":
/// upper, lower, title, trim, reverse, ascii (strip accents), alnum, url (percent-encode), json. {{ and }} are
/// literal braces.
public enum Placeholders {
    public struct Context {
        public var clipboard: (Int) -> String?
        public var now: Date
        public var calendar: Calendar
        public var locale: Locale
        public var snippet: (String) -> Snippet?
        public var environment: [String: String]
        public var selection: () -> String?
        public var answers: [String: String]
        public var random: (ClosedRange<Int>) -> Int

        public init(clipboard: @escaping (Int) -> String? = { _ in nil }, now: Date = Date(), calendar: Calendar = .current,
                    locale: Locale = .current, snippet: @escaping (String) -> Snippet? = { _ in nil },
                    environment: [String: String] = ProcessInfo.processInfo.environment,
                    selection: @escaping () -> String? = { nil }, answers: [String: String] = [:],
                    random: @escaping (ClosedRange<Int>) -> Int = { Int.random(in: $0) }) {
            self.clipboard = clipboard; self.now = now; self.calendar = calendar; self.locale = locale
            self.snippet = snippet; self.environment = environment; self.selection = selection
            self.answers = answers; self.random = random
        }
    }

    public struct Result: Equatable {
        public var text: String
        /// Characters after the {cursor} mark (the insertion point goes back this far); nil without {cursor}.
        public var cursorFromEnd: Int?
        public init(text: String, cursorFromEnd: Int?) { self.text = text; self.cursorFromEnd = cursorFromEnd }
    }

    public struct Ask: Equatable, Hashable {
        public var label: String
        public var choices: [String]
        public init(label: String, choices: [String]) { self.label = label; self.choices = choices }
    }

    static let names: Set<String> = ["clipboard", "date", "time", "datetime", "cursor", "snippet", "random", "uuid",
                                      "env", "selection", "ask", "#"]
    static let modifiers: Set<String> = ["upper", "lower", "title", "trim", "reverse", "ascii", "alnum", "url", "json"]

    enum Token { case text(String), field(String) }

    /// Splits a template into plain text and {fields}; an unclosed brace stays plain text.
    static func tokens(_ s: String) -> [Token] {
        var out: [Token] = []
        var buf = ""
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            let next = s.index(after: i)
            if c == "{", next < s.endIndex, s[next] == "{" { buf.append("{"); i = s.index(after: next); continue }
            if c == "}", next < s.endIndex, s[next] == "}" { buf.append("}"); i = s.index(after: next); continue }
            if c == "{", let close = s[next...].firstIndex(of: "}") {
                if !buf.isEmpty { out.append(.text(buf)); buf = "" }
                out.append(.field(String(s[next..<close])))
                i = s.index(after: close); continue
            }
            buf.append(c); i = next
        }
        if !buf.isEmpty { out.append(.text(buf)) }
        return out
    }

    /// Name, argument and modifiers of a field ("date +1d EEEE | upper" → date, "+1d EEEE", [upper]).
    static func parts(_ field: String) -> (name: String, arg: String, mods: [String]) {
        if field.hasPrefix("#") { return ("#", "", []) }
        var pieces = field.components(separatedBy: "|")
        let head = pieces.removeFirst().trimmingCharacters(in: .whitespaces)
        let mods = pieces.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let name = String(head.prefix { !$0.isWhitespace && $0 != ":" }).lowercased()
        var arg = String(head.dropFirst(name.count))
        if arg.hasPrefix(":") { arg.removeFirst() }
        return (name, arg.trimmingCharacters(in: .whitespaces), mods)
    }

    /// Fields that aren't understood, with the reason, for the editor to flag.
    public static func problems(_ template: String) -> [String] {
        var out: [String] = []
        var cursors = 0
        for t in tokens(template) {
            guard case .field(let f) = t else { continue }
            let p = parts(f)
            if !names.contains(p.name) { out.append("{\(f)}"); continue }
            if p.name == "cursor" { cursors += 1 }
            if p.name == "clipboard", !p.arg.isEmpty, Int(p.arg).map({ $0 < 1 }) ?? true { out.append("{\(f)}") }
            if p.name == "snippet" || p.name == "env" || p.name == "ask", p.arg.isEmpty { out.append("{\(f)}") }
            if p.name == "random", !p.arg.isEmpty, !p.arg.contains(","), randomRange(p.arg) == nil { out.append("{\(f)}") }
            if ["date", "time", "datetime"].contains(p.name), dateArgs(p.arg) == nil { out.append("{\(f)}") }
            for m in p.mods where !modifiers.contains(m) { out.append("{\(f)}") }
        }
        if cursors > 1 { out.append("{cursor} ×\(cursors)") }
        return Array(NSOrderedSet(array: out)) as? [String] ?? out
    }

    /// The values the form must ask for, in order, each once (at most 3).
    public static func asks(_ template: String) -> [Ask] {
        var out: [Ask] = []
        for t in tokens(template) {
            guard case .field(let f) = t else { continue }
            let p = parts(f)
            guard p.name == "ask", !p.arg.isEmpty else { continue }
            var label = p.arg, choices: [String] = []
            if let colon = p.arg.firstIndex(of: ":") {
                label = String(p.arg[..<colon]).trimmingCharacters(in: .whitespaces)
                choices = p.arg[p.arg.index(after: colon)...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            if !out.contains(where: { $0.label == label }), out.count < 3 { out.append(Ask(label: label, choices: choices)) }
        }
        return out
    }

    public static func expand(_ template: String, _ ctx: Context, depth: Int = 0) -> Result {
        var text = ""
        var cursorAt: Int?
        for t in tokens(template) {
            switch t {
            case .text(let s): text += s
            case .field(let f):
                let p = parts(f)
                if p.name == "cursor" { if cursorAt == nil { cursorAt = text.count }; continue }
                guard var value = value(p.name, p.arg, ctx, depth: depth) else { text += "{\(f)}"; continue }
                for m in p.mods { value = apply(m, value) }
                text += value
            }
        }
        return Result(text: text, cursorFromEnd: cursorAt.map { text.count - $0 })
    }

    static func value(_ name: String, _ arg: String, _ ctx: Context, depth: Int) -> String? {
        switch name {
        case "#": return ""
        case "clipboard": return ctx.clipboard(Int(arg) ?? 1) ?? ""
        case "date", "time", "datetime":
            guard let (offsets, format) = dateArgs(arg) else { return nil }
            var date = ctx.now
            for (n, unit) in offsets { date = ctx.calendar.date(byAdding: unit, value: n, to: date) ?? date }
            let f = DateFormatter()
            f.locale = ctx.locale; f.calendar = ctx.calendar; f.timeZone = ctx.calendar.timeZone
            if let format { f.dateFormat = format } else {
                f.dateStyle = name == "time" ? .none : .medium
                f.timeStyle = name == "date" ? .none : .short
            }
            return f.string(from: date)
        case "snippet":
            guard depth < 5, let s = ctx.snippet(arg) else { return depth < 5 ? nil : "" }
            return s.ignorePlaceholders ? s.text : expand(s.text, ctx, depth: depth + 1).text
        case "random":
            if arg.isEmpty { return String(ctx.random(1...100)) }
            if arg.contains(",") {
                let words = arg.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                return words.isEmpty ? nil : words[ctx.random(0...(words.count - 1))]
            }
            return randomRange(arg).map { String(ctx.random($0)) }
        case "uuid": return UUID().uuidString
        case "env": return ctx.environment[arg] ?? ""
        case "selection": return ctx.selection() ?? ""
        case "ask":
            let label = arg.split(separator: ":", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? arg
            return ctx.answers[label] ?? ""
        default: return nil
        }
    }

    static func randomRange(_ arg: String) -> ClosedRange<Int>? {
        let p = arg.split(separator: "-").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard p.count == 2, let a = p[0], let b = p[1], a <= b else { return nil }
        return a...b
    }

    /// Offsets (+3d …) at the start, then the format (the rest). Nil when an offset is malformed.
    static func dateArgs(_ arg: String) -> ([(Int, Calendar.Component)], String?)? {
        var offsets: [(Int, Calendar.Component)] = []
        var words = arg.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let units: [(String, Calendar.Component)] = [("min", .minute), ("mo", .month), ("y", .year), ("w", .weekOfYear),
                                                     ("d", .day), ("h", .hour)]
        while let w = words.first, let sign = w.first, sign == "+" || sign == "-" {
            guard let (suffix, unit) = units.first(where: { w.hasSuffix($0.0) }),
                  let n = Int(w.dropFirst().dropLast(suffix.count)) else { return nil }
            offsets.append((sign == "-" ? -n : n, unit))
            words.removeFirst()
        }
        let rest = words.joined(separator: " ")
        return (offsets, rest.isEmpty ? nil : rest)
    }

    static func apply(_ m: String, _ v: String) -> String {
        switch m {
        case "upper": return v.uppercased()
        case "lower": return v.lowercased()
        case "title": return v.capitalized
        case "trim": return v.trimmingCharacters(in: .whitespacesAndNewlines)
        case "reverse": return String(v.reversed())
        case "ascii": return v.folding(options: [.diacriticInsensitive], locale: nil)
        case "alnum": return String(v.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
        case "url": return v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+?#"))) ?? v
        case "json":
            let d = (try? JSONSerialization.data(withJSONObject: [v], options: [.fragmentsAllowed])) ?? Data()
            let s = String(decoding: d, as: UTF8.self)
            return s.count >= 2 ? String(s.dropFirst().dropLast()) : v
        default: return v
        }
    }
}

// MARK: Text expansion (row 17.3)

public enum ExpansionMode: String, Codable, CaseIterable, Sendable {
    /// Expands the moment the last character of the keyword is typed.
    case immediately
    /// Expands when a space, return, tab or punctuation follows the keyword.
    case afterDelimiter
}

/// Follows what is typed and says when a keyword has just been completed. Knows nothing about keys or apps:
/// the app feeds it characters and does the replacing.
public struct ExpansionMatcher {
    public struct Match: Equatable {
        public var snippetID: UUID
        /// Characters to delete before inserting (the keyword, plus the delimiter in delimiter mode).
        public var deleteCount: Int
        /// The delimiter to type again after the snippet (delimiter mode with "keep" on).
        public var delimiter: String?
    }

    public var mode: ExpansionMode
    public var keepDelimiter: Bool
    public var insideWords: Bool
    /// (full keyword, snippet), longest first.
    private var keywords: [(String, UUID)] = []
    private(set) var typed = ""

    public init(mode: ExpansionMode = .afterDelimiter, keepDelimiter: Bool = true, insideWords: Bool = false) {
        self.mode = mode; self.keepDelimiter = keepDelimiter; self.insideWords = insideWords
    }

    public mutating func load(_ lib: SnippetLibrary) {
        keywords = lib.snippets.filter { lib.isActive($0) && !$0.keyword.isEmpty }
            .map { (lib.fullKeyword($0), $0.id) }
            .sorted { $0.0.count > $1.0.count }
    }

    public var isEmpty: Bool { keywords.isEmpty }

    public static func isDelimiter(_ c: Character) -> Bool {
        c.isWhitespace || c.isNewline || ".,;:!?()[]{}\"'".contains(c)
    }

    /// Forget what was typed (a click, an arrow key, a shortcut, switching apps).
    public mutating func reset() { typed = "" }

    public mutating func backspace() { if !typed.isEmpty { typed.removeLast() } }

    /// Feeds typed characters; returns a match when a keyword was just completed (and forgets the typing).
    public mutating func type(_ chars: String) -> Match? {
        var found: Match?
        for c in chars {
            typed.append(c)
            if typed.count > 80 { typed.removeFirst(typed.count - 80) }
            if let m = check(last: c) { found = m; typed = "" }
        }
        return found
    }

    private func check(last c: Character) -> Match? {
        switch mode {
        case .immediately:
            for (k, id) in keywords where typed.hasSuffix(k) && boundaryBefore(typed.count - k.count) {
                return Match(snippetID: id, deleteCount: k.count, delimiter: nil)
            }
        case .afterDelimiter:
            guard Self.isDelimiter(c) else { return nil }
            let before = String(typed.dropLast())
            for (k, id) in keywords where before.hasSuffix(k) && boundaryBefore(before.count - k.count, in: before) {
                return Match(snippetID: id, deleteCount: k.count + 1, delimiter: keepDelimiter ? String(c) : nil)
            }
        }
        return nil
    }

    /// True when the keyword starts the typing or follows a non-letter (unless "inside words" is on).
    private func boundaryBefore(_ index: Int, in s: String? = nil) -> Bool {
        if insideWords || index <= 0 { return true }
        let str = s ?? typed
        let c = str[str.index(str.startIndex, offsetBy: index - 1)]
        return !(c.isLetter || c.isNumber)
    }
}
