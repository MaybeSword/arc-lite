#!/bin/sh
# Builds, signs with a Developer ID, notarizes and staples ArcLite, then zips it for a release.
#
#   IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=arclite scripts/release.sh
#
# NOTARY_PROFILE is a keychain profile made once with `xcrun notarytool store-credentials`.
# Leave both unset to get an ad hoc signed build with the hardened runtime, for local testing.
set -e
cd "$(dirname "$0")/.."
./scripts/build-app.sh
APP=build/ArcLite.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
ZIP=build/ArcLite-$VERSION.zip

codesign --force --options runtime ${IDENTITY:+--timestamp} --entitlements Resources/ArcLite.entitlements \
  --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict --verbose=2 "$APP"

if [ -z "$IDENTITY" ] || [ -z "$NOTARY_PROFILE" ]; then
  echo "Signed ad hoc with the hardened runtime. Set IDENTITY and NOTARY_PROFILE to notarize."
  exit 0
fi

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
spctl --assess --type execute --verbose "$APP"
echo "Ready: $ZIP"
