import CryptoKit
import Foundation

/// One representation of a copied thing, as the clipboard offered it (a type identifier and its bytes).
public struct ClipContent: Hashable, Codable, Sendable {
    public var type: String
    public var data: Data
    public init(type: String, data: Data) { self.type = type; self.data = data }
}

/// Well-known clipboard type identifiers.
public enum ClipType {
    public static let plainText = "public.utf8-plain-text"
    public static let legacyString = "NSStringPboardType"
    public static let rtf = "public.rtf"
    public static let html = "public.html"
    public static let png = "public.png"
    public static let tiff = "public.tiff"
    public static let jpeg = "public.jpeg"
    public static let heic = "public.heic"
    public static let fileURL = "public.file-url"
    public static let url = "public.url"
    /// Animated pictures copied from browsers (row 7.14).
    public static let gif = "com.compuserve.gif"
    public static let images: Set<String> = [png, tiff, jpeg, heic, gif]
    /// Types never worth keeping: they only make sense inside the app that wrote them, or are huge archives.
    public static let neverStored: Set<String> = ["Apple Web Archive pasteboard type", "com.apple.webarchive"]
    /// Marks a copy that arrived from another device through Universal Clipboard.
    public static let universalClipboard = "com.apple.is-remote-clipboard"
    /// The nspasteboard.org-style marker an app adds when the copy is a changed version of its previous one.
    public static let modified = "x.nspasteboard.ModifiedType"
    /// The nspasteboard.org marker naming the app that wrote the copy.
    public static let source = "org.nspasteboard.source"
    /// Markers that describe a copy but are not part of it; read at capture, never stored.
    public static let markers: Set<String> = [universalClipboard, modified, source]
}

/// What kind of thing an item is, for its icon, the Save switches and (later) the sidebar.
public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text, image, file
}

