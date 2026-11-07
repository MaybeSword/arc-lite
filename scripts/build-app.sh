#!/bin/sh
# Builds ArcLite.app (release) into ./build and regenerates docs/config.md from the schema.
set -e
cd "$(dirname "$0")/.."
scripts/gen-icons.sh
swift build -c release
BIN=.build/release/ArcLite
APP=build/ArcLite.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ArcLite"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --deep --sign - "$APP"
"$BIN" --gen-docs > docs/config.md
echo "Built $APP"
