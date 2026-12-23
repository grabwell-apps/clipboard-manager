#!/bin/zsh
# Packages a built app for installing without the source: build/release/<APP_NAME with dashes>-<VERSION>.dmg (the app and a link
# to Applications), INSTALL.txt and SHA256SUMS.txt. Run ./scripts/build-app.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."
source "${APP_ENV:-./app.env}"
APP="build/$APP_NAME.app"
[ -d "$APP" ] || { echo "No $APP: run ./scripts/build-app.sh first" >&2; exit 1; }
BUILT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
[ "$BUILT" = "$VERSION" ] || { echo "$APP is version $BUILT, app.env says $VERSION: rebuild first" >&2; exit 1; }
codesign --verify --deep "$APP"

OUT=build/release
# Dashes, not spaces: GitHub turns spaces in uploaded file names into dots, which would break SHA256SUMS.txt.
NAME="${APP_NAME// /-}-$VERSION"
rm -rf "$OUT"; mkdir -p "$OUT"

# Install notes, shipped in the disk image and next to it.
cat > "$OUT/INSTALL.txt" <<NOTES
$APP_NAME $VERSION: installing

1. Open $NAME.dmg and drag $APP_NAME to Applications.
2. The app is not signed by an Apple Developer ID, so the first time macOS refuses to open it. Either:
   - open it once, then System Settings › Privacy & Security › "Open Anyway"; or
   - in Terminal: xattr -dr com.apple.quarantine "/Applications/$APP_NAME.app"
3. The first-run guide walks through the rest. Two macOS permissions matter:
   - Privacy & Security › Paste from Other Apps: choose Allow, so copies are recorded without a prompt each time.
   - Privacy & Security › Accessibility: allow $APP_NAME so a pick pastes straight into the app you're in.
     Without it, a pick only copies and you press ⌘V yourself.
4. Coming from Maccy? Settings › Storage › Import from Maccy… copies its history and pins in. Maccy is not changed.

Everything stays on this Mac. The app goes online only for what you turn on: link previews (page titles) and the
day's currency rates (api.frankfurter.app).
Requires macOS 14 or later (Translate needs macOS 15, Apple Intelligence features need macOS 26 on Apple silicon),
built for $(uname -m).
NOTES

# Disk image: the app (copied with ditto so signatures and attributes stay intact), Applications, the notes.
STAGE=$(mktemp -d "/tmp/$APP_NAME-dmg.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
cp "$OUT/INSTALL.txt" "$STAGE/INSTALL.txt"
hdiutil create -quiet -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 \
  "$OUT/$NAME.dmg"
hdiutil verify -quiet "$OUT/$NAME.dmg"

(cd "$OUT" && shasum -a 256 "$NAME.dmg" INSTALL.txt > SHA256SUMS.txt)
echo "$OUT/$NAME.dmg"
