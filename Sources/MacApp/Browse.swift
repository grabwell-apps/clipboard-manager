import AppKit
import ClipCore
import SwiftUI

/// A place to browse: the whole history, saved or pinned items, one kind, one collection or one tag.
/// The history window's sidebar and the popup's tabs use the same places.
enum Place: Hashable {
    case all, saved, pinned
    case kind(ClipCore.Category)
    case collection(Int64)
    case tag(String)
    /// The snippet library (M9), shown in the popup as its own tab.
    case snippets
    /// Items that fit the app you're pasting into (M15, rows 5.20, 15.34); worked out when the popup opens.
    case suggested

    func contains(_ item: ClipItem) -> Bool {
        switch self {
        case .all: return true
        case .saved: return item.saved
        case .pinned: return item.isPinned
        case .kind(let c): return item.category == c
        case .collection(let id): return item.collections.contains(id)
        case .tag(let t): return item.tags.contains(t)
        case .snippets: return item.id < 0
        case .suggested: return false
        }
    }

    func title(_ model: AppModel) -> String {
        switch self {
        case .all: return L("All")
        case .saved: return L("Saved")
        case .pinned: return L("Pinned")
        case .kind(let c): return L(c.title)
        case .collection(let id): return model.collectionName(id) ?? L("Collection")
        case .tag(let t): return "#" + t
        case .snippets: return L("Snippets")
        case .suggested: return L("Suggested")
        }
    }

    var symbol: String {
        switch self {
        case .all: return "clock.arrow.circlepath"
        case .saved: return "star"
        case .pinned: return "pin"
        case .kind(let c): return c.symbol
        case .collection: return "folder"
        case .tag: return "number"
        case .snippets: return "text.quote"
        case .suggested: return "wand.and.stars"
        }
    }

    /// The per-kind rule that governs this place, when there is one.
    var ruleKind: RuleKind? { if case .kind(let c) = self { return c.ruleKind }; return nil }
}

enum Browse {
    /// The items to show for a place and a search (typed filters plus words). With "search all" on, a search
    /// looks through the whole history instead of only the place.
    static func results(_ model: AppModel, place: Place, query: String, searchAll: Bool) -> [SearchResult] {
        let filter = QueryFilter.parse(query)
        let snippets = model.snippetStore?.items ?? []
        // M18: nothing while locked; items of locked collections stay out of every list and search.
        if model.isLocked(place) { return [] }
        let hidden = model.hiddenIDs
        if place == .snippets { return Search.run(filter.text, in: snippets, mode: model.settings.searchMode) }
        // Smart collections, and collections in their own order (rows 6.12, 6.13).
        if case .collection(let id) = place, query.isEmpty || !searchAll {
            let base = model.history.members(of: id, appName: model.appName)
                .filter { filter.matches($0, appName: model.appName, collectionName: model.collectionName) }
            return Search.run(filter.text, in: base, mode: model.settings.searchMode)
        }
        if place == .suggested, query.isEmpty || !searchAll {
            let live = model.suggested.compactMap { s in model.items.first { $0.id == s.id } }.filter { !hidden.contains($0.id) }
            let base = live.filter { filter.matches($0, appName: model.appName, collectionName: model.collectionName) }
            return Search.run(filter.text, in: base, mode: model.settings.searchMode)
        }
        let scope = searchAll && !query.isEmpty ? Place.all : place
        let base = model.items.filter {
            !hidden.contains($0.id) && scope.contains($0) && filter.matches($0, appName: model.appName, collectionName: model.collectionName)
        }
        var found = Search.run(filter.text, in: base, mode: model.settings.searchMode)
        // Row 5.16: nothing found, maybe it was typed with another keyboard layout.
        if found.isEmpty, !filter.text.isEmpty, model.settings.searchAcrossLayouts {
            for alt in LayoutSwap.alternatives(filter.text, layouts: KeyboardLayouts.all()) {
                found = Search.run(alt, in: base, mode: model.settings.searchMode)
                if !found.isEmpty { break }
            }
        }
        // Row 17.1: snippets also answer a search on the Recent tab, after the history.
        if scope == .all, !filter.text.isEmpty, model.settings.snippetsInSearch, !snippets.isEmpty {
            found += Search.run(filter.text, in: snippets, mode: model.settings.searchMode)
        }
        return found
    }

