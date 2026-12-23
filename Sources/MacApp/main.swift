import AppKit
import ClipCore
import CoreSpotlight

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: AppController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(target: self)
        // Row 13.27: a second copy of the app steps aside.
        if SecondCopy.check() { NSApp.terminate(nil); return }
        guard let model = AppPaths.openModel() else { NSApp.terminate(nil); return }
        let c = AppController(model: model, storeURL: model.settings.memoryOnlyHistory ? nil : AppPaths.storeURL)
        controller = c
        c.start()
    }

    /// Opening the app again (Finder, Spotlight, Dock) while it runs toggles the popup, so it's reachable
    /// even with the menu bar icon hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.popup.toggle()
        return false
    }

    /// Row 16.12: Ask before quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        controller?.shouldQuit() == false ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) { controller?.model.willQuit(); controller?.cli.stop() }

    /// A clip opened from Spotlight.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let id = (userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String).flatMap(Int64.init) else { return false }
        controller?.openFromSpotlight(id)
        return true
    }

    @objc func showSettings(_ sender: Any?) { controller?.showSettings() }
    @objc func showAbout(_ sender: Any?) { controller?.showAbout() }
}

/// A main menu, so text fields in our windows get ⌘C, ⌘V, ⌘Z and friends.
enum MainMenu {
    static func make(target: AppDelegate) -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu()
        app.addItem(withTitle: L("About Grabwell Clipboard"), action: #selector(AppDelegate.showAbout(_:)), keyEquivalent: "").target = target
        app.addItem(.separator())
        app.addItem(withTitle: L("Settings…"), action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",").target = target
        app.addItem(.separator())
        app.addItem(withTitle: L("Hide Grabwell Clipboard"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: L("Quit Grabwell Clipboard"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: L("Edit"))
        edit.addItem(withTitle: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: L("Window"))
        window.addItem(withTitle: L("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = window
        main.addItem(windowItem)
        return main
    }
}

let app = NSApplication.shared
if CommandLine.arguments.contains("--copy-secret") {
    exit(SecretService.commandLine())
}
if CommandLine.arguments.contains("--selftest") {
    System.selfTest = true
    app.setActivationPolicy(.prohibited)
    let failures = SelfTest.run()
    exit(failures == 0 ? 0 : 1)
}
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    System.selfTest = true
    app.setActivationPolicy(.prohibited)
    Snapshot.run(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