/// One entry in the clipboard history.
public struct ClipItem: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var contents: [ClipContent]
    /// What the row shows: the text, the file names, or a placeholder for an image.
    public var title: String
    /// A title the user gave the item; shown instead of `title` and found by search.
    public var customTitle: String?
    /// Bundle identifier of the app the copy came from, when known.
    public var application: String?
    public var firstCopiedAt: Date
    public var lastCopiedAt: Date
    public var numberOfCopies: Int
    /// The pinned item's one-letter shortcut; nil when not pinned.
    public var pin: String?
    /// Order among the pins (smaller first).
    public var pinOrder: Int
    /// A small picture for image rows (made at capture, kept in the history file).
    public var thumbnail: Data?
    /// False when large contents were left on disk; read them before pasting or previewing.
    public var isComplete = true
    /// The fingerprint as saved in the history file (so repeats are recognised without reading big pictures).
    public var savedFingerprint: String?
    /// Kept forever, like a pin but without a key: never trimmed, aged out or cleared (⌘S toggles).
    public var saved = false
    /// The user's note on the item (searched).
    public var note: String?
    /// The user's tags (searched; `tag:` filters).
    public var tags: [String] = []
    /// What the copy is (link, email, code …), worked out once at capture.
    public var category: Category = .text
    /// Text read from a picture (searched; gives screenshots a caption).
    public var imageText: String?
    /// The page title of a copied link (only when link previews are switched on).
    public var linkTitle: String?
    /// Collections the item belongs to.
    public var collections: Set<Int64> = []
    /// The kind of secret found in it (an id from SecretDetector); nil for ordinary items. Secrets show masked.
    public var secret: String?
    public var isSecret: Bool { secret != nil }
    /// A one-line summary (TL;DR) made on this Mac by Apple Intelligence.
    public var summary: String?
    /// Ticked lines when the item is shown as a checklist (line numbers among the list's lines).
    public var checked: Set<Int> = []
    /// Where the copy came from (row 1.22): the web page's address, when the copying app said so, and the title
    /// of the window it was copied from.
    public var sourceURL: String?
    public var windowTitle: String?
    /// When the item was last pasted from the app (row 3.20: such rows are marked).
    public var pastedAt: Date?
    /// When a rule said to forget the item (rows 9.22, 15.28); removed then unless pinned.
    public var expiresAt: Date?

    public init(id: Int64 = 0, contents: [ClipContent], title: String? = nil, customTitle: String? = nil,
                application: String? = nil, firstCopiedAt: Date = Date(), lastCopiedAt: Date? = nil,
                numberOfCopies: Int = 1, pin: String? = nil, pinOrder: Int = 0) {
        self.id = id
        self.contents = contents
        self.title = title ?? ClipItem.makeTitle(contents)
        self.customTitle = customTitle
        self.application = application
        self.firstCopiedAt = firstCopiedAt
        self.lastCopiedAt = lastCopiedAt ?? firstCopiedAt
        self.numberOfCopies = numberOfCopies
        self.pin = pin
        self.pinOrder = pinOrder
        self.category = Category.detect(self)
    }

    public var isPinned: Bool { pin != nil }
    /// Pinned or saved: exempt from limits, ageing and Clear.
    public var isKept: Bool { pin != nil || saved }
    /// The text shown: the user's name for it, else its text, file names, or a picture's caption.
    public var displayTitle: String {
        if let c = customTitle, !c.isEmpty { return c }
        if isSecret { return SecretDetector.masked(title) }
        if title.isEmpty, let t = imageText?.split(whereSeparator: \.isNewline).first {
            return String(t.prefix(80)).trimmingCharacters(in: .whitespaces)
        }
        return title
    }
    /// Size of the contents in bytes.
    public var byteCount: Int { contents.reduce(0) { $0 + $1.data.count } }

    public func data(_ type: String) -> Data? { contents.first { $0.type == type }?.data }
    public var types: [String] { contents.map(\.type) }

    public var plainText: String? {
        for t in [ClipType.plainText, ClipType.legacyString] {
            if let d = data(t), let s = String(data: d, encoding: .utf8) { return s }
        }
        return nil
    }

    public var fileURLs: [URL] {
        contents.filter { $0.type == ClipType.fileURL }.compactMap {
            String(data: $0.data, encoding: .utf8).flatMap { URL(string: $0) }
        }
    }

    public var imageData: Data? {
        for t in [ClipType.png, ClipType.tiff, ClipType.jpeg, ClipType.heic, ClipType.gif] { if let d = data(t) { return d } }
        return nil
    }

    public var kind: ClipKind {
        if !fileURLs.isEmpty { return .file }
        if imageData != nil { return .image }
        return .text
    }

    /// Whether the copy carries formatting that "paste without formatting" would drop.
    public var hasFormatting: Bool { data(ClipType.rtf) != nil || data(ClipType.html) != nil }

    /// The row title for a set of contents: text first, then file names, then an image placeholder.
    public static func makeTitle(_ contents: [ClipContent]) -> String {
        let probe = ClipItem(id: 0, contents: contents, title: "")
        let urls = probe.fileURLs
        if !urls.isEmpty {
            return urls.map { $0.isFileURL ? $0.lastPathComponent : $0.absoluteString }.joined(separator: ", ")
        }
        if let text = probe.plainText { return text }
        if probe.imageData != nil { return "" }  // the interface shows "Image" and the picture
        return ""
    }

    /// The identity used to recognise a repeat copy: the same text, files or picture.
    public var fingerprint: String { savedFingerprint ?? computedFingerprint }

    /// A one-way hash of what the item is, so the history file never holds the text in it.
    public var computedFingerprint: String { ClipItem.hashed(rawFingerprint) }

    public static func hashed(_ raw: String) -> String { raw.hasPrefix("h:") ? raw : "h:" + digest(Data(raw.utf8)) }

    var rawFingerprint: String {
        if !fileURLs.isEmpty { return "f:" + fileURLs.map(\.absoluteString).joined(separator: "\n") }
        if let text = plainText { return "t:" + text }
        if let d = imageData { return "i:" + ClipItem.digest(d) }
        return "x:" + contents.map { "\($0.type)=" + ClipItem.digest($0.data) }.joined(separator: ",")
    }

    static func digest(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
}
