import AppKit
import ClipCore
import SwiftUI

// MARK: M18: the item editor (rows 16.7, 6.23, 6.24)

/// Drives the editor's text view: formatting, find and replace, counts.
@Observable final class EditorController {
    @ObservationIgnored weak var textView: NSTextView?
    var rich: Bool { didSet { if rich != oldValue { modeChanged() } } }
    var stats: TextStats
    /// Changed since opening.
    var edited = false
    @ObservationIgnored let initial: NSAttributedString
    static let plainFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    static let richFont = NSFont.systemFont(ofSize: 13)

    init(item: ClipItem) {
        var text: NSAttributedString?
        if let rtf = item.data(ClipType.rtf) {
            text = NSAttributedString(rtf: rtf, documentAttributes: nil)
        } else if let html = item.data(ClipType.html) {
            text = NSAttributedString(html: html, options: [.characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
        }
        rich = text != nil
        initial = text ?? NSAttributedString(string: item.plainText ?? "", attributes: [.font: Self.plainFont])
        stats = TextStats.of(initial.string)
    }

    var string: String { textView?.string ?? initial.string }
    var attributed: NSAttributedString { textView?.attributedString() ?? initial }

    func textChanged() {
        edited = true
        stats = TextStats.of(string)
    }

    private func modeChanged() {
        guard let tv = textView else { return }
        tv.isRichText = rich
        if !rich, let storage = tv.textStorage {
            // Plain text: every bit of formatting goes; the text stays.
            storage.setAttributes([.font: Self.plainFont, .foregroundColor: NSColor.textColor], range: NSRange(location: 0, length: storage.length))
            tv.typingAttributes = [.font: Self.plainFont, .foregroundColor: NSColor.textColor]
        } else {
            tv.typingAttributes = [.font: Self.richFont, .foregroundColor: NSColor.textColor]
        }
        edited = true
    }

    /// Applies `change` to each run of the selection, or to what is typed next when nothing is selected.
    private func change(_ key: NSAttributedString.Key, _ make: @escaping (Any?) -> Any?) {
        guard rich, let tv = textView, let storage = tv.textStorage else { return }
        let r = tv.selectedRange()
        if r.length == 0 {
            var a = tv.typingAttributes
            a[key] = make(a[key])
            tv.typingAttributes = a
            return
        }
        guard tv.shouldChangeText(in: r, replacementString: nil) else { return }
        storage.beginEditing()
        storage.enumerateAttribute(key, in: r) { value, sub, _ in
            if let v = make(value) { storage.addAttribute(key, value: v, range: sub) } else { storage.removeAttribute(key, range: sub) }
        }
        storage.endEditing()
        tv.didChangeText()
        textChanged()
    }

    /// Whether every run of the selection already has it (then the button takes it away).
    private func all(_ key: NSAttributedString.Key, _ test: (Any?) -> Bool) -> Bool {
        guard let tv = textView, let storage = tv.textStorage else { return false }
        let r = tv.selectedRange()
        if r.length == 0 { return test(tv.typingAttributes[key]) }
        var yes = true
        storage.enumerateAttribute(key, in: r) { v, _, stop in if !test(v) { yes = false; stop.pointee = true } }
        return yes
    }

    func toggle(_ trait: NSFontTraitMask) {
        let fm = NSFontManager.shared
        let has = all(.font) { ($0 as? NSFont).map { fm.traits(of: $0).contains(trait) } ?? false }
        change(.font) { v in
            let f = (v as? NSFont) ?? Self.richFont
            return has ? fm.convert(f, toNotHaveTrait: trait) : fm.convert(f, toHaveTrait: trait)
        }
    }

    func toggleLine(_ key: NSAttributedString.Key) {
        let has = all(key) { (($0 as? Int) ?? 0) != 0 }
        change(key) { _ in has ? nil : NSUnderlineStyle.single.rawValue }
    }

    func color(_ c: NSColor) { change(.foregroundColor) { _ in c } }

    func size(_ delta: CGFloat) {
        change(.font) { v in
            let f = (v as? NSFont) ?? Self.richFont
            return NSFontManager.shared.convert(f, toSize: min(96, max(6, f.pointSize + delta)))
        }
    }

    /// Clear Formatting: the selection (or everything) back to plain body text.
    func clearFormatting() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        var r = tv.selectedRange()
        if r.length == 0 { r = NSRange(location: 0, length: storage.length) }
        guard tv.shouldChangeText(in: r, replacementString: nil) else { return }
        storage.setAttributes([.font: rich ? Self.richFont : Self.plainFont, .foregroundColor: NSColor.textColor], range: r)
        tv.didChangeText()
        textChanged()
    }

    func find(_ action: NSTextFinder.Action) {
        if System.selfTest { return System.record("find \(action.rawValue)") }
        let item = NSMenuItem()
        item.tag = action.rawValue
        textView?.window?.makeFirstResponder(textView)
        textView?.performTextFinderAction(item)
    }

    /// What the item holds after saving: plain text, or rich text with its plain text (and HTML when it had some).
    func contents(keepHTML: Bool) -> [ClipContent] {
        let text = attributed
        let plain = ClipContent(type: ClipType.plainText, data: Data(text.string.utf8))
        guard rich else { return [plain] }
        let range = NSRange(location: 0, length: text.length)
        var out: [ClipContent] = []
        if let rtf = text.rtf(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            out.append(ClipContent(type: ClipType.rtf, data: rtf))
        }
        if keepHTML, let html = try? text.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.html]) {
            out.append(ClipContent(type: ClipType.html, data: html))
        }
        return out + [plain]
    }
}

