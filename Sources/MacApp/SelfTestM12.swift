import AppKit
import ClipCore
import SwiftUI

extension SelfTest {
    /// M12: the paste queue and collecting, Paste Sequentially, pasted marks, ⌘C twice, extra clipboards, the paste
    /// menu, the bezel and which row the popup highlights on opening.
    static func runM12(model: AppModel, controller: AppController, clip: Clipboard) {
        try? model.history.clear(includingPinned: true)
        model.refresh()
        model.undoSteps = []
        var now = Date()
        model.clock = { now = now.addingTimeInterval(3); return now }
        let saved = model.settings
        defer { model.clock = { Date() }; model.settings = saved; System.testCopy = nil }
        let pb = clip.pasteboard
        func copy(_ text: String) { pb.clearContents(); pb.setString(text, forType: .string); _ = model.clock(); model.tick() }
        func find(_ text: String) -> ClipItem? { model.items.first { $0.plainText == text } }
        func pastes() -> Int { System.recorded.filter { $0 == "paste" }.count }
        let multi = controller.popup.multi
        // Earlier tests leave their own recorders in place; the queue's ⌘V is recorded like every other.
        controller.popup.paste = { System.pressPaste() }
        controller.bezel.paste = { System.pressPaste() }

        // The paste queue (rows 4.7, 16.8).
        for t in ["qa", "qb", "qc"] { copy(t) }
        let (a, b, c) = (find("qa")!, find("qb")!, find("qc")!)
        multi.start([a, b])
        multi.add([c])
        multi.add([b])
        check(multi.queue?.remaining.map(\.id) == [a.id, b.id, c.id], "Add to Queue adds at the end, once")
        multi.moveInQueue(IndexSet(integer: 2), 0)
        check(multi.queue?.current?.id == c.id && pb.string(forType: .string) == "qc", "dragging an item to the top puts it on the clipboard")
        multi.reverseQueue()
        check(multi.queue?.remaining.map(\.id) == [b.id, a.id, c.id] && pb.string(forType: .string) == "qb", "Reverse Order")
        multi.undoQueue()
        check(multi.queue?.remaining.map(\.id) == [c.id, a.id, b.id] && pb.string(forType: .string) == "qc", "the queue's Undo")
        multi.removeFromQueue(c.id)
        check(multi.queue?.remaining.map(\.id) == [a.id, b.id] && pb.string(forType: .string) == "qa", "removing the first one brings in the next")
        var p0 = pastes()
        multi.pasteNow(b.id)
        check(pastes() == p0 + 1 && multi.queue?.remaining.map(\.id) == [a.id] && pb.string(forType: .string) == "qa",
              "an item pasted out of turn leaves the queue; the next one comes back on the clipboard")
        check(model.history.item(b.id)?.pastedAt != nil, "…and is marked pasted")
        p0 = pastes()
        multi.pasteNext()
        check(pastes() == p0 + 1 && multi.queue == nil, "Paste Next pastes the last one and the queue ends")

        // Collecting (row 4.7).
        System.testCopy = { pb.clearContents(); pb.setString("picked words", forType: .string) }
        System.resetRecorded()
        controller.collectIntoQueue()
        check(System.recorded.contains("copy") && multi.collecting && multi.queue?.current?.plainText == "picked words",
              "Collect copies the selection into the queue")
        copy("collected two")
        check(multi.queue?.remaining.count == 2 && pb.string(forType: .string) == "picked words",
              "while collecting, each copy joins the queue and ⌘V still pastes the first")
        multi.userPasted()
        check(pb.string(forType: .string) == "collected two", "each ⌘V brings in the next one")
        multi.userPasted()
        check(multi.queue != nil && multi.queue?.current == nil, "collecting keeps the queue open once it's empty")
        copy("collected three")
        check(multi.queue?.current?.plainText == "collected three", "…and the next copy goes straight onto the clipboard")
        multi.setCollecting(false)
        check(multi.collecting == false && multi.queue != nil, "collecting stops; the waiting item stays")
        multi.cancel()
        check(multi.addDropped([ClipContent(type: ClipType.plainText, data: Data("dropped text".utf8))]) && multi.queue?.current?.plainText == "dropped text"
              && find("dropped text") != nil, "text dropped on the queue is kept and queued")
        multi.clearQueue()
        check(multi.queue == nil, "Clear Queue ends it")

        // Paste Sequentially (rows 4.8, 15.23) and the pasted mark (row 3.20).
        try? model.history.clear(includingPinned: true)
        model.refresh()
        for t in ["s1", "s2", "s3"] { copy(t) }
        System.resetRecorded()
        let t0 = Date()
        controller.pasteSequentially(now: t0)
        check(pastes() == 2 && pb.string(forType: .string) == "s3", "the first press pastes the newest, then a new line")
        controller.pasteSequentially(now: t0 + 1)
        check(System.recorded.contains("hint 2 of 3 · s2"), "the next press pastes the next older, though pasting moved s3 up")
        check(find("s3")?.pastedAt != nil && find("s1")?.pastedAt == nil, "pasted items are marked")
        check(Browse.results(model, place: .all, query: "is:pasted", searchAll: false).count == 2, "is:pasted finds them")
        controller.pasteSequentially(now: t0 + 200)
        check(System.recorded.last(where: { $0.hasPrefix("hint ") }) == "hint 1 of 3 · s2", "after the timeout it starts over from the newest")
        copy("s4")
        check(!controller.sequence.isRunning, "a new copy starts the sequence over")
        model.settings.sequenceNewline = false
        System.resetRecorded()
        controller.pasteSequentially(now: t0 + 201)
        check(pastes() == 1 && System.recorded.contains("hint 1 of 4 · s4"), "without the new line, one paste per press")
        controller.perform(GlobalCommand.resetSequence)
        check(!controller.sequence.isRunning, "Start the sequence over")

        // ⌘C twice (row 4.9).
        model.settings.appendOnDoubleCopy = true
        copy("alpha")
        copy("beta")
        let tc = Date()
        controller.copyPressed(at: tc)
        controller.copyPressed(at: tc.addingTimeInterval(0.2))
        check(find("alpha\nbeta") != nil && find("beta") == nil && find("alpha") == nil, "⌘C twice joins the copy onto the item before")
        check(pb.string(forType: .string) == "alpha\nbeta", "…and puts the joined text on the clipboard")
        model.undo()
        check(find("alpha") != nil && find("beta") != nil && find("alpha\nbeta") == nil, "Undo takes the join back")

        // Extra clipboards (row 4.10).
        copy("normal clipboard")
        System.testCopy = { pb.clearContents(); pb.setString("for clipboard two", forType: .string) }
        controller.copyToSlot(2)
        check(model.extraClipboard(2)?.plainText == "for clipboard two" && pb.string(forType: .string) == "normal clipboard",
              "Copy to clipboard 2 keeps the selection there; the normal clipboard comes back")
        System.resetRecorded()
        controller.pasteSlot(2)
        check(pastes() == 1 && pb.string(forType: .string) == "normal clipboard" && model.extraClipboard(2)?.pastedAt != nil,
              "Paste clipboard 2 pastes it and puts the normal clipboard back")
        controller.pasteSlot(3)
        check(System.recorded.contains("hint Clipboard 3 is empty."), "an empty extra clipboard says so")
        model.settings.historyLimit = 1
        try? model.history.trim()
        check(model.extraClipboard(2) != nil, "the limits don't remove an extra clipboard's item")
        model.settings.historyLimit = saved.historyLimit
        for t in ["r1", "r2", "r3", "r4", "r5"] { copy(t) }

        // The paste menu (row 2.20) and the menu bar menu's count.
        model.settings.pasteMenuCount = 3
        System.resetRecorded()
        controller.perform(GlobalCommand.pasteMenu)
        check(System.recorded.contains("paste menu 3"), "the paste menu lists the newest N items")

        // The bezel (row 2.23).
        let bezel = controller.bezel
        bezel.open(held: Shortcut.command | Shortcut.option)
        let order = model.history.items.sorted { $0.lastCopiedAt > $1.lastCopiedAt }
        check(bezel.isOpen && bezel.state.current?.id == order.first?.id, "the bezel opens on the newest item")
        bezel.shortcutPressed()
        check(bezel.state.index == 1, "pressing its key again steps one older")
        bezel.key(123, characters: "", modifiers: 0)
        check(bezel.state.index == 0, "← steps newer")
        bezel.key(123, characters: "", modifiers: 0)
        check(bezel.state.index == order.count - 1, "…wrapping round")
        bezel.key(0, characters: "3", modifiers: 0)
        check(bezel.state.index == 2, "a number jumps there")
        System.resetRecorded()
        bezel.modifiersChanged(0)
        check(!bezel.isOpen && pastes() == 1 && model.history.item(order[2].id)?.pastedAt != nil, "letting go pastes the item shown")
        model.settings.bezelPastesOnRelease = false
        bezel.open(held: Shortcut.command)
        bezel.modifiersChanged(0)
        check(bezel.isOpen, "…unless that's switched off")
        bezel.key(53, characters: "", modifiers: 0)
        check(!bezel.isOpen, "Esc closes it")
        let bezelHost = NSHostingController(rootView: BezelView(state: bezel.state, model: model))
        check(bezelHost.sizeThatFits(in: CGSize(width: 400, height: 260)).width <= 400, "the bezel fits its smallest size")

        // Which row is highlighted on opening (row 2.24).
        let popup = controller.popup
        let state = popup.state
        model.settings.openSelection = .second
        popup.open(byShortcut: false)
        let first = state.results.firstIndex { !$0.item.isPinned } ?? 0
        check(state.selected == first + 1, "“the one before it” highlights the second row")
        popup.close()
        model.settings.openSelection = .afterLastPasted
        popup.open(byShortcut: false)
        state.selected = 1
        let under = state.results[2].item.id
        popup.pick(state.results[1].item, .paste)
        popup.open(byShortcut: false)
        check(state.selectedItem?.id == under, "“after the last pasted” highlights the row that was under it")
        popup.close()
        model.settings.openSelection = .lastHighlighted
        popup.open(byShortcut: false)
        state.selected = 3
        let left = state.selectedItem?.id
        popup.close()
        popup.open(byShortcut: false)
        check(state.selectedItem?.id == left, "“where I left it” comes back to that row")
        popup.close()

        // The queue window fits its minimum size.
        multi.add([order[0], order[1]])
        let queueHost = NSHostingController(rootView: QueueView(multi: multi))
        let q = queueHost.sizeThatFits(in: CGSize(width: QueuePanel.minSize.width, height: QueuePanel.minSize.height))
        check(q.width <= QueuePanel.minSize.width, "the paste queue fits its minimum width (\(Int(q.width)) pt)")
        multi.cancel()
    }
}
