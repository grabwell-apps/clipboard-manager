import Darwin
import Foundation

// M15: Suggestions, the command-line tool and its local socket, the MCP server for AI tools, event hooks and
// managed settings (rows 5.20, 15.34, 13.13, 13.14, 18.5, 13.24).

// MARK: Suggestions (rows 5.20, 15.34)

public struct PasteStat: Equatable, Sendable {
    public var count: Int
    public var last: Date
    public init(count: Int, last: Date) { self.count = count; self.last = last }
}

/// Items that fit the app you're about to paste into, from our own paste history only (no screen reading).
public enum Suggestions {
    public static let limit = 9

    /// Items pasted into this app before rank first (more often and more recently, higher); then items copied from
    /// this app in the last day. Secrets are never suggested.
    public static func rank(_ items: [ClipItem], stats: [Int64: PasteStat], app: String?, now: Date, limit: Int = Suggestions.limit) -> [ClipItem] {
        guard let app, !app.isEmpty else { return [] }
        var scored: [(ClipItem, Double)] = []
        for item in items where !item.isSecret {
            var score = 0.0
            if let s = stats[item.id] {
                let days = max(0, now.timeIntervalSince(s.last) / 86_400)
                score += Double(s.count) + 3 / (1 + days)
            }
            if item.application == app, now.timeIntervalSince(item.lastCopiedAt) < 86_400 { score += 0.5 }
            if score > 0 { scored.append((item, score)) }
        }
        return scored.sorted { ($0.1, $0.0.lastCopiedAt) > ($1.1, $1.0.lastCopiedAt) }.prefix(limit).map(\.0)
    }
}

// MARK: Command line (row 13.13)

/// One request from `gwclip` (or the MCP server) to the running app, sent as one line of JSON.
public struct CLIRequest: Codable, Equatable, Sendable {
    public var command: String
    /// "cli" or "mcp": AI tools have a switch of their own.
    public var client = "cli"
    public var query: String?
    public var item: String?
    public var text: String?
    public var limit: Int?
    public var name: String?

    public init(_ command: String, client: String = "cli", query: String? = nil, item: String? = nil, text: String? = nil,
                limit: Int? = nil, name: String? = nil) {
        self.command = command; self.client = client; self.query = query; self.item = item; self.text = text
        self.limit = limit; self.name = name
    }
}

public struct CLIItem: Codable, Equatable, Sendable {
    public var id: Int64
    /// Place in the list as the popup shows it (1 = top).
    public var index: Int
    public var title: String
    /// The text; nil for pictures, files and secrets (secrets are never shared).
    public var text: String?
    public var kind: String
    public var app: String?
    public var copied: String
    public var pinned: Bool
    public var saved: Bool
    public var secret: Bool
    public var tags: [String]
}

public struct CLIResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var error: String?
    public var items: [CLIItem]?
    public var text: String?

    public static func fail(_ e: String) -> CLIResponse { CLIResponse(ok: false, error: e) }
    public static func output(_ t: String) -> CLIResponse { CLIResponse(ok: true, text: t) }
    public init(ok: Bool, error: String? = nil, items: [CLIItem]? = nil, text: String? = nil) {
        self.ok = ok; self.error = error; self.items = items; self.text = text
    }
}

/// What the app does after a request (things that need the app: the clipboard, pasting, undoable deletes).
public enum CLIEffect: Equatable, Sendable {
    case none, copy(Int64), copyText(String), paste(Int64), delete([Int64]), changed
}

public enum CLIService {
    public static let commands = ["status", "list", "search", "get", "add", "copy", "paste", "delete", "pin", "unpin", "save",
                                  "unsave", "transform", "filter", "tools", "filters"]