struct RichTextView: NSViewRepresentable {
    let controller: EditorController

    func makeCoordinator() -> Coordinator { Coordinator(controller) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isRichText = controller.rich
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.textContainerInset = NSSize(width: 4, height: 6)
        tv.textStorage?.setAttributedString(controller.initial)
        tv.typingAttributes = [.font: controller.rich ? EditorController.richFont : EditorController.plainFont, .foregroundColor: NSColor.textColor]
        tv.delegate = context.coordinator
        tv.setAccessibilityLabel(L("Content"))
        controller.textView = tv
        scroll.borderType = .bezelBorder
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}

    final class Coordinator: NSObject, NSTextViewDelegate {
        let controller: EditorController
        init(_ c: EditorController) { controller = c }
        func textDidChange(_ notification: Notification) { controller.textChanged() }
    }
}

/// Edit item: the title shown in the list, the pin key, and (for text) the content, plain or formatted.
struct EditItemView: View {
    let item: ClipItem
    let model: AppModel
    let done: () -> Void
    @State private var title: String
    @State private var pin: String
    @State private var editor: EditorController
    @State private var color = Color.red
    static let minSize = NSSize(width: 560, height: 460)

    init(item: ClipItem, model: AppModel, done: @escaping () -> Void) {
        self.item = item; self.model = model; self.done = done
        _title = State(initialValue: item.displayTitle)
        _pin = State(initialValue: item.pin ?? "")
        _editor = State(initialValue: EditorController(item: model.history.complete(item)))
    }

