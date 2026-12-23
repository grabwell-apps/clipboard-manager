import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M7: the clipboard log (chips, readers, leaks, saving), key tracking, and shell history scan, scrub and hooks.
    static func runM7(model: AppModel, controller: AppController, clip: Clipboard) {
        let pb = clip.pasteboard
        var now = Date()
        model.clock = { now }
        func step(_ s: TimeInterval = 5) { now = now.addingTimeInterval(s) }
        func put(_ text: String, marker: String? = nil) {
            pb.clearContents(); pb.setString(text, forType: .string)
            if let marker { pb.setData(Data(), forType: NSPasteboard.PasteboardType(marker)) }
        }
        func copy(_ text: String, marker: String? = nil) { put(text, marker: marker); model.tick() }
        model.clearLog()
        let book = model.logBook

        step(); copy("first entry for the log")
        let e = book.entries.first
        check(e?.kind == "text" && e?.app == "app.grabwell.selftest" && e?.length == 23 && e?.preview == nil, "a change is logged with app, kind and length, no text")
        model.settings.logPreviews = true
        step(); copy("now with a preview")
        check(book.entries.first?.preview == "now with a preview", "Show text keeps a preview")
        step(); copy("ghp_" + String(repeating: "Lm4nB7", count: 6))
        check(book.entries.first?.flags.contains(.secret) == true && book.entries.first?.preview == nil && book.entries.first?.secretKind != nil,
              "a secret is logged as SECRET with its kind and no text")
        model.settings.logPreviews = false
        step(); copy("from a password manager", marker: CaptureRules.privateMarkers[0])
        check(book.entries.first?.flags.contains(.concealed) == true, "a concealed copy gets CONCEALED")
        step(); put("one"); put("two"); put("three"); model.tick()
        check(book.entries.first?.flags.contains(.missed) == true && book.entries.first?.missed == 2, "changes between checks show MISSED #n")
        step(); copy("burst a"); step(0.5); copy("burst b"); step(0.5); copy("burst c")
        check(book.entries.prefix(3).allSatisfy { $0.flags.contains(.burst) }, "three changes within 2 s are a BURST")
        step(); copy("first entry for the log")
        check(book.entries.first?.flags.contains(.restore) == true && book.entries.first?.restoredFrom != nil, "the same content again is a RESTORE")
        step(); model.scheduleAutoClear(); model.runAutoClear()
        check(book.entries.first?.flags.contains(.cleared) == true, "an auto-clear is logged as CLEARED")

        model.settings.trackKeys = true
        step(); model.lastCopyKeyAt = now; copy("copied by hand")
        check(book.entries.first?.flags.contains(.you) == true, "a copy right after ⌘C is YOU")
        step(10); copy("written by an app")
        check(book.entries.first?.flags.contains(.programmatic) == true, "a copy without ⌘C is PROGRAMMATIC")
        model.logPaste(app: "com.apple.TextEdit")
        check(book.entries.first?.flags.contains(.paste) == true, "⌘V is logged")
        model.settings.trackKeys = false

        // Readers and leaks.
        step(); copy("secret again", marker: CaptureRules.privateMarkers[0])
        step(1); model.noteReader("com.example.reader")
        check(book.entries.first?.readers == ["com.example.reader"] && book.leaks.first?.id == book.entries.first?.id, "an app opening the clipboard right after is listed, and a concealed copy shows under Leaks")
        step(30); model.noteReader("com.example.late")
        check(!book.entries.contains { $0.readers.contains("com.example.late") }, "apps opening it much later aren't listed")
        check(ServiceLogWatcher.peerPID("… name=com.apple.pasteboard.1.peer[12711].0x76b108a080") == 12711, "the pasteboard service's log lines are read")

        let saved = (try? model.history.store.loadLog()) ?? []
        check(saved.count == book.entries.count && saved.first?.flags == book.entries.first?.flags, "the log is saved in the history file")
        check(book.entries.filter { LogFilter.matches($0, query: "", flags: [.secret], appName: AppIcons.name) }.count == 1, "chips filter the log")
        let st = controller.logState
        st.query = "TextEdit"
        check(st.rows.count == 1, "the log can be searched by app")
        st.query = ""
        model.clearLog()
        check(book.entries.isEmpty && ((try? model.history.store.loadLog()) ?? []).isEmpty, "Delete the Log empties it")
        model.settings.logEnabled = false
        step(); copy("not logged")
        check(book.entries.isEmpty, "with the log off nothing is logged")
        model.settings.logEnabled = true

        // Shell history in a scratch home folder.
        let home = controller.shellHome
        try? FileManager.default.removeItem(at: home)
        try? FileManager.default.createDirectory(at: home.appendingPathComponent(".config/fish"), withIntermediateDirectories: true)
        let token = "ghp_" + String(repeating: "Tr5yU8", count: 6)
        try? Data(": 1700000000:0;ls -la\n: 1700000001:0;export GITHUB_TOKEN=\(token)\n: 1700000002:0;git status\n".utf8)
            .write(to: home.appendingPathComponent(".zsh_history"))
        try? Data("- cmd: mysql -u root --password=hunter2hunter2\n  when: 1700000000\n- cmd: ls\n  when: 1700000001\n".utf8)
            .write(to: home.appendingPathComponent(".config/fish/fish_history"))
        let shell = controller.shellState
        shell.scan()
        check(shell.total == 2 && shell.reports.count == 2, "shell history files are scanned for secrets")
        check(shell.reports.allSatisfy { r in r.findings.allSatisfy { !$0.masked.contains("hunter2hunter2") && !$0.masked.contains(token) } }, "findings are shown masked")
        let removed = shell.scrubAll()
        let zsh = (try? String(contentsOf: home.appendingPathComponent(".zsh_history"), encoding: .utf8)) ?? ""
        let fish = (try? String(contentsOf: home.appendingPathComponent(".config/fish/fish_history"), encoding: .utf8)) ?? ""
        let backups = ((try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []).filter { $0.contains(".grabwell-backup-") }
        check(removed == 2 && !zsh.contains(token) && zsh.contains("git status") && fish == "- cmd: ls\n  when: 1700000001\n" && backups.count == 1,
              "Scrub removes those commands and keeps a backup next to each file")
        check(shell.total == 0, "a scan after scrubbing finds nothing")

        try? Data("alias ll='ls -l'\n".utf8).write(to: home.appendingPathComponent(".zshrc"))
        try? shell.files.install(.zsh)
        let rc = (try? String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)) ?? ""
        check(shell.files.isInstalled(.zsh) && rc.hasPrefix("alias ll='ls -l'\n") && FileManager.default.fileExists(atPath: home.appendingPathComponent(ShellHistory.Shell.zsh.hookFile).path),
              "Install adds the hook to .zshrc and keeps what was there")
        try? shell.files.install(.zsh)
        let again = (try? String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)) ?? ""
        check(again.components(separatedBy: "Grabwell Clipboard shell hook >>>").count == 2, "installing twice doesn't add it twice")
        try? shell.files.uninstall(.zsh)
        check((try? String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)) == "alias ll='ls -l'\n" && !shell.files.isInstalled(.zsh),
              "Remove takes the hook out and leaves the file as it was")
        try? FileManager.default.removeItem(at: home)

        let host = NSHostingController(rootView: LogWindowView(state: st))
        check(host.sizeThatFits(in: CGSize(width: 640, height: 100_000)).width <= 640, "the log window fits 640 points")
        model.clock = { Date() }
    }
}
