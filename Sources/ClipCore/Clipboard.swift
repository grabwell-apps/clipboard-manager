import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Reads copies from, and writes items to, one pasteboard. The app uses the general pasteboard; tests and the
/// self-test use a private named one, so they never touch what the user copied.
public final class Clipboard {
    public let pasteboard: NSPasteboard
    public private(set) var lastChangeCount: Int

    public init(_ pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        lastChangeCount = pasteboard.changeCount
    }

    /// A fresh private pasteboard (for tests); release it with `releasePrivate()`.
    public static func makePrivate() -> Clipboard { Clipboard(NSPasteboard(name: .init("app.grabwell.clipboard.test.\(UUID().uuidString)"))) }
    public func releasePrivate() { pasteboard.releaseGlobally() }

    /// True once when something new was copied since the last call.
    /// How many times the clipboard changed since the last check (0 when it didn't); like `hasChanged`, it
    /// moves the mark on.
    public func changesSinceLastCheck() -> Int {
        let c = pasteboard.changeCount
        defer { lastChangeCount = c }
        return max(0, c - lastChangeCount)
    }

    public func hasChanged() -> Bool {
        let c = pasteboard.changeCount
        guard c != lastChangeCount else { return false }
        lastChangeCount = c
        return true
    }

    /// Every representation of the current copy. A copy of several files gives one file-url entry per file;
    /// other representations come from the first pasteboard item.
    public func read() -> [ClipContent] {
        guard let items = pasteboard.pasteboardItems, let first = items.first else { return [] }
        var result: [ClipContent] = []
        for type in first.types {
            if type.rawValue == ClipType.fileURL { continue }
            if let data = first.data(forType: type) { result.append(ClipContent(type: type.rawValue, data: data)) }
        }
        for item in items {
            if let data = item.data(forType: .fileURL) { result.append(ClipContent(type: ClipType.fileURL, data: data)) }
        }
        return result
    }

    /// Puts an item on the pasteboard. Without formatting, only its plain text goes (or files/picture when it has
    /// no text). Writing counts as a change we made ourselves, so it isn't captured again.
    public func write(_ item: ClipItem, withoutFormatting: Bool = false) {
        write(item, withoutFormatting: withoutFormatting, concealed: item.isSecret)
    }

    /// `concealed` adds the nspasteboard.org marker, so other clipboard apps (and ours) don't record it again.
    /// Row 9.23: our bundle id, added to everything we write so other clipboard apps can tell (nil: off).
    public var sourceMarker: String?

    /// Says the copy on the clipboard is ours.
    private func markSource() {
        guard let sourceMarker, pasteboard.pasteboardItems?.isEmpty == false else { return }
        pasteboard.setData(Data(sourceMarker.utf8), forType: .init(ClipType.source))
    }

    /// Marks what's on the clipboard as there only for a moment (a paste that puts the old clipboard back), so
    /// other clipboard apps don't keep it. Only while `sourceMarker` is on.
    public func markTransient() {
        guard sourceMarker != nil else { return }
        mark("org.nspasteboard.TransientType")
    }

    public func write(_ item: ClipItem, withoutFormatting: Bool, concealed: Bool) {
        pasteboard.clearContents()
        defer {
            // A copy put back after a paste keeps the app it really came from.
            if !item.contents.contains(where: { $0.type == ClipType.source }) { markSource() }
            if concealed { mark(CaptureRules.privateMarkers[0]) }
            lastChangeCount = pasteboard.changeCount
        }
        let urls = item.fileURLs
        if !urls.isEmpty {
            pasteboard.writeObjects(urls as [NSURL])
            if !withoutFormatting {
                for c in item.contents where c.type != ClipType.fileURL && !ClipType.internalOnly.contains(c.type) { pasteboard.setData(c.data, forType: .init(c.type)) }
            }
        } else if withoutFormatting, let text = item.plainText {
            pasteboard.setString(text, forType: .string)
        } else {
            let pbItem = NSPasteboardItem()
            for c in item.contents where !ClipType.internalOnly.contains(c.type) { pbItem.setData(c.data, forType: .init(c.type)) }
            pasteboard.writeObjects([pbItem])
        }
        lastChangeCount = pasteboard.changeCount
    }

    /// Puts plain text on the pasteboard (e.g. the search text saved as a new item).
    public func write(text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        markSource()
        lastChangeCount = pasteboard.changeCount
    }

    /// Adds a marker type to what is on the clipboard now (without changing the contents).
    public func mark(_ type: String) {
        guard pasteboard.pasteboardItems?.isEmpty == false else { return }
        pasteboard.addTypes([.init(type)], owner: nil)
        pasteboard.setData(Data(), forType: .init(type))
        lastChangeCount = pasteboard.changeCount
    }

    /// Text placed on the clipboard already concealed (Copy as Secret).
    public func write(secretText: String) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(secretText, forType: .string)
        item.setData(Data(), forType: .init(CaptureRules.privateMarkers[0]))
        pasteboard.writeObjects([item])
        lastChangeCount = pasteboard.changeCount
    }

    public func clear() {
        pasteboard.clearContents()
        lastChangeCount = pasteboard.changeCount
    }
}

public enum Thumbnail {
    /// A small PNG of a picture, at most `maxPixels` on its longer side (made once, at capture).
    public static func make(_ data: Data, maxPixels: Int = 320) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// Pixel size of a picture, without decoding it.
    public static func pixelSize(_ data: Data) -> (Int, Int)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }
}
