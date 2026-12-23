import Foundation

/// What a copy is, for the sidebar, the picker tabs, `type:` filters and the per-kind rules.
public enum Category: String, Codable, CaseIterable, Sendable {
    case text, link, email, phone, address, code, image, file
    /// A colour value (row 8.24).
    case color

    /// Which per-kind rule applies (the rules have four groups, like the tabs of the originals).
    public var ruleKind: RuleKind {
        switch self {
        case .image: return .image
        case .file: return .file
        case .link: return .link
        default: return .text
        }
    }

    /// Works out the category from the contents: files, then pictures, then what the text looks like.
    public static func detect(_ item: ClipItem) -> Category {
        if !item.fileURLs.isEmpty { return item.fileURLs.allSatisfy(\.isFileURL) ? .file : .link }
        guard let text = item.plainText else { return item.imageData != nil ? .image : .text }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return item.imageData != nil ? .image : .text }
        if t.count <= 2048, !t.contains(where: \.isWhitespace) {
            if let url = URL(string: t), let scheme = url.scheme?.lowercased(), ["http", "https", "ftp", "mailto"].contains(scheme), url.host != nil || scheme == "mailto" {
                return scheme == "mailto" ? .email : .link
            }
            if t.range(of: #"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil { return .email }
            if t.range(of: #"^www\.[A-Za-z0-9\-]+\.[A-Za-z]{2,}(/\S*)?$"#, options: .regularExpression) != nil { return .link }
        }
        if t.count <= 32, ColorCode.isColorItem(t) { return .color }
        if t.count <= 40, t.range(of: #"^\+?[0-9][0-9 ()\-.]{5,}[0-9]$"#, options: .regularExpression) != nil,
           t.filter(\.isNumber).count >= 7 { return .phone }
        if t.count <= 300, isAddress(t) { return .address }
        if looksLikeCode(t) { return .code }
        return .text
    }

    static func isAddress(_ t: String) -> Bool {
        guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue) else { return false }
        let range = NSRange(t.startIndex..., in: t)
        guard let m = d.firstMatch(in: t, range: range) else { return false }
        return m.range.length >= range.length * 3 / 4
    }

    /// Source code: several lines with code punctuation, or one line that reads like a shell command or statement.
    static func looksLikeCode(_ t: String) -> Bool {
        let lines = t.split(whereSeparator: \.isNewline)
        let marks = [";", "{", "}", "=>", "->", "==", "()", "</", "/>", "def ", "func ", "function ", "class ", "import ",
                     "return ", "#include", "let ", "const ", "var ", "SELECT ", "$ ", "sudo ", "git ", "npm ", "pip "]
        let hits = lines.filter { line in marks.contains { line.contains($0) } }.count
        if lines.count >= 2 { return Double(hits) / Double(lines.count) >= 0.4 }
        let line = t
        return ["sudo ", "git ", "npm ", "brew ", "pip ", "cd ", "ls ", "curl ", "docker "].contains { line.hasPrefix($0) }
            || (line.hasSuffix(";") && line.contains("("))
    }

    public var title: String {
        switch self {
        case .text: return "Text"
        case .link: return "Links"
        case .email: return "Email"
        case .phone: return "Phone"
        case .address: return "Addresses"
        case .code: return "Code"
        case .image: return "Images"
        case .file: return "Files"
        case .color: return "Colours"
        }
    }

    public var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .email: return "envelope"
        case .phone: return "phone"
        case .address: return "mappin.and.ellipse"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .image: return "photo"
        case .file: return "doc"
        case .color: return "paintpalette"
        }
    }
}

/// The four groups that have their own limits.
public enum RuleKind: String, Codable, CaseIterable, Sendable { case text, link, image, file }

/// Limits for one group: how many, how much, how long, and whether it survives quitting. 0 means no limit.
public struct KindRule: Codable, Equatable, Sendable {
    public var maxItems = 0
    public var maxMB = 0
    /// Hours to keep an item after its last copy; 0 = always.
    public var keepForHours = 0
    public var keepAcrossRestart = true
    public init(maxItems: Int = 0, maxMB: Int = 0, keepForHours: Int = 0, keepAcrossRestart: Bool = true) {
        self.maxItems = maxItems; self.maxMB = maxMB; self.keepForHours = keepForHours; self.keepAcrossRestart = keepAcrossRestart
    }
    public var isDefault: Bool { self == KindRule() }
}

