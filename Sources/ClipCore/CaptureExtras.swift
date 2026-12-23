import Foundation

// Capture and preview (M19): kept copies of copied files, screenshots, row titles and the preview's place.

public extension ClipType {
    /// Our own type for the copies of copied files kept inside an item (row 1.24). Never put on the clipboard.
    static let keptFiles = "app.grabwell.kept-files"
    /// Types only this app reads; writing an item to the clipboard leaves them out.
    static let internalOnly: Set<String> = [keptFiles]
}

/// Row 1.24: copies of the files in a file copy, kept inside the item so it can still be pasted after the file is
/// moved or deleted. Opt-in, and only when all the files together stay under the size limit.
public enum KeptFiles {
    public struct Entry: Codable, Equatable, Sendable {
        public var name: String
        public var data: Data
        public init(name: String, data: Data) { self.name = name; self.data = data }
    }

    /// Sizes the setting offers, in megabytes.
    public static let sizeChoices = [1, 5, 10, 25, 50]

    public static func pack(_ entries: [Entry]) -> Data { (try? JSONEncoder().encode(entries)) ?? Data() }
    public static func unpack(_ data: Data) -> [Entry] { (try? JSONDecoder().decode([Entry].self, from: data)) ?? [] }

    /// Whether files of these sizes may be kept: regular files only (`nil` = a folder or unreadable), together at
    /// most `limitMB`.
    public static func fits(sizes: [Int?], limitMB: Int) -> Bool {
        guard !sizes.isEmpty, limitMB > 0 else { return false }
        var total = 0
        for s in sizes {
            guard let s else { return false }
            total += s
        }
        return total <= limitMB * 1_048_576
    }

    /// A name safe to write in a folder: no path separators, never empty, never hidden.
    public static func safeName(_ name: String) -> String {
        var n = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while n.hasPrefix(".") { n.removeFirst() }
        n = n.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "File" : n
    }
}

public extension ClipItem {
    /// The kept copies of this item's files (row 1.24).
    var keptFiles: [KeptFiles.Entry] { data(ClipType.keptFiles).map(KeptFiles.unpack) ?? [] }

    /// Row 7.17: a file copy whose files are all gone (moved or deleted). `exists` checks one path.
    func filesGone(exists: (String) -> Bool) -> Bool {
        let urls = fileURLs.filter(\.isFileURL)
        guard !urls.isEmpty, urls.count == fileURLs.count else { return false }
        return urls.allSatisfy { !exists($0.path) }
    }
}

/// Rows 1.27 and 15.35: new screenshots in the screenshot folder join the history.
public enum Screenshots {
    /// Name beginnings macOS uses for screenshots, in the languages we ship and a few more. (Screen recordings are
    /// movies, so the picture extensions already leave them out.)
    public static let namePrefixes = [
        "Screenshot", "Screen Shot", "Captura de pantalla", "Capture d’écran", "Capture d'écran",
        "Bildschirmfoto", "Schermata", "Скриншот", "スクリーンショット", "截屏", "螢幕截圖",
    ]
    public static let pictureExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif", "gif"]

    /// Whether a file name looks like a screenshot picture (recordings are not pictures, so they are left out).
    public static func looksLikeScreenshot(_ name: String) -> Bool {
        guard !name.hasPrefix(".") else { return false }  // macOS writes a hidden file first, then renames it
        let ext = (name as NSString).pathExtension.lowercased()
        guard pictureExtensions.contains(ext) else { return false }
        return namePrefixes.contains { name.hasPrefix($0) }
    }

    public struct Seen: Equatable, Sendable {
        public var size: Int
        public var modified: Date
        public init(size: Int, modified: Date) { self.size = size; self.modified = modified }
    }

    /// One look at the folder. A screenshot is ready when it is newer than `since`, and its size is the same as at
    /// the previous look (so it is written in full). Returns the ready names (oldest first) and what to remember for
    /// the next look; names already `added` are skipped. Same times go by name.
    public static func ready(listing: [String: Seen], previous: [String: Seen], since: Date,
                             added: Set<String>, isScreenshot: (String) -> Bool) -> [String] {
        listing.filter { name, now in
            guard !added.contains(name), now.modified > since, now.size > 0, let before = previous[name] else { return false }
            return before.size == now.size && isScreenshot(name)
        }
        .sorted { $0.value.modified != $1.value.modified ? $0.value.modified < $1.value.modified : $0.key < $1.key }
        .map(\.key)
    }

    /// Where screenshots go: the folder set in the Screenshot app, or the Desktop.
    public static func folder(setting: String?, home: URL) -> URL {
        if let s = setting?.trimmingCharacters(in: .whitespaces), !s.isEmpty {
            let path = (s as NSString).expandingTildeInPath
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return home.appendingPathComponent("Desktop", isDirectory: true)
    }
}

/// Row 7.16: how much of an item's text its row shows.
public enum RowTitle {
    /// Choices in Settings: 0 = as much as fits the row.
    public static let choices = [0, 20, 40, 60, 100]

    /// The title cut to `length` characters with "…" (0 = not cut).
    public static func limit(_ title: String, to length: Int) -> String {
        guard length > 0, title.count > length else { return title }
        return String(title.prefix(length)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// Rows 7.11 and 16.11: where the preview sits beside the popup.
public enum PreviewSide: String, Codable, CaseIterable, Sendable {
    case auto, right, left, below
}

public enum PreviewPlacement {
    public static let widths = [280, 340, 480]
    public static let gap: Double = 6

    public struct Rect: Equatable, Sendable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
        public var maxX: Double { x + width }
        public var maxY: Double { y + height }
    }

    /// The preview's frame for a popup at `popup` on a screen whose usable area is `screen` (y grows upwards, as on
    /// the Mac). Right and left fall back to the other side when there is no room; below falls back to above.
    /// The result always stays on the screen.
    public static func frame(popup: Rect, screen: Rect, side: PreviewSide, width: Double, maxHeight: Double = 520) -> Rect {
        let w = min(width, screen.width)
        switch side {
        case .below:
            let h = min(max(160, popup.height * 0.6), maxHeight, screen.height)
            var y = popup.y - gap - h
            if y < screen.y { y = popup.maxY + gap }  // no room below: above it
            if y + h > screen.maxY { y = screen.maxY - h }
            let pw = min(max(popup.width, w), screen.width)
            let x = min(max(popup.x, screen.x), screen.maxX - pw)
            return Rect(x: x, y: max(screen.y, y), width: pw, height: h)
        case .auto, .right, .left:
            let h = min(popup.height, maxHeight, screen.height)
            let right = popup.maxX + gap
            let left = popup.x - gap - w
            let fitsRight = right + w <= screen.maxX
            let fitsLeft = left >= screen.x
            var x: Double
            switch side {
            case .left: x = fitsLeft || !fitsRight ? left : right
            default: x = fitsRight || !fitsLeft ? right : left
            }
            x = min(max(x, screen.x), screen.maxX - w)
            let y = min(max(popup.maxY - h, screen.y), screen.maxY - h)
            return Rect(x: x, y: y, width: w, height: h)
        }
    }
}

/// Row 7.15: the short preview shown after each copy.
public enum CopyPreview {
    /// Seconds the preview stays; 0 = off.
    public static let choices = [0, 1, 2, 3, 5]

    /// The line shown for a new copy: masked for secrets, the picture's size or the file names otherwise.
    public static func line(for item: ClipItem, maxLength: Int = 120) -> String {
        if item.isSecret { return "••••••••" }
        let t = item.displayTitle.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return RowTitle.limit(t, to: maxLength)
    }
}
