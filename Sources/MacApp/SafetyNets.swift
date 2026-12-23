import AppKit
import Carbon.HIToolbox
import ClipCore

// MARK: Undo (row 10.13)

/// One step Undo can take back: items that were deleted (complete, contents included) or an item as it was
/// before an edit.
struct UndoStep {
    let removed: [ClipItem]
    let before: ClipItem?
}

extension AppModel {
    /// Steps kept, newest last. A step bigger than this many bytes isn't kept (it would sit in memory).
    static let undoLimit = 20
    static let undoMaxBytes = 300 * 1_048_576

    var canUndo: Bool { _ = undoVersion; return !undoSteps.isEmpty }

    /// Keeps what deleting these items would lose, so Undo can bring them back.
    func rememberDeleting(_ ids: [Int64]) {
        let sizes = (try? history.store.contentBytes()) ?? [:]
        guard !ids.isEmpty, ids.reduce(0, { $0 + (sizes[$1] ?? 0) }) <= Self.undoMaxBytes else { return }
        let items = ids.compactMap { history.item($0) }.map { history.complete($0) }
        push(UndoStep(removed: items, before: nil))
    }

    func rememberEditing(_ id: Int64) {
        guard let it = history.item(id) else { return }
        push(UndoStep(removed: [], before: history.complete(it)))
    }

    /// ⌘C twice (row 4.9): one step brings back both the earlier item's text and the copy joined onto it.
    /// Both are passed complete, as they were before the join.
    func rememberJoining(before: ClipItem, removed: ClipItem?) {
        push(UndoStep(removed: removed.map { [$0] } ?? [], before: before))
    }

    private func push(_ step: UndoStep) {
        undoSteps.append(step)
        if undoSteps.count > Self.undoLimit { undoSteps.removeFirst(undoSteps.count - Self.undoLimit) }
        undoVersion &+= 1
    }

    /// Takes the newest step back. Returns false when there is nothing to undo.
    @discardableResult
    func undo() -> Bool {
        guard let step = undoSteps.popLast() else { return false }
        undoVersion &+= 1
        do {
            if let b = step.before, history.item(b.id) != nil { try history.update(b, contents: true) }
            if !step.removed.isEmpty { try history.restore(step.removed) }
        } catch { report(error) }
        refresh()
        return true
    }

    // MARK: Delete recent (row 10.15)

    /// Deletes what was copied in the last few minutes; pinned and saved items stay. Undo brings it back.
    @discardableResult
    func deleteRecent(minutes: Int, now: Date = Date()) -> Int {
        let since = now.addingTimeInterval(-Double(minutes) * 60)
        let ids = history.items.filter { !$0.isKept && $0.lastCopiedAt >= since }.map(\.id)
        delete(ids)
        return ids.count
    }

    static let recentChoices = [5, 15, 30, 60, 1440]

    static func recentTitle(_ minutes: Int) -> String {
        switch minutes {
        case 60: return L("Last Hour")
        case 1440: return L("Last 24 Hours")
        default: return String(format: L("Last %d Minutes"), minutes)
        }
    }

    // MARK: Search history (row 5.18)

    /// Remembers a search that led somewhere (an item was used with it), newest first.
    func rememberSearch(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count > 1 else { return }
        var list = settings.recentSearches.filter { $0 != q }
        list.insert(q, at: 0)
        settings.recentSearches = Array(list.prefix(15))
    }

    /// The text "Find Similar" searches with: the item's first line, shortened.
    static func similarQuery(_ item: ClipItem) -> String {
        let first = (item.plainText ?? item.displayTitle).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let words = first.split(separator: " ").prefix(6).joined(separator: " ")
        return String(words.prefix(60)).trimmingCharacters(in: .whitespaces)
    }
}

// MARK: Timed clear (rows 10.16, 15.24)

enum WipeChoice {
    static let minutes = [0, 5, 30, 60, 240, 480, 1440, 4320, 10080]
    static func title(_ m: Int) -> String {
        switch m {
        case 0: return L("Never")
        case 60: return L("Every hour")
        case 1440: return L("Every day")
        case 4320: return L("Every 3 days")
        case 10080: return L("Every 7 days")
        default: return m < 60 ? String(format: L("Every %d minutes"), m) : String(format: L("Every %d hours"), m / 60)
        }
    }
}

extension AppController {
    /// Restarts the timed clear: the first one comes one interval after start or after the setting changes.
    func updateWipeTimer() {
        wipeTimer?.invalidate()
        wipeTimer = nil
        let m = model.settings.wipeEveryMinutes
        guard m > 0, !System.selfTest else { return }
        wipeTimer = Timer.scheduledTimer(withTimeInterval: Double(m) * 60, repeats: true) { [weak self] _ in self?.wipeNow() }
    }

    /// Pinned and saved items and snippets stay; Undo brings the rest back.
    func wipeNow() {
        model.clear(includingPinned: false, confirm: false)
    }
}