/// A named group of items, with its own symbol, colour and note.
public struct ClipCollection: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64
    public var name: String
    public var symbol: String
    /// "#RRGGBB".
    public var color: String
    public var note: String?
    public var order: Int
    // M16 (rows 6.12, 6.13, 6.14, 6.16, 6.22)
    /// The collection this one sits in (nil: top level).
    public var parent: Int64?
    /// A smart collection shows every item matching this search (filters like type:link app:safari work); nil for a normal one.
    public var smartQuery: String?
    /// Keep only the newest N members (0: no limit); older ones leave the collection but stay in the history.
    public var limit = 0
    /// Its items are forgotten when the app quits (unless pinned, saved or in another collection).
    public var memoryOnly = false
    /// When one of these apps is in front, the popup opens on this collection.
    public var apps: [String] = []
    /// Members in the user's own order (item ids); nil keeps the history's order. Members not listed come first.
    public var manualOrder: [Int64]?
    // M18 (rows 6.15, 6.18)
    /// Its items leave the history, search and tabs until Touch ID or the password unlocks collections.
    public var locked = false
    /// A folder the collection is kept in as files, both ways (nil: none).
    public var folder: String?
    /// The files written to or read from that folder, by file name.
    public var folderFiles: [String: FolderFile] = [:]

    public var isSmart: Bool { !(smartQuery ?? "").trimmingCharacters(in: .whitespaces).isEmpty }

    public init(id: Int64 = 0, name: String, symbol: String = "folder", color: String = "#3478F6", note: String? = nil, order: Int = 0) {
        self.id = id; self.name = name; self.symbol = symbol; self.color = color; self.note = note; self.order = order
    }

    enum CodingKeys: String, CodingKey { case id, name, symbol, color, note, order, parent, smartQuery, limit, memoryOnly, apps, manualOrder, locked, folder, folderFiles }

    // Backups made before M16 lack the newer keys.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "folder"
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? "#3478F6"
        note = try c.decodeIfPresent(String.self, forKey: .note)
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
        parent = try c.decodeIfPresent(Int64.self, forKey: .parent)
        smartQuery = try c.decodeIfPresent(String.self, forKey: .smartQuery)
        limit = try c.decodeIfPresent(Int.self, forKey: .limit) ?? 0
        memoryOnly = try c.decodeIfPresent(Bool.self, forKey: .memoryOnly) ?? false
        apps = try c.decodeIfPresent([String].self, forKey: .apps) ?? []
        manualOrder = try c.decodeIfPresent([Int64].self, forKey: .manualOrder)
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        folder = try c.decodeIfPresent(String.self, forKey: .folder)
        folderFiles = try c.decodeIfPresent([String: FolderFile].self, forKey: .folderFiles) ?? [:]
    }

    /// The options kept in one column of the history file.
    struct Options: Codable {
        var smartQuery: String?
        var limit = 0
        var memoryOnly = false
        var apps: [String] = []
        var manualOrder: [Int64]?
        var locked = false
        var folder: String?
        var folderFiles: [String: FolderFile] = [:]

        init(smartQuery: String?, limit: Int, memoryOnly: Bool, apps: [String], manualOrder: [Int64]?,
             locked: Bool, folder: String?, folderFiles: [String: FolderFile]) {
            self.smartQuery = smartQuery; self.limit = limit; self.memoryOnly = memoryOnly; self.apps = apps
            self.manualOrder = manualOrder; self.locked = locked; self.folder = folder; self.folderFiles = folderFiles
        }

        // Options written by M16 lack the newer keys.
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            smartQuery = try c.decodeIfPresent(String.self, forKey: .smartQuery)
            limit = try c.decodeIfPresent(Int.self, forKey: .limit) ?? 0
            memoryOnly = try c.decodeIfPresent(Bool.self, forKey: .memoryOnly) ?? false
            apps = try c.decodeIfPresent([String].self, forKey: .apps) ?? []
            manualOrder = try c.decodeIfPresent([Int64].self, forKey: .manualOrder)
            locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
            folder = try c.decodeIfPresent(String.self, forKey: .folder)
            folderFiles = try c.decodeIfPresent([String: FolderFile].self, forKey: .folderFiles) ?? [:]
        }
    }

    var options: Options {
        get { Options(smartQuery: smartQuery, limit: limit, memoryOnly: memoryOnly, apps: apps, manualOrder: manualOrder,
                      locked: locked, folder: folder, folderFiles: folderFiles) }
        set {
            smartQuery = newValue.smartQuery; limit = newValue.limit; memoryOnly = newValue.memoryOnly; apps = newValue.apps
            manualOrder = newValue.manualOrder; locked = newValue.locked; folder = newValue.folder; folderFiles = newValue.folderFiles
        }
    }
}

/// Several histories (row 10.20): each profile has a history file of its own; settings are shared.
public enum Profiles {
    /// The history file's name for a profile ("" is the default one).
    public static func fileName(for profile: String) -> String {
        let slug = profile.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce(into: "") { s, c in
            if !(c == "-" && s.hasSuffix("-")) { s.append(c) }
        }.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "History.sqlite" : "History-\(slug).sqlite"
    }
}
