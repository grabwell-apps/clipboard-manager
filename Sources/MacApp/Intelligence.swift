import AppKit
import ClipCore
import CoreSpotlight
#if canImport(FoundationModels)
import FoundationModels
#endif
import UniformTypeIdentifiers

/// A language model that answers a prompt (Apple's on-device model, or a stand-in for the self-test).
protocol LanguageEngine: AnyObject {
    /// Nil when it can be used; else why not, in the user's words.
    var unavailableReason: String? { get }
    func respond(instructions: String, prompt: String, done: @escaping (Result<String, Error>) -> Void)
}

enum Intelligence {
    /// Apple Intelligence on this Mac (Apple silicon, macOS 26+); the self-test puts a stand-in here.
    static var engine: LanguageEngine = AppleEngine()
    static var available: Bool { engine.unavailableReason == nil }

    struct Failure: LocalizedError { let errorDescription: String? }
}

final class AppleEngine: LanguageEngine {
    var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return L("This Mac can't run Apple Intelligence (it needs Apple silicon).")
            case .unavailable(.appleIntelligenceNotEnabled): return L("Turn on Apple Intelligence in System Settings › Apple Intelligence & Siri.")
            case .unavailable(.modelNotReady): return L("Apple Intelligence is still getting ready (downloading). Try again later.")
            default: return L("Apple Intelligence isn't available right now.")
            }
        }
        #endif
        return L("Apple Intelligence needs macOS 26 or later.")
    }

    func respond(instructions: String, prompt: String, done: @escaping (Result<String, Error>) -> Void) {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), unavailableReason == nil {
            Task {
                do {
                    let session = LanguageModelSession(instructions: instructions)
                    let r = try await session.respond(to: prompt)
                    let text = r.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    await MainActor.run { done(.success(text)) }
                } catch {
                    await MainActor.run { done(.failure(error)) }
                }
            }
            return
        }
        #endif
        done(.failure(Intelligence.Failure(errorDescription: unavailableReason)))
    }
}

// MARK: Rewrites and summaries (rows 8.10, 8.11)

enum Rewrite: String, CaseIterable, Identifiable {
    case summarize, keyPoints, proofread, professional, friendly, shorten
    var id: String { rawValue }
    var title: String {
        switch self {
        case .summarize: return L("Summarize")
        case .keyPoints: return L("Key Points")
        case .proofread: return L("Proofread")
        case .professional: return L("Make Professional")
        case .friendly: return L("Make Friendly")
        case .shorten: return L("Shorten")
        }
    }
    var instruction: String {
        switch self {
        case .summarize: return "Summarize the user's text in a short paragraph. Reply with the summary only."
        case .keyPoints: return "List the key points of the user's text as short bullet lines starting with \"• \". Reply with the list only."
        case .proofread: return "Correct spelling, grammar and punctuation in the user's text without changing its meaning or tone. Reply with the corrected text only."
        case .professional: return "Rewrite the user's text in a clear, professional tone. Keep the meaning and the language. Reply with the rewritten text only."
        case .friendly: return "Rewrite the user's text in a warm, friendly tone. Keep the meaning and the language. Reply with the rewritten text only."
        case .shorten: return "Rewrite the user's text to be much shorter while keeping what matters. Reply with the shorter text only."
        }
    }

    func run(_ text: String, done: @escaping (Result<String, Error>) -> Void) {
        Intelligence.engine.respond(instructions: instruction, prompt: String(text.prefix(12_000)), done: done)
    }
}

enum Summaries {
    /// Items this long get a summary by themselves when copied; shorter ones from 300 characters get a TL;DR button.
    static let automaticLength = 1200
    static let buttonLength = 300

    static func wanted(_ item: ClipItem) -> Bool {
        !item.isSecret && item.category != .code && (item.plainText?.count ?? 0) >= buttonLength
    }

    static func make(_ text: String, done: @escaping (String?) -> Void) {
        Intelligence.engine.respond(instructions: "Write a one-line summary (TL;DR) of the user's text, at most 20 words, in the text's language. Reply with the line only.",
                                    prompt: String(text.prefix(12_000))) { r in
            done((try? r.get()).map { $0.split(whereSeparator: \.isNewline).first.map(String.init) ?? $0 })
        }
    }
}

