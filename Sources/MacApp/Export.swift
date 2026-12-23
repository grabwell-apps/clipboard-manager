import AppKit
import ClipCore
import UniformTypeIdentifiers

/// Exporting one item, the whole library (JSON or CSV), and backups that can be restored later.
enum Export {
    /// Asks where to save (the self-test passes a folder instead and nothing is shown).
    static func chooseFile(name: String, types: [UTType], into folder: URL? = nil) -> URL? {
        if let folder { return folder.appendingPathComponent(name) }
        if System.selfTest { return nil }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = types
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func safeName(_ s: String) -> String {
        let cleaned = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let t = cleaned.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? L("Clipboard item") : String(t.prefix(60))
    }

    /// One item: text as a .txt file, a picture as an image file, files as a list of their paths.
    @discardableResult
    static func item(_ item: ClipItem, model: AppModel, into folder: URL? = nil, authorized: Bool = false) -> URL? {
        if item.isSecret, model.settings.requireAuthForSecrets, !authorized {
            Auth.run(L("export a secret from your clipboard history")) { ok in
                if ok { Self.item(item, model: model, into: folder, authorized: true) }
            }
            return System.selfTest ? folder.map { $0.appendingPathComponent(safeName(item.displayTitle) + ".txt") } : nil
        }
        let full = model.history.complete(item)
        let base = safeName(full.displayTitle)
        let data: Data, type: UTType, ext: String
        if full.category == .image, let d = full.imageData {
            if full.data(ClipType.png) != nil { (data, type, ext) = (d, .png, "png") }
            else if full.data(ClipType.jpeg) != nil { (data, type, ext) = (d, .jpeg, "jpg") }
            else { (data, type, ext) = (d, .tiff, "tiff") }
        } else if !full.fileURLs.isEmpty {
            (data, type, ext) = (Data(full.fileURLs.map(\.path).joined(separator: "\n").utf8), .plainText, "txt")
        } else {
            (data, type, ext) = (Data((full.plainText ?? full.title).utf8), .plainText, "txt")
        }
        guard let url = chooseFile(name: base + "." + ext, types: [type], into: folder) else { return nil }
        do { try data.write(to: url) } catch { System.tell(L("The item couldn't be exported."), info: error.localizedDescription); return nil }
        return url
    }

    struct Row: Encodable {
        var kind: String, name: String?, text: String?, files: [String]?, application: String?
        var firstCopied: Date, lastCopied: Date, copies: Int, pin: String?, saved: Bool
        var note: String?, tags: [String], collections: [String], pictureText: String?, linkTitle: String?
    }

    static func rows(_ model: AppModel) -> [Row] {
        model.history.ordered.map { it in
            // Secrets are left out of exports: only their masked title is written (a backup keeps them).
            Row(kind: it.isSecret ? "secret" : it.category.rawValue, name: it.customTitle,
                text: it.isSecret ? it.displayTitle : it.category == .image ? nil : it.plainText,
                files: it.fileURLs.isEmpty ? nil : it.fileURLs.map(\.absoluteString), application: it.application,
                firstCopied: it.firstCopiedAt, lastCopied: it.lastCopiedAt, copies: it.numberOfCopies, pin: it.pin, saved: it.saved,
                note: it.note, tags: it.tags, collections: it.collections.compactMap(model.collectionName).sorted(),
                pictureText: it.imageText, linkTitle: it.linkTitle)
        }
    }

    /// The whole library as JSON (pictures are left out: a backup keeps them).
    static func json(_ model: AppModel) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(rows(model))
    }

    static func csv(_ model: AppModel) -> Data {
        func q(_ s: String?) -> String { "\"" + (s ?? "").replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let iso = ISO8601DateFormatter()
        var out = "kind,name,text,application,first_copied,last_copied,copies,pin,saved,note,tags,collections\r\n"
        for r in rows(model) {
            out += [q(r.kind), q(r.name), q(r.text ?? r.files?.joined(separator: " ")), q(r.application), q(iso.string(from: r.firstCopied)),
                    q(iso.string(from: r.lastCopied)), "\(r.copies)", q(r.pin), r.saved ? "1" : "0", q(r.note),
                    q(r.tags.joined(separator: " ")), q(r.collections.joined(separator: "; "))].joined(separator: ",") + "\r\n"
        }
        return Data(out.utf8)
    }

    static func library(_ model: AppModel, asCSV: Bool, into folder: URL? = nil) -> URL? {
        let stamp = Date().formatted(.iso8601.year().month().day())
        guard let url = chooseFile(name: "Grabwell Clipboard \(stamp).\(asCSV ? "csv" : "json")",
                                   types: [asCSV ? .commaSeparatedText : .json], into: folder) else { return nil }
        do { try (asCSV ? csv(model) : json(model)).write(to: url) } catch {
            System.tell(L("The library couldn't be exported."), info: error.localizedDescription); return nil
        }
        return url
    }

    static let backupType = UTType(filenameExtension: "sqlite") ?? .data

    static func backup(_ model: AppModel, into folder: URL? = nil) -> URL? {
        let stamp = Date().formatted(.iso8601.year().month().day())
        guard let url = chooseFile(name: "Grabwell Clipboard Backup \(stamp).sqlite", types: [backupType], into: folder) else { return nil }
        do { try model.history.store.backup(to: url) } catch {
            System.tell(L("The backup couldn't be made."), info: String(describing: error)); return nil
        }
        return url
    }

    /// Adds a backup's items to the history (items already here are skipped; nothing is removed).
    @discardableResult
    static func restore(_ model: AppModel, from given: URL? = nil) -> Int? {
        var url = given
        if url == nil {
            if System.selfTest { return nil }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [backupType]
            panel.message = L("Choose a Grabwell Clipboard backup. Its items are added; nothing in your history is removed.")
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK else { return nil }
            url = panel.url
        }
        guard let url else { return nil }
        do {
            let backup = try Store.readBackup(url)
            let n = try model.history.merge(backup.items, collections: backup.collections)
            if given == nil { System.tell(String(format: L("Restored %d items."), n)) }
            return n
        } catch {
            System.tell(L("That backup couldn't be read."), info: String(describing: error))
            return nil
        }
    }
}
