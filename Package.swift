// swift-tools-version:5.10
import PackageDescription

// Target names are neutral on purpose: the product name lives only in app.env.
let package = Package(
    name: "GrabwellClipboard",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacApp", targets: ["MacApp"]), .executable(name: "ClipCLI", targets: ["ClipCLI"])],
    targets: [
        // Clipboard history logic with no interface: items, capture rules, search, storage, settings.
        .target(name: "ClipCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "ClipCoreTests", dependencies: ["ClipCore"]),
        // The menu bar app.
        .executableTarget(name: "MacApp", dependencies: ["ClipCore"]),
        // The command-line tool and MCP server (bundled in the app as gwclip).
        .executableTarget(name: "ClipCLI", dependencies: ["ClipCore"]),
    ]
)