    /// Answers a request against the history. Nothing here touches the clipboard; the effect says what the app should do.
    /// `hidden`: items in locked collections (row 6.15), never listed, found or handed out.
    public static func handle(_ r: CLIRequest, history: History, settings: Settings, paused: Bool = false,
                              hidden: Set<Int64> = []) -> (CLIResponse, CLIEffect) {
        let ordered = hidden.isEmpty ? history.ordered : history.ordered.filter { !hidden.contains($0.id) }
        func item(_ ref: String?) -> ClipItem? {
            guard let ref = ref?.trimmingCharacters(in: .whitespaces), !ref.isEmpty else { return ordered.first }
            if ref.hasPrefix("#"), let id = Int64(ref.dropFirst()) { return hidden.contains(id) ? nil : history.item(id) }
            if let n = Int(ref), n >= 1, n <= ordered.count { return ordered[n - 1] }
            return nil
        }
        let limit = max(1, min(r.limit ?? 20, 500))
        switch r.command {
        case "status":
            let pins = ordered.filter(\.isPinned).count
            return (.output("items: \(ordered.count)\npinned: \(pins)\nrecording: \(paused ? "paused" : "on")"), .none)
        case "list":
            return (CLIResponse(ok: true, items: Array(ordered.prefix(limit)).map { describe($0, in: ordered, history: history) }), .none)
        case "search":
            let q = r.query ?? ""
            let f = QueryFilter.parse(q)
            let pool = ordered.filter { f.matches($0, appName: { $0 }, collectionName: { id in history.collections.first { $0.id == id }?.name }) }
            let found = Search.run(f.text, in: pool, mode: settings.searchMode).map(\.item)
            return (CLIResponse(ok: true, items: Array(found.prefix(limit)).map { describe($0, in: ordered, history: history) }), .none)
        case "get":
            guard let it = item(r.item) else { return (.fail("No such item."), .none) }
            if it.isSecret { return (.fail("That item is a secret; secrets aren't shared outside the app."), .none) }
            var d = describe(it, in: ordered, history: history)
            d.text = history.complete(it).plainText ?? it.imageText
            return (CLIResponse(ok: true, items: [d], text: d.text ?? it.displayTitle), .none)
        case "add":
            guard let t = r.text, !t.isEmpty else { return (.fail("Nothing to add."), .none) }
            let new = ClipItem(contents: [ClipContent(type: ClipType.plainText, data: Data(t.utf8))])
            guard let added = try? history.add(new) else { return (.fail("The item couldn't be added."), .none) }
            return (CLIResponse(ok: true, items: [describe(added, in: history.ordered, history: history)]), .changed)
        case "copy":
            if let t = r.text { return (.output("copied"), .copyText(t)) }
            guard let it = item(r.item) else { return (.fail("No such item."), .none) }
            return (.output("copied"), .copy(it.id))
        case "paste":
            guard let it = item(r.item) else { return (.fail("No such item."), .none) }
            return (.output("pasted"), .paste(it.id))
        case "delete":
            guard r.item != nil, let it = item(r.item) else { return (.fail("Say which item: a number from the list or #id."), .none) }
            return (.output("deleted"), .delete([it.id]))
        case "pin", "unpin", "save", "unsave":
            guard let it = item(r.item) else { return (.fail("No such item."), .none) }
            var c = it
            switch r.command {
            case "pin":
                guard !it.isPinned else { return (.output("already pinned"), .none) }
                guard (try? history.togglePin(it.id)) != nil else { return (.fail("Every pin letter is in use."), .none) }
                return (.output("pinned"), .changed)
            case "unpin":
                guard it.isPinned else { return (.output("not pinned"), .none) }
                try? history.togglePin(it.id)
                return (.output("unpinned"), .changed)
            default:
                c.saved = r.command == "save"
                try? history.update(c)
                return (.output(c.saved ? "saved" : "not saved"), .changed)
            }
        case "transform":
            guard let name = r.name, let t = TextTransform(rawValue: name) ?? TextTransform.allCases.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame })
            else { return (.fail("Unknown text tool. `gwclip tools` lists them."), .none) }
            guard let input = r.text ?? item(r.item).flatMap({ $0.isSecret ? nil : history.complete($0).plainText }) else { return (.fail("There's no text to work on."), .none) }
            guard let out = t.apply(input) else { return (.fail("Not available for this text."), .none) }
            return (.output(out), .none)
        case "filter":
            guard let name = r.name, let f = settings.textFilters.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame || $0.id.uuidString == name })
            else { return (.fail("Unknown filter. `gwclip filters` lists them."), .none) }
            guard let input = r.text ?? item(r.item).flatMap({ $0.isSecret ? nil : history.complete($0).plainText }) else { return (.fail("There's no text to work on."), .none) }
            switch f.run(input) {
            case .success(let s): return (.output(s), .none)
            case .failure(let e): return (.fail("Step \(e.step + 1): \(e.message)"), .none)
            }
        case "tools":
            return (.output(TextTransform.allCases.map { "\($0.rawValue)\t\($0.title)" }.joined(separator: "\n")), .none)
        case "filters":
            return (.output(settings.textFilters.map(\.name).joined(separator: "\n")), .none)
        default:
            return (.fail("Unknown command “\(r.command)”."), .none)
        }
    }

    static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()

    public static func describe(_ it: ClipItem, in ordered: [ClipItem], history: History) -> CLIItem {
        CLIItem(id: it.id, index: (ordered.firstIndex { $0.id == it.id } ?? -1) + 1, title: it.displayTitle,
                text: it.isSecret ? nil : (it.isComplete ? it.plainText : nil), kind: it.category.rawValue, app: it.application,
                copied: stamp.string(from: it.lastCopiedAt), pinned: it.isPinned, saved: it.saved, secret: it.isSecret, tags: it.tags)
    }

    /// The socket file the app listens on (inside the support folder, readable by this user only).
    public static func socketURL(support: URL) -> URL { support.appendingPathComponent("gwclip.sock") }

    /// Plain-text output for the terminal: one line per item, "index  title".
    public static func format(_ r: CLIResponse, json: Bool) -> String {
        if json {
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return (try? e.encode(r)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        }
        if !r.ok { return "gwclip: " + (r.error ?? "failed") }
        if let items = r.items, r.text == nil || items.count > 1 {
            return items.map { i in
                let title = i.title.replacingOccurrences(of: "\n", with: "⏎").prefix(100)
                return "\(i.index)\t#\(i.id)\t\(i.pinned ? "📌 " : "")\(title)"
            }.joined(separator: "\n")
        }
        return r.text ?? ""
    }
}