extension AppModel {
    /// Makes (or remakes) an item's one-line summary and stores it.
    func summarize(_ item: ClipItem, done: @escaping (Bool) -> Void = { _ in }) {
        guard let text = history.complete(item).plainText else { return done(false) }
        Summaries.make(text) { [weak self] s in
            guard let self, let s, !s.isEmpty else { return done(false) }
            self.change(item.id) { $0.summary = s }
            done(true)
        }
    }

    /// Called for each new item: a summary for long text when summaries are on.
    func summarizeIfLong(_ item: ClipItem) {
        guard settings.autoSummaries, Intelligence.available, Summaries.wanted(item),
              (item.plainText?.count ?? 0) >= Summaries.automaticLength else { return }
        summarize(item)
    }
}

// MARK: Ask your clips (row 5.11)

struct AskAnswer {
    var answer: String?
    var failure: String?
    /// Matching clips, best first (the ones the answer used come first).
    var clips: [ClipItem]
    var used: Set<Int64>
}

enum Ask {
    static let stopWords: Set<String> = ["the", "a", "an", "my", "me", "i", "is", "was", "what", "whats", "what's", "where", "which", "who",
                                         "when", "how", "of", "for", "to", "in", "on", "at", "and", "or", "did", "do", "does", "that",
                                         "this", "it", "copied", "copy", "clip", "clips", "find", "show", "give", "last", "please", "from"]

    static func words(_ q: String) -> [String] {
        q.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 2 && !stopWords.contains($0) }
    }

    /// Clips that share words with the question, best first; secrets are never included.
    static func candidates(_ question: String, in items: [ClipItem], limit: Int = 40) -> [ClipItem] {
        let w = words(question)
        let pool = items.filter { !$0.isSecret }
        guard !w.isEmpty else { return Array(pool.prefix(limit)) }
        let scored: [(ClipItem, Int)] = pool.compactMap { it in
            let hay = (Search.haystack(it) as String).lowercased()
            let score = w.reduce(0) { $0 + (hay.contains($1) ? 2 : 0) + (hay.contains(" " + $1 + " ") ? 1 : 0) }
            return score > 0 ? (it, score) : nil
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.lastCopiedAt > $1.0.lastCopiedAt }.prefix(limit).map(\.0)
    }

    static func prompt(_ question: String, _ clips: [ClipItem]) -> String {
        var p = "Clips:\n"
        for (i, c) in clips.enumerated() {
            let text = (c.plainText ?? c.imageText ?? c.displayTitle).replacingOccurrences(of: "\n", with: " ")
            p += "[\(i + 1)] " + String(text.prefix(300)) + "\n"
        }
        return p + "\nQuestion: " + question
    }

    static let instructions = """
        You answer questions about the user's copied clips. Use only the clips given. Reply with one short line that answers \
        the question; if the clips don't answer it, say so in one line. Then on a new line write "CLIPS:" followed by the \
        numbers of the clips you used, separated by commas.
        """

    /// Parses "answer\nCLIPS: 2, 5" into the answer and the clip numbers (1-based).
    static func parse(_ reply: String) -> (String, [Int]) {
        var answer: [String] = []
        var numbers: [Int] = []
        for line in reply.split(whereSeparator: \.isNewline).map(String.init) {
            if line.uppercased().hasPrefix("CLIPS:") {
                numbers = line.dropFirst(6).components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty { answer.append(line) }
        }
        return (answer.joined(separator: " ").trimmingCharacters(in: .whitespaces), numbers)
    }

    static func run(_ question: String, model: AppModel, done: @escaping (AskAnswer) -> Void) {
        let clips = candidates(question, in: model.items)
        guard Intelligence.available else {
            return done(AskAnswer(answer: nil, failure: Intelligence.engine.unavailableReason, clips: clips, used: []))
        }
        guard !clips.isEmpty else { return done(AskAnswer(answer: L("No clips match those words."), failure: nil, clips: [], used: [])) }
        let shown = Array(clips.prefix(20))
        Intelligence.engine.respond(instructions: instructions, prompt: prompt(question, shown)) { r in
            switch r {
            case .success(let reply):
                let (answer, nums) = parse(reply)
                let used = nums.compactMap { shown.indices.contains($0 - 1) ? shown[$0 - 1] : nil }
                let rest = clips.filter { c in !used.contains { $0.id == c.id } }
                done(AskAnswer(answer: answer, failure: nil, clips: used + rest, used: Set(used.map(\.id))))
            case .failure(let e):
                done(AskAnswer(answer: nil, failure: e.localizedDescription, clips: clips, used: []))
            }
        }
    }
}

