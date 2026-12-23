import ClipCore
import Foundation

/// Checks the translations in Localization/ (self-test): every interface string present, placeholders matching.
enum Translations {
    /// Strings shown through L() that are built at run time rather than written as L("…") literals.
    static var dynamicKeys: [String] {
        var k = ClipCore.Category.allCases.map(\.title) + TextTransform.allCases.map(\.title) + Chip.Kind.allCases.map(\.title)
        k += Array(SecretDetector.allKindNames.values) + ["Empty"]
        return Array(Set(k)).sorted()
    }

    /// The source folder holding Localization/. Debug builds know it from their own source path; release builds,
    /// which ship, don't carry that path and look in the current folder instead.
    static let root: URL = {
        #if DEBUG
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        #else
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        #endif
    }()

    static func load(_ name: String) -> Any? {
        (try? Data(contentsOf: root.appendingPathComponent("Localization/\(name).json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }

    static func placeholders(_ s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: #"%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:ll|l|h)?[@dDuUxXoOfeEgGcCsSpaA]"#)
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { (s as NSString).substring(with: $0.range) }
    }

    /// (missing keys, keys whose placeholders differ) for a language.
    static func check(_ lang: String) -> ([String], [String]) {
        let keys = Set((load("strings") as? [String]) ?? []).union(dynamicKeys)
        guard let table = load(lang) as? [String: String] else { return (Array(keys), []) }
        let missing = keys.filter { table[$0] == nil }.sorted()
        let broken = keys.filter { k in table[k].map { placeholders($0) != placeholders(k) } ?? false }.sorted()
        return (missing, broken)
    }
}
