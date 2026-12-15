#!/bin/sh
# Builds ArcLite.app (release) into ./build, signed ad hoc, and regenerates docs/config.md from the schema.
# Install it with scripts/install.sh.
set -e
cd "$(dirname "$0")/.."
scripts/gen-icons.sh
swift build -c release
BIN=.build/release/ArcLite
APP=build/ArcLite.app
PLIST="$APP/Contents/Info.plist"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ArcLite"
cp Resources/Info.plist "$PLIST"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# CFBundleVersion must grow with every build so LaunchServices treats a new copy as newer.
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
plutil -replace CFBundleVersion -string "$BUILD" "$PLIST"
plutil -lint -s "$PLIST"
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
"$BIN" --gen-docs > docs/config.md
echo "Built $APP ($(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PLIST") build $BUILD)"
