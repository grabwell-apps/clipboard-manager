import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M3: marking several items, Paste All, Paste One by One, Copy as one, keep-open, cards, window bulk actions.
    static func runM3(model: AppModel, controller: AppController, clip: Clipboard) {
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); model.tick() }
        try? model.history.clear(includingPinned: true)
        for w in ["alpha", "bravo", "charlie", "delta"] { copy(w) }
        let popup = PopupController(model: model)
        var pasted: [String] = []
        popup.paste = { pasted.append(pb.string(forType: .string) ?? "?") }
        let st = popup.state
        popup.open(byShortcut: false)
        check(st.selectedItem?.displayTitle == "delta", "opens on the newest")
        popup.handleKey(keyCode: 125, modifiers: Shortcut.shift, characters: "")
        popup.handleKey(keyCode: 125, modifiers: Shortcut.shift, characters: "")
        check(st.markedItems.map(\.displayTitle) == ["delta", "charlie", "bravo"], "⇧↓ marks rows in order")
        popup.handleKey(keyCode: 53, modifiers: 0, characters: "")
        check(st.marked.isEmpty && popup.isOpen, "Esc unmarks first, without closing")
        st.toggleMark(model.items.first { $0.displayTitle == "alpha" }!.id)
        st.toggleMark(model.items.first { $0.displayTitle == "charlie" }!.id)
        popup.handleKey(keyCode: 36, modifiers: 0, characters: "\r")
        check(pasted == ["alpha", "\n", "charlie"] && !popup.isOpen, "Return pastes all marked items in order, a new line between")

        pasted = []
        model.settings.pasteAllSeparator = .nothing
        popup.open(byShortcut: false)
        st.toggleMark(model.items.first { $0.displayTitle == "bravo" }!.id)
        st.toggleMark(model.items.first { $0.displayTitle == "delta" }!.id)
        popup.handleKey(keyCode: 36, modifiers: Shortcut.shift, characters: "\r")
        check(pasted == ["bravo", "delta"] && !model.items.contains { $0.displayTitle == "bravo" || $0.displayTitle == "delta" },
              "⇧Return pastes all, then removes them")
        model.settings.pasteAllSeparator = .newline

        for w in ["one", "two", "three"] { copy(w) }
        popup.open(byShortcut: false)
        for w in ["one", "two", "three"] { st.toggleMark(model.items.first { $0.displayTitle == w }!.id) }
        popup.handleKey(keyCode: 36, modifiers: Shortcut.command, characters: "\r")
        let multi = popup.multi
        check(multi.queue.map { $0.position == (1, 3) } == true && pb.string(forType: .string) == "one", "⌘Return starts one by one with the first on the clipboard")
        multi.userPasted()
        check(pb.string(forType: .string) == "two" && multi.queue?.next?.displayTitle == "three", "each ⌘V brings in the next one")
        multi.skip()
        check(pb.string(forType: .string) == "three", "Skip moves on")
        multi.userPasted()
        check(multi.queue == nil, "the queue ends after the last one")
        multi.start(model.items.filter { ["one", "two"].contains($0.displayTitle) })
        copy("something new elsewhere")
        check(multi.queue == nil, "copying something new ends the queue")

        popup.open(byShortcut: false)
        for w in ["one", "two"] { st.toggleMark(model.items.first { $0.displayTitle == w }!.id) }
        popup.copyAsOne()
        check(pb.string(forType: .string) == "one\ntwo" && model.items.first?.displayTitle == "one\ntwo", "Copy as one joins the texts into a new item")

        popup.open(byShortcut: false)
        popup.handleKey(keyCode: 35, modifiers: Shortcut.command | Shortcut.option, characters: "p")
        check(st.keptOpen, "⌥⌘P keeps the picker open")
        popup.close(); popup.open(byShortcut: false)
        check(!st.keptOpen, "every new open starts not kept open")
        popup.close()

        model.settings.popupLayout = .cards
        popup.open(byShortcut: false)
        let f = popup.frameForOpening()
        let first = st.selected
        popup.handleKey(keyCode: 124, modifiers: 0, characters: "")
        check(f.height == 300 && f.width > 600 && st.selected == (first ?? 0) + 1, "cards run along the bottom and → moves")
        popup.close()
        model.settings.popupLayout = .list

        // History window bulk actions
        let hs = controller.historyState
        hs.place = .all; hs.query = ""
        model.toggleSaved(model.items.last!)
        hs.selectAllResults()
        check(hs.selection.count == model.items.count - 1, "Select All leaves saved and collected items out")
        hs.query = "t"
        check(hs.selection.isEmpty, "changing the search clears the selection")
        hs.query = ""
        hs.selectAllResults()
        System.resetRecorded()
        hs.deleteWithCount(hs.selection)
        check(System.recorded.contains { $0.hasPrefix("ask Delete") } && model.items.count == 1, "a bulk delete says how many and asks")
    }
}
