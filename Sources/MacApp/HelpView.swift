import AppKit
import ClipCore
import SwiftUI

/// Help: short questions and answers, what the app sends over the network (nothing, unless you ask), and Try it.
struct HelpView: View {
    let model: AppModel
    let tryIt: () -> Void

    var qa: [(String, String)] {
        let open = KeyLabel.refreshed(model.settings.openShortcut)?.display ?? L("your shortcut")
        return [
            (L("How do I open my history?"), String(format: L("Press %@ in any app, or click the icon in the menu bar. For the full window, choose Open History Window from the icon's menu or press ⌘O in the popup."), open)),
            (L("Why does picking an item only copy it?"), String(format: L("Pasting into another app needs permission. Allow Grabwell Clipboard in System Settings › Privacy & Security › %@, and turn on Paste automatically in Settings › General."), PastePermission.name)),
            (L("How do I paste without formatting?"), L("Hold ⇧ with ⌘ while pressing Return, or turn on Paste without formatting in Settings › General.")),
            (L("How do I keep an item forever?"), L("Pin it (⌥P, with a letter key for fast pasting) or save it (⌘S in the history window). Pinned and saved items never expire and survive Clear.")),
            (L("Are my passwords recorded?"), L("No. Copies that password managers mark as concealed or temporary are skipped. Add your own apps, types and patterns in Settings › Ignore.")),
            (L("How do I stop recording for a while?"), L("⌥-click the menu bar icon, or use Pause in its menu (until you resume, 15 minutes or 1 hour). ⌥⇧-click skips just the next copy.")),
            (L("Why wasn't a copy saved?"), L("Copies over the size limit (50 MB unless you change it in Settings › Storage), large copies when the disk has less than 2 GB free, and an app copying over and over are refused. The history window shows the reason; a copy that's only too big offers Save Anyway. A rule can also skip copies.")),
            (L("Can I search inside pictures?"), L("Yes. Text in pictures is read on this Mac and searched; screenshots get a caption from their text. Turn it off in Settings › Storage.")),
            (L("What do app:, date: and type: do?"), L("They filter the search: type:image, app:safari, date:week, is:saved, tag:work, in:recipes. Mix them with words.")),
            (L("How do I move to a new Mac?"), L("Settings › Storage › Back Up… makes one file with everything. On the new Mac, Restore from Backup… adds it.")),
            (L("Can I bring my Maccy history?"), L("Yes: Settings › Storage › Import from Maccy…. Maccy itself is not changed.")),
            (L("What are snippets?"), L("Texts you use again and again. Open Snippets… from the menu bar icon, then paste one from the popup's Snippets tab or type its keyword in any app (turn on Text expansion in Settings › Snippets).")),
            (L("What can a snippet fill in?"), L("Placeholders in braces: {clipboard}, {date}, {time}, {cursor}, {selection}, {ask Name}, {snippet Other}, {random 1-6} and more. Insert Placeholder lists them all; Test shows the result.")),
            (L("Can I bring my snippets from another app?"), L("Yes: More › Import… in the Snippets window reads macOS Text Replacements, Clipy, Alfred and Espanso files, and JSON. Export writes JSON or a Text Replacements file.")),
            (L("Can I paste without opening the popup?"), L("Yes. Settings › Shortcuts gives keys for plain-text paste, typing the clipboard in, the 1st to 10th newest item, Quick Copy, each collection and any item. A mouse button or a screen corner can open the popup too.")),
            (L("How do I paste several things in order?"), L("Three ways. Collect (set its key in Settings › Shortcuts): every copy joins the paste queue and each ⌘V pastes the next. Add to Queue on items does the same for things already copied. Paste Sequentially pastes the newest item, then the next older one with each press.")),
            (L("Can copies be changed or filed automatically?"), L("Yes, with rules (menu bar icon › Rules › Rules and Actions…). A rule looks at the text, the app and the kind of each new copy, then skips, rewrites, tags, files, pins or forgets it, or runs one of your actions. Rules can also run only when ⌘C is pressed twice, or only when you ask. Try it in the editor before relying on it; the Log shows what ran.")),
            (L("How do I clean up or reshape text I copied?"), L("Right-click an item › Transform… for one step (case, lines, Base64, colours and more), or Filters for a chain of steps you save and reuse. A filter can get a key in Settings › Shortcuts: select text in any app, press the key, and the filtered text replaces it. Split into Items… makes one item per line, comma or paragraph.")),
            (L("Why does an item take so much space, or paste the wrong way?"), L("A copy is kept in every format the app offered: plain text, web page, rich text, pictures. Right-click › Formats… shows each one; remove the ones you don't need, or use Paste As to paste just one. Settings › Storage › Storage by Item… lists everything by size.")),
            (L("Can it add screenshots, or keep files that I later delete?"), L("Yes, both in Settings › Storage. Add new screenshots watches the folder where the Mac saves screenshots and adds each new one as a picture (and can then move the file to the Trash). Take Screenshot in the menu bar menu takes one straight to the clipboard. Keeping a copy of copied files stores files up to the size you choose inside the item, so it still pastes after the file is moved or deleted; without a copy, such items are marked as gone.")),
            (L("Can I change how rows and the preview look?"), L("Settings › Appearance: the preview can sit on the right, on the left or below the list, in three widths; rows can show formatted text as it looks and be cut to a number of characters; and a small note can show each new copy for a few seconds. Emoji & Symbols… under the list (⌃⌘Space) opens the Mac's Character Viewer, and Import from iPhone or iPad in the history window adds a photo, scan or sketch.")),
            (L("Can I give the popup other colours or a tighter list?"), L("Settings › Appearance › Colours offers six themes or your own four colours (with a warning when text gets hard to read). Rows can be compact, regular or roomy, show up to three lines, and mark the highlighted row filled or outlined. The same pane keeps the history window on top, makes it see-through while it isn't in front, picks a Dock icon colour, and turns the menu bar blink and brief notes on or off.")),
            (L("Pastes sometimes land wrong in one app. What can I change?"), L("Settings › Advanced › Paste timing: a longer wait before pasting, or between items in Paste All, helps slow apps. In Settings › General, Press it twice can make a quick second press of the open shortcut open the history window or the snippets.")),
            (L("How do I move my settings to another Mac, or start over?"), L("Settings › Advanced › Settings file: Export Settings… saves your choices to a file, and Import Settings… on the other Mac brings them back. Your history, snippets and collections are not in the file. Reset All Settings… returns every setting to its default and keeps the history. Statistics… in the menu bar menu shows what you copy and paste most.")),
            (L("Something isn't working. How do I report it?"), L("Settings › Advanced › Diagnostics Report… builds a report with versions, counts and settings but no clip contents, and with text and paths left out. Tick Record details for 10 minutes, repeat the problem, then copy or save the report and read it before sending it. Cards at the top of the history window point out what needs your attention, such as paste permission lost after an update.")),
            (L("Can I lock the history or a collection?"), L("Yes. Settings › Privacy › Lock locks the whole history behind Touch ID or your password; a collection's sheet can lock just that collection, whose items then leave the history and search. One unlock opens everything; they lock again after the time you choose away from the app, when the Mac sleeps, or with Lock Now in the menu bar menu. For no history on disk at all, choose memory only in Settings › Storage.")),
            (L("Can I edit an item with formatting, or in another app?"), L("Edit… opens the editor: choose Formatted for bold, italic, underline, colours and sizes, or Plain Text to drop them; ⌘F finds and replaces. Open in Another App opens the item in TextEdit, Preview or the app you chose in Settings › Advanced; each save there updates the item. A collection can also be kept as files in a folder (its sheet › Keep as files in), both ways.")),
            (L("What else can I do with an item?"), L("Its menu (right-click, in the popup or the history window) has Quick Look (Space or ⌘Y in the history window), Share…, Search the Web, Show › Large Type or QR Code, Read Aloud, Edit Picture… (rotate, flip, crop, resize, black and white) and Compare with Clipboard. Select two items for Compare, or several pictures for Join Pictures. The details show how many characters, words and lines a text has.")),
            (L("How do I organise collections and tags?"), L("A collection can sit inside another (New Collection Inside… in its menu). A smart collection shows every item matching a search such as type:link app:safari. In a collection's sheet you can keep your own order, keep only the newest items, forget its items when the app quits, or have the popup open on it in chosen apps. Manage Tags… in the history window colours, renames, merges and deletes tags. For a separate history, add a profile in Settings › Storage.")),
            (L("Can I use the history from Terminal or an AI app?"), L("Yes. Switch on Settings › Advanced › Command line, then use gwclip (gwclip help lists the commands: list, search, get, copy, paste, add, transform, filter …). AI apps that speak MCP can run “gwclip mcp” once AI tools are switched on too. Both work only while the app runs, only for you, never over the network, and never see secrets.")),
            (L("What are the extra clipboards?"), L("Five clipboards beside the normal one. Give them keys in Settings › Shortcuts: one copies the selection into clipboard 1–5, the other pastes it, and the normal clipboard stays as it was. Items can also be put there from their menu.")),
            (L("I deleted something by mistake. Can I get it back?"), L("Yes: ⌘Z in the popup or the history window, or Undo in the menu bar icon's menu, brings back the last deletes, clears and edits (up to 20 steps, until the app quits).")),
            (L("Where is my history kept?"), L("In one file in your Library folder, encrypted with a key in your login Keychain; Settings › Storage shows where, with Show in Finder.")),
            (L("What happens to passwords and keys I copy?"), L("They're spotted from their shape, kept masked (or not kept, if you choose), marked concealed on the clipboard and cleared after 90 seconds. Showing or pasting one asks for Touch ID. Settings › Privacy has the choices.")),
            (L("How do I change text before pasting?"), L("Right-click an item and choose Transform…, Pick Words… or Translate…. The history window's inspector also shows chips for links, numbers and dates, and smart actions like Call or Show in Maps.")),
            (L("What does Apple Intelligence do here?"), L("On Macs that have it: one-line summaries of long text, rewrites (Proofread, Make Professional and more) and Ask Your Clips in plain words. It all runs on this Mac.")),
            (L("What is the clipboard log?"), L("Clipboard Log… in the menu bar menu lists every clipboard change with the app that wrote it, with chips like BURST, RESTORE or SECRET. It keeps no content unless you turn on Show text. Its Shell tab finds secrets in your shell history.")),
            (L("Can Spotlight find my clips?"), L("Yes, if you turn it on in Settings › General. Code and secrets are never added, and turning it off removes everything.")),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Grabwell Clipboard Help")).font(.title2.bold())
                ForEach(qa, id: \.0) { q, a in
                    DisclosureGroup {
                        Text(a).fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
                    } label: { Text(q).font(.headline) }
                }
                GroupBox(L("Network")) {
                    Text(L("Your history never leaves this Mac. The app makes no network connections, except to fetch page titles of copied links when you turn on link previews (Settings › Storage), the day's currency rates when you turn them on (Settings › General), and the update check when this copy has an update address."))
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }
                GroupBox(L("Try it")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("Copies a sample sentence, picture, link, file and test card number, then opens the popup, so you see each one land."))
                            .fixedSize(horizontal: false, vertical: true)
                        Button(L("Try It")) { tryIt() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }
            }
            .padding(20)
        }
        .frame(minWidth: 460, idealWidth: 520, minHeight: 300, idealHeight: 560)
    }
}