// MARK: Archive what the limits remove (row 10.17)

enum Archive {
    static func folder(_ s: Settings) -> URL {
        s.archiveFolder.isEmpty ? AppPaths.supportDirectory.appendingPathComponent("Archive", isDirectory: true)
                                : URL(fileURLWithPath: s.archiveFolder, isDirectory: true)
    }

    static func fileName(_ now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return "Clipboard archive \(f.string(from: now)).txt"
    }

    /// Appends the items to the day's text file. Secrets are never written; pictures and files are named.
    static func write(_ items: [ClipItem], settings: Settings, now: Date = Date()) {
        let kept = items.filter { !$0.isSecret }
        guard !kept.isEmpty else { return }
        let dir = folder(settings)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName(now))
        var text = ""
        for it in kept {
            var head = "── " + it.lastCopiedAt.formatted(date: .abbreviated, time: .shortened)
            if let app = AppIcons.name(it.application) { head += " · " + app }
            if let u = it.sourceURL { head += " · " + u }
            text += head + "\n"
            if let t = it.plainText { text += t }
            else if it.category == .image { text += "[" + L("Picture") + "]" }
            else { text += it.fileURLs.map(\.path).joined(separator: "\n") }
            text += "\n\n"
        }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close()
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }
}

// MARK: Where a copy came from (row 1.22)

enum SourceDetails {
    /// The web page a copy came from, when the copying app put it on the clipboard (Chromium browsers, Safari's
    /// web archive, Firefox).
    static func url(from contents: [ClipContent]) -> String? {
        func web(_ s: String?) -> String? {
            guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), s.hasPrefix("http://") || s.hasPrefix("https://") else { return nil }
            return s
        }
        if let d = contents.first(where: { $0.type == "org.chromium.source-url" })?.data, let u = web(String(data: d, encoding: .utf8)) { return u }
        if let d = contents.first(where: { $0.type == "com.apple.webarchive" })?.data,
           let plist = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
           let main = plist["WebMainResource"] as? [String: Any], let u = web(main["WebResourceURL"] as? String) { return u }
        if let d = contents.first(where: { $0.type == "text/x-moz-url-priv" })?.data {
            let s = String(data: d, encoding: .utf16LittleEndian) ?? String(data: d, encoding: .utf8)
            if let u = web(s?.components(separatedBy: "\n").first) { return u }
        }
        return nil
    }
}

extension System {
    /// What the self-test pretends the front window is called.
    static var testWindowTitle: String?

    /// The title of the front app's focused window (needs Accessibility; nil when it can't be read quickly).
    static func frontWindowTitle() -> String? {
        if selfTest { return testWindowTitle }
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.25)
        var win: AnyObject?
        guard AXUIElementCopyAttributeValue(el, kAXFocusedWindowAttribute as CFString, &win) == .success, let w = win else { return nil }
        var title: AnyObject?
        AXUIElementCopyAttributeValue(w as! AXUIElement, kAXTitleAttribute as CFString, &title)
        guard let t = title as? String, !t.isEmpty else { return nil }
        return t
    }
}

// MARK: Keyboard layouts (row 5.16)

enum KeyboardLayouts {
    /// Layouts the self-test uses instead of the Mac's.
    static var testLayouts: [[Character: Int]]?
    private static var cache: [[Character: Int]]?

    /// For each keyboard layout the user can switch to: character → key (key code × 2, + 1 with Shift).
    static func all() -> [[Character: Int]] {
        if let t = testLayouts { return t }
        if let c = cache { return c }
        let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String,
                      kTISPropertyInputSourceIsSelectCapable as String: true] as CFDictionary
        var maps: [[Character: Int]] = []
        if let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] {
            for src in list {
                guard let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { continue }
                let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
                var map: [Character: Int] = [:]
                data.withUnsafeBytes { raw in
                    guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
                    for code in 0..<51 {
                        for shift in [false, true] {
                            var dead: UInt32 = 0, length = 0
                            var chars = [UniChar](repeating: 0, count: 4)
                            let mods: UInt32 = shift ? UInt32(shiftKey >> 8) & 0xFF : 0
                            let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mods, UInt32(LMGetKbdType()),
                                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
                            guard status == noErr, length == 1, let c = String(utf16CodeUnits: chars, count: 1).first, map[c] == nil else { continue }
                            map[c] = code * 2 + (shift ? 1 : 0)
                        }
                    }
                }
                if !map.isEmpty { maps.append(map) }
            }
        }
        cache = maps
        return maps
    }
}

extension System {
    /// The alert sound (recorded, not played, in the self-test).
    static func beep() {
        if selfTest { return record("beep") }
        NSSound.beep()
    }
}

extension System {
    /// Shows a file or folder in the Finder (recorded in the self-test).
    static func reveal(_ url: URL) {
        if selfTest { return record("reveal \(url.lastPathComponent)") }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
