# Publishing a release

ArcLite can be built and run by anyone with `scripts/build-app.sh`. That build is signed ad hoc,
which is fine on your own Mac. To hand the app to other people without Gatekeeper warnings it has
to be signed with a Developer ID and notarized by Apple.

## What you need

- A paid Apple Developer Program membership (99 USD a year). The free "Apple Development"
  certificate that Xcode makes for you can't be used for this.
- A **Developer ID Application** certificate in your login keychain. Make it at
  developer.apple.com, Certificates, then the plus button, then Developer ID Application. Or in
  Xcode: Settings, Accounts, Manage Certificates, plus, Developer ID Application.
- An app-specific password for your Apple ID (account.apple.com, Sign-In and Security).

Check the certificate is there:

```sh
security find-identity -v -p codesigning
# 1) ABC123... "Developer ID Application: Your Name (TEAMID)"
```

## One-time setup

Save the notary credentials in the keychain so the release script never sees your password:

```sh
xcrun notarytool store-credentials arclite \
  --apple-id you@example.com --team-id TEAMID --password <app-specific-password>
```

## Each release

1. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`.
2. Run the tests: `swift test`.
3. Build, sign, notarize and staple:

   ```sh
   IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=arclite scripts/release.sh
   ```

   That gives you `build/ArcLite-<version>.zip`. Notarizing usually takes a few minutes.
4. Check it the way a user's Mac will:

   ```sh
   spctl --assess --type execute --verbose build/ArcLite.app
   # build/ArcLite.app: accepted  source=Notarized Developer ID
   ```

5. Make a GitHub release with a tag like `v0.2.0` and attach the zip.

Without `IDENTITY` and `NOTARY_PROFILE`, `scripts/release.sh` still builds and signs ad hoc with
the hardened runtime, which is a quick way to check nothing breaks under it.

## Notes

- `Resources/ArcLite.entitlements` lets websites ask for the camera, microphone and location.
  The hardened runtime blocks those otherwise, and video calls would silently fail. Nothing else is
  needed: ArcLite isn't sandboxed, and WebKit's helper processes come with macOS, so there are no
  JIT or library exceptions. The matching usage messages are in `Info.plist`.
- If notarization fails, `xcrun notarytool log <submission-id> --keychain-profile arclite` says why.
- If you rename the app, change `CFBundleIdentifier` in `Resources/Info.plist` too. A new bundle id
  starts with a fresh profile (cookies and saved tabs live under it).