/// The client side of the socket, used by `gwclip` (and the self-test).
public enum CLIClient {
    /// Sends one request and waits for the answer (blocks).
    public static func send(_ r: CLIRequest, socket url: URL) -> CLIResponse {
        let s = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return .fail("can't open a socket") }
        defer { close(s) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let p = Array(url.path.utf8CString)
        guard p.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return .fail("the support folder's path is too long") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in p.withUnsafeBytes { raw.copyMemory(from: $0) } }
        let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0 else {
            return .fail("Grabwell Clipboard isn't running, or the command line is switched off (Settings › Advanced).")
        }
        var out = (try? JSONEncoder().encode(r)) ?? Data()
        out.append(10)
        _ = out.withUnsafeBytes { write(s, $0.baseAddress, $0.count) }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = read(s, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
        }
        return (try? JSONDecoder().decode(CLIResponse.self, from: data)) ?? .fail("no answer from the app")
    }
}

// MARK: MCP (row 13.14)

/// A Model Context Protocol server over stdio (JSON-RPC 2.0, one message per line). Every tool call becomes a
/// request to the running app, which refuses unless AI tools are switched on in Settings.
public struct MCPServer {
    public static let protocolVersion = "2025-06-18"
    public var send: (CLIRequest) -> CLIResponse
    public var version: String

    public init(version: String, send: @escaping (CLIRequest) -> CLIResponse) { self.version = version; self.send = send }

    static let tools: [[String: Any]] = [
        tool("list_recent_clips", "List the newest items in the user's clipboard history (secrets are left out).",
             ["limit": ["type": "integer", "description": "How many (default 20)"]], []),
        tool("search_clips", "Search the clipboard history. Supports filters like type:link, app:safari, date:week.",
             ["query": ["type": "string"], "limit": ["type": "integer"]], ["query"]),
        tool("get_clip", "Get the full text of one item, by its number in the list or #id.", ["item": ["type": "string"]], ["item"]),
        tool("add_clip", "Add text to the clipboard history as a new item.", ["text": ["type": "string"]], ["text"]),
        tool("copy_to_clipboard", "Put text, or an existing item (by number or #id), on the clipboard.",
             ["text": ["type": "string"], "item": ["type": "string"]], []),
    ]

    static func tool(_ name: String, _ description: String, _ props: [String: Any], _ required: [String]) -> [String: Any] {
        ["name": name, "description": description, "inputSchema": ["type": "object", "properties": props, "required": required]]
    }

    /// Handles one incoming message; returns the reply, or nil for notifications.
    public func handle(_ message: [String: Any]) -> [String: Any]? {
        let id = message["id"]
        let method = message["method"] as? String ?? ""
        guard let id else { return nil }
        func reply(_ result: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": result] }
        switch method {
        case "initialize":
            return reply(["protocolVersion": MCPServer.protocolVersion, "capabilities": ["tools": [String: Any]()],
                          "serverInfo": ["name": "gwclip", "version": version]])
        case "ping": return reply([:])
        case "tools/list": return reply(["tools": MCPServer.tools])
        case "tools/call":
            let p = message["params"] as? [String: Any] ?? [:]
            let args = p["arguments"] as? [String: Any] ?? [:]
            let name = p["name"] as? String ?? ""
            let limit = (args["limit"] as? Int) ?? (args["limit"] as? Double).map(Int.init)
            let item = (args["item"] as? String) ?? (args["item"] as? Int).map(String.init)
            let req: CLIRequest
            switch name {
            case "list_recent_clips": req = CLIRequest("list", client: "mcp", limit: limit)
            case "search_clips": req = CLIRequest("search", client: "mcp", query: args["query"] as? String ?? "", limit: limit)
            case "get_clip": req = CLIRequest("get", client: "mcp", item: item)
            case "add_clip": req = CLIRequest("add", client: "mcp", text: args["text"] as? String)
            case "copy_to_clipboard": req = CLIRequest("copy", client: "mcp", item: item, text: args["text"] as? String)
            default:
                return ["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "Unknown tool \(name)"]]
            }
            let r = send(req)
            let text = r.ok ? CLIService.format(r, json: r.items != nil && r.text == nil) : (r.error ?? "failed")
            return reply(["content": [["type": "text", "text": text]], "isError": !r.ok])
        default:
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]]
        }
    }