    /// The places that have something in them, for the popup's tabs.
    static func tabs(_ model: AppModel) -> [Place] {
        var tabs: [Place] = [.all]
        if model.historyLocked { return tabs }
        if model.settings.suggestions, !model.suggested.isEmpty { tabs.append(.suggested) }
        if model.items.contains(where: \.saved) { tabs.append(.saved) }
        let present = Set(model.items.map(\.category))
        tabs += ClipCore.Category.allCases.filter(present.contains).map(Place.kind)
        tabs += model.history.collectionTree().map { Place.collection($0.collection.id) }
        if model.snippetStore?.items.isEmpty == false { tabs.append(.snippets) }
        return tabs
    }

    /// "2 min", "3 h", "Yesterday", or a date.
    static func age(_ d: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(d)
        if s < 60 { return L("now") }
        if s < 3600 { return String(format: L("%d min"), Int(s / 60)) }
        if Calendar.current.isDateInToday(d) { return String(format: L("%d h"), Int(s / 3600)) }
        if Calendar.current.isDateInYesterday(d) { return L("Yesterday") }
        return DateFormatter.localizedString(from: d, dateStyle: .short, timeStyle: .none)
    }

    static func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

    /// One line on what a kind's rule does, for the header of that kind.
    static func ruleLine(_ r: KindRule, globalLimit: Int) -> String {
        var parts: [String] = []
        if r.maxItems > 0 { parts.append(String(format: L("keeps the newest %d"), r.maxItems)) }
        if r.maxMB > 0 { parts.append(String(format: L("up to %d MB"), r.maxMB)) }
        if r.keepForHours > 0 { parts.append(String(format: L("each for %@"), keepForText(r.keepForHours))) }
        if !r.keepAcrossRestart { parts.append(L("forgotten when the app quits")) }
        if parts.isEmpty { return globalLimit > 0 ? String(format: L("Shares the overall limit of %d items."), globalLimit) : L("No limit of its own.") }
        return L("Rule:") + " " + parts.joined(separator: ", ") + "."
    }

    static let keepForChoices = [0, 1, 24, 24 * 7, 24 * 30, 24 * 365]
    static func keepForText(_ h: Int) -> String {
        switch h {
        case 0: return L("Always")
        case 1: return L("1 hour")
        case 24: return L("1 day")
        case 168: return L("7 days")
        case 720: return L("30 days")
        case 8760: return L("1 year")
        default: return String(format: L("%d hours"), h)
        }
    }
}

enum Appearance {
    static func apply(_ t: Theme) {
        if System.selfTest { return }
        switch t {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Body text size for lists at the user's text size.
    static func font(_ settings: ClipCore.Settings, _ base: CGFloat = 13) -> Font {
        .system(size: base * CGFloat(min(150, max(80, settings.textScale))) / 100)
    }
}

/// Drag an item out: text as text, pictures and files as real files; plus the item's id, so it can be dropped
/// on a collection in the sidebar.
enum ItemDrag {
    static let idType = "app.grabwell.clipboard.item-id"

    static func provider(_ item: ClipItem, model: AppModel) -> NSItemProvider {
        let full = model.history.complete(item)
        let p: NSItemProvider
        if full.isSecret || model.contentHidden {
            // Secrets (and everything while the screen is shared) can only be dropped on a collection.
            p = NSItemProvider()
        } else if let url = full.fileURLs.first, url.isFileURL, let fp = NSItemProvider(contentsOf: url) {
            p = fp
        } else if full.category == .image, let data = full.imageData {
            let ext = full.data(ClipType.png) != nil ? "png" : full.data(ClipType.jpeg) != nil ? "jpg" : "tiff"
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("GrabwellClipboardDrag", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let name = (full.customTitle ?? L("Picture")).replacingOccurrences(of: "/", with: "-").prefix(60)
            let url = dir.appendingPathComponent("\(name).\(ext)")
            try? data.write(to: url)
            p = NSItemProvider(contentsOf: url) ?? NSItemProvider()
        } else if let text = full.plainText {
            p = NSItemProvider(object: text as NSString)
        } else {
            p = NSItemProvider()
        }
        let id = Data(String(item.id).utf8)
        p.registerDataRepresentation(forTypeIdentifier: idType, visibility: .ownProcess) { done in done(id, nil); return nil }
        return p
    }
}
