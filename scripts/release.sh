#!/bin/sh
# Builds, signs with a Developer ID, notarizes and staples ArcLite, then zips it for a release.
#
#   IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=arclite scripts/release.sh
#
# NOTARY_PROFILE is a keychain profile made once with `xcrun notarytool store-credentials`.
# Leave both unset to get an ad hoc signed build with the hardened runtime, for local testing.
# Setting only one of them is an error, so a half-configured release job can't report success.
set -e
cd "$(dirname "$0")/.."
if [ -n "$IDENTITY" ] && [ -n "$NOTARY_PROFILE" ]; then MODE=release
elif [ -z "$IDENTITY" ] && [ -z "$NOTARY_PROFILE" ]; then MODE=local
else echo "Set both IDENTITY and NOTARY_PROFILE to release, or neither for a local ad hoc build." >&2; exit 2
fi

./scripts/build-app.sh
APP=build/ArcLite.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
ZIP=build/ArcLite-$VERSION.zip
TMPZIP=build/.ArcLite-$VERSION.zip.partial
# A zip left from an earlier run must never pass for this one.
rm -f "$ZIP" "$TMPZIP"

codesign --force --options runtime ${IDENTITY:+--timestamp} --entitlements Resources/ArcLite.entitlements \
  --sign "${IDENTITY:--}" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

if [ "$MODE" = local ]; then
  echo "Signed ad hoc with the hardened runtime (no zip). Set IDENTITY and NOTARY_PROFILE to notarize."
  exit 0
fi

ditto -c -k --keepParent "$APP" "$TMPZIP"
xcrun notarytool submit "$TMPZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose "$APP"
rm -f "$TMPZIP"
ditto -c -k --keepParent "$APP" "$TMPZIP"
mv "$TMPZIP" "$ZIP"
echo "Ready: $ZIP"