// MARK: Spotlight (row 5.12)

/// Puts clips in macOS Spotlight when the user turns it on. Code, secrets and pictures without text are never
/// indexed; turning it off removes everything.
final class SpotlightIndex {
    static let domain = "app.grabwell.clipboard.clips"
    private let index = CSSearchableIndex(name: "GrabwellClipboard")
    private var indexed: [Int64: String] = [:]
    private var enabled = false
    /// What the self-test sees instead of the real index.
    private(set) var recorded: (added: Int, removed: Int, wiped: Int) = (0, 0, 0)

    static func eligible(_ item: ClipItem) -> Bool {
        !item.isSecret && item.category != .code && !item.displayTitle.isEmpty
    }

    /// Brings the index in line with the history (cheap when nothing changed).
    func sync(_ items: [ClipItem], on: Bool) {
        if !on {
            if enabled || !indexed.isEmpty { wipe() }
            enabled = false
            return
        }
        enabled = true
        var want: [Int64: String] = [:]
        var byID: [Int64: ClipItem] = [:]
        for it in items where Self.eligible(it) {
            want[it.id] = it.displayTitle + "\u{1}" + (it.summary ?? "") + "\u{1}" + "\(it.lastCopiedAt.timeIntervalSinceReferenceDate)"
            byID[it.id] = it
        }
        let changed = want.filter { indexed[$0.key] != $0.value }.map(\.key)
        let gone = indexed.keys.filter { want[$0] == nil }
        indexed = want
        if !changed.isEmpty {
            let entries = changed.compactMap { byID[$0] }.map(entry)
            recorded.added += entries.count
            if !System.selfTest { index.indexSearchableItems(entries) }
        }
        if !gone.isEmpty {
            recorded.removed += gone.count
            if !System.selfTest { index.deleteSearchableItems(withIdentifiers: gone.map(String.init)) }
        }
    }

    func wipe() {
        indexed = [:]
        recorded.wiped += 1
        if !System.selfTest { index.deleteAllSearchableItems() }
    }

    private func entry(_ it: ClipItem) -> CSSearchableItem {
        let a = CSSearchableItemAttributeSet(contentType: .text)
        a.title = String(it.displayTitle.prefix(120))
        let body = it.plainText ?? it.imageText ?? ""
        a.contentDescription = it.summary ?? String(body.prefix(300))
        a.textContent = String(body.prefix(5000))
        a.keywords = it.tags
        a.contentModificationDate = it.lastCopiedAt
        return CSSearchableItem(uniqueIdentifier: String(it.id), domainIdentifier: Self.domain, attributeSet: a)
    }
}

// MARK: Currency rates (row 8.8, optional and off by default: it uses the network)

enum CurrencyRates {
    static let key = "currencyRates"
    /// ECB reference rates through a free service with no account; fetched at most once a day while switched on.
    static let source = URL(string: "https://api.frankfurter.app/latest")!

    static func cached(_ defaults: UserDefaults) -> Solver.Rates? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Solver.Rates.self, from: $0) }
    }

    static func refreshIfOld(_ defaults: UserDefaults, done: @escaping () -> Void = {}) {
        if System.selfTest { return }
        let today = Date().formatted(.iso8601.year().month().day())
        if let c = cached(defaults), c.date >= Calendar.current.date(byAdding: .day, value: -3, to: Date())!.formatted(.iso8601.year().month().day()),
           defaults.string(forKey: key + ".checked") == today { return }
        URLSession.shared.dataTask(with: URLRequest(url: source, timeoutInterval: 15)) { data, _, _ in
            struct Reply: Decodable { let base: String; let date: String; let rates: [String: Double] }
            guard let data, let r = try? JSONDecoder().decode(Reply.self, from: data) else { return }
            let rates = Solver.Rates(base: r.base, rates: r.rates, date: r.date)
            DispatchQueue.main.async {
                defaults.set(try? JSONEncoder().encode(rates), forKey: key)
                defaults.set(today, forKey: key + ".checked")
                done()
            }
        }.resume()
    }
}
