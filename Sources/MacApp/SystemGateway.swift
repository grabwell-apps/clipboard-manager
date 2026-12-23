import AppKit
import ApplicationServices
import UserNotifications

/// Everything that reaches outside the app: pressing ⌘V in another app, opening System Settings or a web page,
/// sounds, notifications and alerts. While the self-test runs it only records what would have happened, so tests
/// never touch the user's Mac.
enum System {
    static var selfTest = false
    static private(set) var recorded: [String] = []
    static func record(_ s: String) { recorded.append(s) }
    static func resetRecorded() { recorded = [] }

    /// Sends ⌘V to the app in front (our popup never takes focus from it). Needs Accessibility.
    static func pressPaste() {
        if selfTest { return record("paste") }
        let src = CGEventSource(stateID: .combinedSessionState)
        // Key code 9 is V on every layout's physical position; the event flags make it ⌘V.
        let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cgSessionEventTap); up?.post(tap: .cgSessionEventTap)
    }

    static var accessibilityGranted: Bool { selfTest ? true : AXIsProcessTrusted() }

    /// Shows macOS's own Accessibility request (adds the app to the list, switched off, and opens the pane).
    static func requestAccessibility() {
        if selfTest { return record("request accessibility") }
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    enum Pane: String {
        case accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case privacy = "x-apple.systempreferences:com.apple.preference.security"
        case pasteboard = "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard"
        case notifications = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        case loginItems = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    }

    static func open(_ pane: Pane) {
        if selfTest { return record("open \(pane)") }
        if let url = URL(string: pane.rawValue) { NSWorkspace.shared.open(url) }
    }

    static func open(_ url: URL) {
        if selfTest { return record("open \(url.absoluteString)") }
        NSWorkspace.shared.open(url)
    }

    static func play(_ name: String) {
        if selfTest { return record("sound \(name)") }
        NSSound(named: NSSound.Name(name))?.play()
    }

    static func notify(title: String, body: String) {
        if selfTest { return record("notify \(title)") }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = String(body.prefix(200))
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    /// Asks a question with buttons; returns the index of the button chosen (0 = first). The self-test answers 0.
    @discardableResult
    static func ask(_ message: String, info: String = "", buttons: [String], suppression: String? = nil,
                    suppressed: ((Bool) -> Void)? = nil) -> Int {
        if selfTest { record("ask \(message)"); return 0 }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        for b in buttons { alert.addButton(withTitle: b) }
        if let suppression { alert.showsSuppressionButton = true; alert.suppressionButton?.title = suppression }
        NSApp.activate(ignoringOtherApps: true)
        let r = alert.runModal()
        suppressed?(alert.suppressionButton?.state == .on)
        return r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    static func tell(_ message: String, info: String = "") { ask(message, info: info, buttons: [L("OK")]) }
}

/// Interface text. Every visible string goes through here so a String Catalog can translate it later (M8).
func L(_ s: String) -> String { NSLocalizedString(s, comment: "") }
