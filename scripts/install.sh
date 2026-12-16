#!/bin/sh
# Copies build/ArcLite.app into /Applications (or $DEST), quitting a running copy first.
#   scripts/install.sh            install the existing build
#   scripts/install.sh --build    run scripts/build-app.sh first
# The old copy is kept as ArcLite.app.old until the new one is in place and verified.
set -e
cd "$(dirname "$0")/.."
[ "$1" = "--build" ] && scripts/build-app.sh
SRC=build/ArcLite.app
DEST=${DEST:-/Applications}
TARGET="$DEST/ArcLite.app"
[ -d "$SRC" ] || { echo "No $SRC; run scripts/build-app.sh (or pass --build)" >&2; exit 1; }
codesign --verify --deep --strict "$SRC"

# Quit only the installed copy: ask politely (it saves the session on quit), then wait.
# Only the browser itself: "ArcLite --mcp" bridges run beside it for agents and keep running.
running() { pgrep -f "^$TARGET/Contents/MacOS/ArcLite$" >/dev/null 2>&1; }
if running; then
  echo "Quitting the running ArcLite…"
  osascript -e "tell application \"$TARGET\" to quit" >/dev/null 2>&1 || true
  i=0
  while running && [ $i -lt 20 ]; do sleep 0.5; i=$((i + 1)); done
  if running; then echo "ArcLite did not quit; close it and run this again." >&2; exit 1; fi
fi

rm -rf "$TARGET.new" "$TARGET.old"
ditto "$SRC" "$TARGET.new"
codesign --verify --deep --strict "$TARGET.new"
[ -d "$TARGET" ] && mv "$TARGET" "$TARGET.old"
mv "$TARGET.new" "$TARGET"
rm -rf "$TARGET.old"
# Tell LaunchServices about the new copy so link handling and document types point at it.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET" || true
echo "Installed $TARGET ($(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$TARGET/Contents/Info.plist") build $(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$TARGET/Contents/Info.plist"))"
