import ClipCore
import Darwin
import Foundation

// gwclip: the command-line tool for Grabwell Clipboard (row 13.13), and its MCP server for AI tools (row 13.14).
// It talks to the running app through a socket in the app's support folder; nothing goes over the network.

let help = """
usage: gwclip [--json] <command> [arguments]

  list [N]                  the newest N items (20)
  search WORDS…             search, with filters like type:link app:safari date:week
  get [N | #id]             print an item's text (the newest when not given)
  copy [N | #id]            put an item on the clipboard; `copy -` copies standard input
  paste [N | #id]           paste an item into the app in front
  add [TEXT…]               add text as a new item (standard input when no text)
  delete N | #id            delete an item (Undo in the app brings it back)
  pin | unpin | save | unsave N | #id
  transform TOOL [TEXT…]    run a text tool (standard input, or the newest item); `gwclip tools` lists them
  filter NAME [TEXT…]       run one of your filters; `gwclip filters` lists them
  status                    how many items, and whether recording is on
  mcp                       run as an MCP server on standard input/output (for AI tools)

N is a place in the list (1 = newest), #id an item's id. Switch the command line on in
Grabwell Clipboard › Settings › Advanced.
"""

func supportDirectory() -> URL {
    if let custom = ProcessInfo.processInfo.environment["GRABWELL_CLIPBOARD_SUPPORT_DIR"] { return URL(fileURLWithPath: custom) }
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return base.appendingPathComponent("Grabwell Clipboard", isDirectory: true)
}

func send(_ r: CLIRequest) -> CLIResponse { CLIClient.send(r, socket: CLIService.socketURL(support: supportDirectory())) }

func stdinText() -> String? {
    guard isatty(0) == 0 else { return nil }
    let d = FileHandle.standardInput.readDataToEndOfFile()
    guard !d.isEmpty else { return nil }
    var s = String(decoding: d, as: UTF8.self)
    if s.hasSuffix("\n") { s.removeLast() }
    return s
}

var args = Array(CommandLine.arguments.dropFirst())
var json = false
if let i = args.firstIndex(of: "--json") { json = true; args.remove(at: i) }
guard let command = args.first else { print(help); exit(0) }
let rest = Array(args.dropFirst())
let joined = rest.isEmpty ? nil : rest.joined(separator: " ")

func finish(_ r: CLIRequest) -> Never {
    let resp = send(r)
    let text = CLIService.format(resp, json: json)
    if resp.ok { if !text.isEmpty { print(text) } } else { FileHandle.standardError.write(Data((text + "\n").utf8)) }
    exit(resp.ok ? 0 : 1)
}

switch command {
case "help", "-h", "--help": print(help)
case "mcp":
    let server = MCPServer(version: "1") { send($0) }
    while let line = readLine(strippingNewline: true) {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
        if let out = server.handle(line: line) { print(out); fflush(stdout) }
    }
case "list": finish(CLIRequest("list", limit: rest.first.flatMap(Int.init)))
case "search": finish(CLIRequest("search", query: joined ?? ""))
case "get", "paste", "delete", "pin", "unpin", "save", "unsave": finish(CLIRequest(command, item: rest.first))
case "copy":
    if rest.first == "-" { finish(CLIRequest("copy", text: stdinText() ?? "")) }
    finish(CLIRequest("copy", item: rest.first))
case "add": finish(CLIRequest("add", text: joined ?? stdinText()))
case "transform", "filter":
    guard let name = rest.first else { FileHandle.standardError.write(Data("gwclip: say which \(command == "filter" ? "filter" : "tool")\n".utf8)); exit(64) }
    let text = rest.count > 1 ? rest.dropFirst().joined(separator: " ") : stdinText()
    finish(CLIRequest(command, text: text, name: name))
case "tools", "filters", "status": finish(CLIRequest(command))
default:
    FileHandle.standardError.write(Data("gwclip: unknown command “\(command)”\n\n\(help)\n".utf8))
    exit(64)
}
