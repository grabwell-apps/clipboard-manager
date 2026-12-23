import AppKit
import ClipCore
import Combine
import SwiftUI

struct AboutView: View {
    var updates: Updates?
    var model: AppModel?
    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage()).resizable().frame(width: 96, height: 96)
            Text("Grabwell Clipboard").font(.title2.bold())
            Text(String(format: L("Version %@"), Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"))
                .foregroundStyle(.secondary)
            Text(L("A free clipboard history for your Mac. Everything stays on this Mac."))
                .multilineTextAlignment(.center)
            Text(Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "© 2026 Grabwell Utilities")
                .font(.caption).foregroundStyle(.secondary)
            if let home = Bundle.main.object(forInfoDictionaryKey: "AppHomePage") as? String, let url = URL(string: home), !home.isEmpty {
                Button(L("Website and feedback")) { System.open(url) }.buttonStyle(.link)
            }
            if let updates, let model { UpdateBox(updates: updates, model: model) }
        }
        .padding(24)
        .frame(width: 340)
    }
}