    /// One line in, one line out (nil: nothing to write).
    public func handle(line: String) -> String? {
        guard let data = line.data(using: .utf8), let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let err: [String: Any] = ["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]
            return (try? JSONSerialization.data(withJSONObject: err)).flatMap { String(data: $0, encoding: .utf8) }
        }
        guard let out = handle(msg), let d = try? JSONSerialization.data(withJSONObject: out, options: [.withoutEscapingSlashes]) else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

// MARK: Event hooks (row 18.5)

public enum HookEvent: String, Codable, CaseIterable, Sendable {
    case started, quitting, copied, pasted, deleted, cleared, paused, resumed

    public var title: String {
        switch self {
        case .started: return "The app starts"
        case .quitting: return "The app quits"
        case .copied: return "A copy is kept"
        case .pasted: return "An item is pasted"
        case .deleted: return "Items are deleted"
        case .cleared: return "The history is cleared"
        case .paused: return "Recording pauses"
        case .resumed: return "Recording resumes"
        }
    }
}

/// A shell command run when something happens. It gets details in environment variables and, for copies and
/// pastes of text, the text on standard input (never for secrets).
public struct EventHook: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var event: HookEvent = .copied
    public var command = ""
    public var enabled = true

    public init(event: HookEvent = .copied, command: String = "", enabled: Bool = true) {
        self.event = event; self.command = command; self.enabled = enabled
    }

    /// The variables a hook sees.
    public static func environment(_ event: HookEvent, item: ClipItem?, count: Int? = nil) -> [String: String] {
        var env = ["GWCLIP_EVENT": event.rawValue]
        if let item {
            env["GWCLIP_ITEM_ID"] = String(item.id)
            env["GWCLIP_KIND"] = item.category.rawValue
            env["GWCLIP_APP"] = item.application ?? ""
            env["GWCLIP_SECRET"] = item.isSecret ? "1" : "0"
            if !item.isSecret { env["GWCLIP_TITLE"] = String(item.displayTitle.prefix(200)) }
        }
        if let count { env["GWCLIP_COUNT"] = String(count) }
        return env
    }

    /// Runs the hook's command with zsh (blocks; call it off the main thread).
    public func run(item: ClipItem?, count: Int? = nil, timeout: TimeInterval = 10) -> Result<String, ActionError> {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return .failure(.empty) }
        return ActionRunner.process("/bin/zsh", ["-c", ActionRunner.straightened(cmd)], input: EventHook.input(item: item), timeout: timeout,
                                    environment: EventHook.environment(event, item: item, count: count))
    }

    /// The text given on standard input: the item's text, never a secret's.
    public static func input(item: ClipItem?) -> String {
        guard let item, !item.isSecret else { return "" }
        return item.plainText ?? ""
    }
}

// MARK: Managed settings (row 13.24)

public extension Settings {
    /// Every settings key, as written in the settings file and in a configuration profile.
    static var keyNames: [String] {
        guard let data = try? JSONEncoder().encode(Settings()),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return dict.keys.sorted()
    }

    /// The settings with an organisation's forced values put over them. Values of the wrong type are ignored
    /// (and left out of the returned keys), so a bad profile can't break the app.
    func applyingManaged(_ forced: [String: Any]) -> (Settings, Set<String>) {
        guard !forced.isEmpty, let data = try? JSONEncoder().encode(self),
              var dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (self, []) }
        var applied = Set<String>()
        var result = self
        for (k, v) in forced.sorted(by: { $0.key < $1.key }) where dict.keys.contains(k) {
            var trial = dict
            trial[k] = v is Date ? (v as! Date).timeIntervalSinceReferenceDate : v
            guard JSONSerialization.isValidJSONObject(trial), let json = try? JSONSerialization.data(withJSONObject: trial),
                  let s = try? JSONDecoder().decode(Settings.self, from: json) else { continue }
            dict = trial
            result = s
            applied.insert(k)
        }
        return (result, applied)
    }
}