    /// Letters free for this item: its own plus those no other pin uses.
    private var letters: [String] {
        let used = Set(model.history.items.filter { $0.id != item.id }.compactMap(\.pin))
        return History.pinLetters.filter { !used.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text(L("Title:")).gridColumnAlignment(.trailing)
                    TextField("", text: $title).accessibilityLabel(L("Title"))
                }
                GridRow {
                    Text(L("Pin key:"))
                    Picker("", selection: $pin) {
                        Text(L("Not pinned")).tag("")
                        ForEach(letters, id: \.self) { Text($0.uppercased()).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .accessibilityLabel(L("Pin key"))
                }
            }
            if let app = model.outsideEditing[item.id] {
                HStack {
                    Image(systemName: "arrow.up.forward.app")
                    Text(String(format: L("Open in %@: each save there updates this item."), app)).font(.callout)
                    Spacer()
                    Button(L("Stop")) { model.outsideEdit(item, false) }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.1)))
            }
            if item.kind == .text {
                formatBar
                RichTextView(controller: editor)
                    .frame(minHeight: 160, maxHeight: .infinity)
                Text(countsText(editor.stats)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else {
                Note(L("Pictures and files can't be edited here; only the title and pin key."))
                if item.kind == .image {
                    HStack {
                        Button(L("Edit Picture…")) { done(); model.itemTool(.editPicture, [item]) }
                        if !item.isSecret { Button(L("Open in Another App")) { save(); model.outsideEdit(item, true) } }
                    }
                }
                Spacer(minLength: 0)
            }
            HStack {
                if item.kind == .text, !item.isSecret {
                    Button(L("Open in Another App")) { save(); model.outsideEdit(item, true) }
                        .help(L("Saves, then opens the item in another app; each save there updates it"))
                }
                Spacer()
                Button(L("Cancel")) { done() }.keyboardShortcut(.cancelAction)
                Button(L("Save")) { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: Self.minSize.width, idealWidth: 640, minHeight: item.kind == .text ? Self.minSize.height : 200,
               idealHeight: item.kind == .text ? 560 : 220)
    }

    var formatBar: some View {
        HStack(spacing: 6) {
            Picker("", selection: $editor.rich) {
                Text(L("Plain Text")).tag(false)
                Text(L("Formatted")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help(L("Plain text drops all formatting; formatted text keeps bold, colours and sizes"))
            if editor.rich {
                Group {
                    fmt("bold", L("Bold")) { editor.toggle(.boldFontMask) }.keyboardShortcut("b")
                    fmt("italic", L("Italic")) { editor.toggle(.italicFontMask) }.keyboardShortcut("i")
                    fmt("underline", L("Underline")) { editor.toggleLine(.underlineStyle) }.keyboardShortcut("u")
                    fmt("strikethrough", L("Strikethrough")) { editor.toggleLine(.strikethroughStyle) }
                    fmt("textformat.size.smaller", L("Smaller")) { editor.size(-2) }.keyboardShortcut("-")
                    fmt("textformat.size.larger", L("Bigger")) { editor.size(2) }.keyboardShortcut("+")
                    ColorPicker("", selection: Binding(get: { color }, set: { color = $0; editor.color(NSColor($0)) }))
                        .labelsHidden().help(L("Text colour"))
                    fmt("eraser", L("Clear Formatting")) { editor.clearFormatting() }
                }
            }
            Spacer()
            fmt("magnifyingglass", L("Find")) { editor.find(.showFindInterface) }.keyboardShortcut("f")
            fmt("arrow.left.arrow.right", L("Find and Replace")) { editor.find(.showReplaceInterface) }.keyboardShortcut("f", modifiers: [.command, .option])
        }
        .controlSize(.small)
    }

    func fmt(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 16) }.help(title).accessibilityLabel(title)
    }

    func save() {
        let original = model.history.complete(item)
        let contents: [ClipContent]? = item.kind == .text && editor.edited
            ? editor.contents(keepHTML: original.data(ClipType.html) != nil) : nil
        model.saveEdited(item, title: title, pin: pin.isEmpty ? nil : pin, contents: contents)
        done()
    }
}

extension AppModel {
    /// Saves the editor: title and pin key, then the new contents (plain or formatted) when they changed.
    func saveEdited(_ item: ClipItem, title: String, pin: String?, contents: [ClipContent]?) {
        // An untouched title field keeps the item's own name (or none), so new text gives a new title.
        edit(item, title: title == item.displayTitle ? (item.customTitle ?? "") : title, pin: pin, text: nil)
        guard let contents, contents != history.complete(item).contents else { return }
        replaceContents(item.id, with: contents)
        refresh()
    }
}
