import AppKit
import ClipCore
import CryptoKit
import LocalAuthentication
import Security

/// The history file's encryption key, kept in the login Keychain.
enum KeyStore {
    static let service = "app.grabwell.clipboard.history-key"

    /// The key, made on first use. Nil when the Keychain refuses (the history is then kept in memory only).
    static func historyKey() -> SymmetricKey? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: "history", kSecReturnData as String: true]
        var out: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let d = out as? Data, d.count == 32 {
            return SymmetricKey(data: d)
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecAttrAccount as String: "history", kSecValueData as String: data,
                                  kSecAttrLabel as String: "Grabwell Clipboard history key",
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? key : nil
    }
}

/// Touch ID or the Mac's password before a secret is shown or pasted; one success covers the next 30 seconds.
enum Auth {
    private static var lastSuccess: Date?
    static let grace: TimeInterval = 30

    static func run(_ reason: String, done: @escaping (Bool) -> Void) {
        if System.selfTest { System.record("auth"); done(true); return }
        if let t = lastSuccess, Date().timeIntervalSince(t) < grace { done(true); return }
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { done(true); return }   // no way to ask
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async {
                if ok { lastSuccess = Date() }
                done(ok)
            }
        }
    }
}

/// Whether the screen is probably being shared or recorded: a known recording or sharing app (or its sharing
/// helper) is running. macOS offers no general signal, so this is a best guess; our windows are also kept out
/// of captures altogether (Settings › Privacy).
enum ScreenShare {
    static let bundleIDs: Set<String> = [
        "com.obsproject.obs-studio", "com.loom.desktop", "so.screen.screen-studio", "com.timpler.screenstudio",
        "com.telestream.screenflow10", "com.telestream.screenflow", "com.techsmith.camtasia2023", "com.techsmith.camtasia2024",
        "com.cisco.webexmeetingsapp", "com.cisco.webex.webexmta",
    ]
    static let processNames: Set<String> = ["CptHost", "caphost", "aomhost", "Webex Sharing", "CleanShot X Recorder"]
    /// The self-test sets this.
    static var forced: Bool?

    static var isActive: Bool {
        if let forced { return forced }
        if System.selfTest { return false }
        return NSWorkspace.shared.runningApplications.contains {
            ($0.bundleIdentifier.map(bundleIDs.contains) ?? false) || processNames.contains($0.localizedName ?? "")
                || processNames.contains($0.executableURL?.lastPathComponent ?? "")
        }
    }
}

/// Services › Copy as Secret: copies the selected text already concealed and keeps it masked in the history.
final class SecretService: NSObject {
    let model: AppModel
    init(model: AppModel) { self.model = model }

    @objc func copyAsSecret(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let text = pboard.string(forType: .string), !text.isEmpty else {
            error.pointee = L("No text selected.") as NSString
            return
        }
        model.copyAsSecret(text)
    }

    /// `--copy-secret`: reads text from standard input and puts it on the clipboard concealed (for scripts).
    static func commandLine() -> Int32 {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) else {
            FileHandle.standardError.write(Data("Input isn't UTF-8 text.\n".utf8)); return 2
        }
        let trimmed = text.hasSuffix("\n") ? String(text.dropLast()) : text
        guard !trimmed.isEmpty else { FileHandle.standardError.write(Data("Nothing to copy.\n".utf8)); return 1 }
        Clipboard().write(secretText: trimmed)
        return 0
    }
}
