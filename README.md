# Grabwell Clipboard

**Everything you copy, kept, searchable and private. Free.**

Grabwell Clipboard is a clipboard history for the Mac. It quietly keeps what you copy (text, links, pictures and
files), so you can find it again in seconds and paste it anywhere. Press **⇧⌘C** in any app, type a few letters and
press Return: the item pastes right where you were.

It lives in the menu bar, works offline, keeps your history encrypted on your Mac and needs no account.

**[Download the latest version](../../releases/latest)** · macOS 14 or later · Apple silicon · English, Español,
Français

<p align="center"><img src="docs/images/popup.png" width="420" alt="The Grabwell Clipboard popup: recent items with their keys, tabs for kinds of items, and the search field"></p>

## Getting started

1. Open the `.dmg` and drag **Grabwell Clipboard** to Applications.
2. Open it. The app isn't signed with an Apple Developer ID, so the first time macOS stops it: open
   **System Settings › Privacy & Security** and click **Open Anyway**.
3. A short guide walks you through the two permissions that matter: allow pasting from other apps, and allow
   Accessibility so a picked item pastes straight into the app you were using.
4. Copy something as usual, then press **⇧⌘C**.

## Features

### Find anything you copied
- A searchable history of text, links, pictures, colours and files, newest first, with a preview of each item.
- Text inside pictures and screenshots is read on your Mac, so you can search it too.
- Search filters such as `type:image`, `app:safari`, `date:week`, `is:saved` or `tag:work`, mixed with words.
- A full history window for browsing, editing and organising, beside the quick popup.

### Paste faster
- **Return** pastes into the app you were using; **⇧⌘Return** pastes without formatting.
- **Pins** with letter keys for the things you paste every day.
- **Quick Copy:** step back through your history with two keys, see each item in a card at the bottom of the screen,
  and let go to paste it.
- **Paste queue:** collect several copies, then paste them one by one, in order.
- Keys for the 1st to 10th newest item, for any item or collection, and for typing an item in where pasting is
  blocked.

<p align="center"><img src="docs/images/quick-copy.png" width="460" alt="The Quick Copy card at the bottom of the screen, showing item 2 of 21 and its text"></p>

### Snippets
- Save texts you use again and again and paste them from the popup, or type a short keyword in any app to expand it.
- Placeholders fill in the date and time, the clipboard, the selected text, where the cursor lands, or a value you
  type in while pasting.
- Bring snippets in from macOS Text Replacements and other snippet apps.

### Keep things organised
- Save items forever, sort them into collections (nested or smart), and tag them with colours.
- Rules can file, tag, tidy up or skip new copies automatically as they arrive.
- Profiles keep a separate history, for example one for work and one for home.

### Private by design
- Passwords and keys are spotted, kept masked and cleared from the clipboard after 90 seconds. Showing or pasting one
  asks for Touch ID.
- Copies from password managers are never recorded, and you can exclude any app.
- Lock the whole history, or just one collection, behind Touch ID, or keep the history in memory only.
- The history is encrypted with a key in your login Keychain. Nothing leaves your Mac unless you switch on a feature
  that needs the network (link previews or currency rates).

### Tools for every item
- Change case, clean up links, split text, convert units and currencies, solve sums and translate.
- With Apple Intelligence: one-line summaries, rewrites such as Proofread or Make Professional, and **Ask Your
  Clips** in plain words, all on your Mac.
- Quick Look, Share, QR codes, Read Aloud, Large Type, picture editing and side-by-side compare.
- A rich text editor, or open an item in another app and every save updates it.

### For power users
- `gwclip`, a command-line tool to list, search, copy, paste and add items from Terminal and scripts.
- An MCP server that lets AI apps read and add items (off until you switch it on; never sees secrets).
- Shell commands and Shortcuts on items, text filters, and hooks that run when something happens.
- A clipboard log showing which app wrote each copy, and a scan of your shell history for leaked secrets.

### Make it yours
- Colour themes or your own colours, compact or roomy rows, Dock icon colours.
- New screenshots can join the history automatically, and a photo, scan or sketch from your iPhone or iPad comes in
  with one click.
- Statistics on what you copy and paste, and export or import of your settings.

## Keyboard shortcuts

| Keys | What they do |
|---|---|
| ⇧⌘C | Open the history popup (changeable) |
| Return / ⇧⌘Return | Paste the selected item / paste it as plain text |
| ⌥P | Pin the selected item |
| ⌃Space | Show a large preview |
| ⌥⌫ | Delete the selected item |
| ⌘Z | Undo the last delete, clear or edit |

Settings › Shortcuts can give a key to almost anything else, such as Quick Copy, the paste queue, snippets, any
collection or any single item.

## Requirements

- macOS 14 Sonoma or later, on an Apple silicon Mac.
- Translate needs macOS 15. The Apple Intelligence features need macOS 26 on a Mac that supports them.

## Build it yourself

```sh
./scripts/build-app.sh     # → build/Grabwell Clipboard.app
./scripts/selftest.sh      # unit tests, then the app's self-test (nothing is shown on screen)
```

Swift, with no third-party dependencies. `Sources/ClipCore` holds the history, search, rules and settings;
`Sources/MacApp` the app; `Sources/ClipCLI` the `gwclip` tool.

## Licence

MIT. See [LICENSE](LICENSE). What changed in each version: [CHANGELOG.md](CHANGELOG.md).
