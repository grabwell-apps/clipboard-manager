import AppKit
import ClipCore
import SwiftUI

/// A stand-in for Apple Intelligence: answers at once with what the test sets.
final class FakeEngine: LanguageEngine {
    var unavailableReason: String?
    var reply: (String, String) -> String
    private(set) var prompts: [String] = []
    init(unavailable: String? = nil, reply: @escaping (String, String) -> String = { _, _ in "" }) {
        unavailableReason = unavailable
        self.reply = reply
    }
    func respond(instructions: String, prompt: String, done: @escaping (Result<String, Error>) -> Void) {
        guard unavailableReason == nil else { return done(.failure(Intelligence.Failure(errorDescription: unavailableReason))) }
        prompts.append(prompt)
        done(.success(reply(instructions, prompt)))
    }
}

extension SelfTest {
    /// M6: summaries, rewrites, Ask your clips, Solve, checklists, Spotlight.
    static func runM6(model: AppModel, controller: AppController, clip: Clipboard) {
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); model.tick() }
        try? model.history.clear(includingPinned: true)
        let engine = FakeEngine { instructions, prompt in
            if instructions.contains("TL;DR") { return "A long note about the release plan." }
            if instructions.contains("Correct spelling") { return "Their house is over there." }
            if instructions.contains("copied clips") {
                // Cites the clip holding the password, by its number in the prompt.
                let n = prompt.split(separator: "\n").first { $0.contains("Tiger") }.flatMap { $0.dropFirst().split(separator: "]").first }.map(String.init) ?? "0"
                return "The wifi password is Tiger-Lily-42.\nCLIPS: " + n
            }
            return "?"
        }
        Intelligence.engine = engine

        let long = String(repeating: "The release plan moves the launch to Friday and the review to Monday. ", count: 20)
        copy(long)
        check(model.items.first?.summary == "A long note about the release plan.", "long text gets a one-line summary when copied")
        copy(String(repeating: "Medium text that is worth a summary button. ", count: 10))
        check(model.items.first?.summary == nil && Summaries.wanted(model.items.first!), "medium text gets a TL;DR button instead")
        model.summarize(model.items.first!)
        check(model.items.first?.summary != nil, "TL;DR makes the summary on request")
        model.settings.autoSummaries = false
        copy(long + " Again.")
        check(model.items.first?.summary == nil, "automatic summaries can be turned off")
        model.settings.autoSummaries = true
        check(Search.run("release plan", in: model.items, mode: .exact).count >= 1, "summaries are searchable")

        var rewritten: String?
        Rewrite.proofread.run("Thier house is over their.") { rewritten = try? $0.get() }
        check(rewritten == "Their house is over there.", "Proofread rewrites the text")

        // Ask your clips.
        copy("Guest network: CafeGuest")
        copy("wifi password Tiger-Lily-42")
        copy("ghp_" + String(repeating: "Zx7cV9", count: 6))
        var answer: AskAnswer?
        Ask.run("what's the wifi password?", model: model) { answer = $0 }
        check(answer?.answer == "The wifi password is Tiger-Lily-42." && answer?.clips.first?.plainText == "wifi password Tiger-Lily-42",
              "Ask answers in one line with the clip it used first")
        check(!(engine.prompts.last ?? "").contains("ghp_"), "secrets are never sent to the model")
        let st = controller.askState
        st.question = "wifi password"
        st.ask()
        check(st.result?.used.count == 1 && st.allText.contains("Tiger-Lily-42"), "the Ask window lists the matching clips; Copy All joins them")
        Intelligence.engine = FakeEngine(unavailable: "Turn on Apple Intelligence.")
        Ask.run("wifi password", model: model) { answer = $0 }
        check(answer?.answer == nil && answer?.clips.isEmpty == false && answer?.failure != nil, "without Apple Intelligence Ask still lists matching clips")
        Intelligence.engine = engine

        // Solve.
        model.ratesOverride = Solver.Rates(base: "EUR", rates: ["USD": 1.25], date: "2026-12-17")
        check(model.rates == nil, "currency rates are off by default")
        model.settings.currencyRates = true
        check(Solver.solve("$50 in eur", rates: model.rates)?.answer == "40.00 EUR", "with rates on, currencies convert")
        model.settings.currencyRates = false
        model.ratesOverride = nil

        // Checklist.
        copy("- milk\n- eggs\n- bread")
        let list = model.items.first!
        model.change(list.id) { $0.checked.insert(1) }
        check(model.history.item(list.id)?.checked == [1], "ticks are kept with the item")

        // Spotlight.
        let spot = controller.spotlight
        let before = spot.recorded
        model.settings.spotlight = true
        controller.syncSpotlight()
        let eligible = model.items.filter(SpotlightIndex.eligible).count
        check(spot.recorded.added - before.added == eligible && eligible < model.items.count, "turning Spotlight on adds every clip except secrets and code")
        copy("func hello() {\n    let x = 1\n    print(x)\n}")
        check(model.items.first?.category == .code, "(the sample is code)")
        controller.syncSpotlight()
        check(spot.recorded.added - before.added == eligible, "code is never added to Spotlight")
        model.settings.spotlight = false
        controller.syncSpotlight()
        check(spot.recorded.wiped > before.wiped, "turning Spotlight off removes everything")
        controller.openFromSpotlight(list.id)
        check(controller.historyState.selection == [list.id], "a clip opened from Spotlight is selected in the history window")

        let ask = NSHostingController(rootView: AskView(state: st))
        check(ask.sizeThatFits(in: CGSize(width: 520, height: 100_000)).width <= 520, "Ask fits 520 points")
        Intelligence.engine = FakeEngine(unavailable: "Not in the self-test.")
    }
}
