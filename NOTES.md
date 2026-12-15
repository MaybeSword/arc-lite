# Notes

Working notes for getting ArcLite ready to publish. Newest results are at the bottom of each section.

## What the code is

- **Language split.** 100% Swift: about 7,500 lines in `Sources`, 2,300 in `Tests`. No C, no
  Objective-C files, no third-party packages. Shell scripts for building and measuring.
- **Engine.** WebKit through `WKWebView`. Not Chromium. Building Chromium needs 50 to 70 GB of free
  disk and this Mac has about 22 GB, so the first version was built on WebKit and stays on it.
  The engine is left as it is: no patches, nothing private except the few calls listed below.
- **Build system.** Swift Package Manager. Three library targets (`ArcLiteImport`,
  `ArcLitePalette`, test support) and the app target. `scripts/build-app.sh` builds release,
  wraps the binary into `build/ArcLite.app`, signs it ad hoc and regenerates `docs/config.md`.
  No Xcode project.
- **Spaces.** A Space is a name, a color (or `auto` for a wallpaper accent) and an icon. Each
  Space gets its own `WKWebsiteDataStore(forIdentifier:)`, so cookies, storage and logins never
  cross over. The store id is a hash of the Space name, so it needs no extra saved state.
  Pinned tabs live in a folder tree per Space; unpinned ("Today") tabs are archived after 12 hours.
- **Wallpaper theming.** `Theme/Theme.swift` watches `NSWorkspace.desktopImageURL` (still images,
  rotating folders, dynamic HEIC, Aerials through a Quick Look thumbnail). `ArcLitePalette` shrinks
  the image to 48x48, buckets the colors and picks a dominant color and accents. Every text color is
  pushed toward black or white until it meets `min-text-contrast` (4.5:1 by default) against the
  estimated sidebar color. Tested on 17 real macOS wallpapers.
- **Arc import.** `ArcLiteImport` reads `~/Library/Application Support/Arc/StorableSidebar.json`
  read only (it opens the file with `Data(contentsOf:)` and never writes near Arc's folder). It maps
  Spaces, pinned tabs, nested folders and Space colors. Today tabs, favourites, history and logins
  are not imported.

Private API in use, each looked up at runtime so a missing one just turns the feature off:
`drawsBackground` (transparent pages), `CGSSetWindowBackgroundBlurRadius` (extra window blur),
`_webProcessIdentifier` (memory per Space in Settings).

## RAM: how it's measured

`bench/run.sh APP N "120 900"` opens the first N pages of `bench/urls-30.txt` in a throwaway
profile, waits, and sums phys_footprint (what Activity Monitor calls Memory) of ArcLite plus every
WebKit process it owns (WebContent, Networking, GPU). Samples at 2 minutes (everything just loaded)
and 15 minutes (settled). Session restore and memory-pressure discards are off in the bench
profile so other apps can't change the result. Every tab is selected once, so all of them load.

The page list is a mix: Wikipedia, HN, GitHub, MDN, BBC, The Verge, Stack Overflow, Ars Technica,
Apple, NYT, Reddit, Figma, Notion and some light sites. Single runs on a Mac with other apps open,
so expect a few percent of noise.

### Baseline (before any changes, 2026-11-07, build `c8bc8f3`)

| Tabs | 2 min | 15 min |
|---|---|---|
| 1 | 167 MB | 167 MB |
| 10 | 1486 MB | 1441 MB |
| 30 | 3320 MB | 3088 MB |

## Rust: what moved and what didn't

Nothing moved. The measurements say it wouldn't help:

- The ArcLite process itself was 32 MB with one tab. `heap` on that process shows the live heap is
  almost all system frameworks (CoreFoundation strings and dictionaries, AppKit layout, the ObjC
  method caches). Our own Swift objects (tabs, Spaces, history, session) are well under 1 MB.
  Rewriting the tab and Space manager or session storage in Rust can save at most that, out of
  167 MB for one tab or about 3 GB for 30.
- 90 to 98 percent of the total is WebKit's per-tab WebContent processes. Rust can't touch those
  without rewriting the engine, which is out of scope.
- **Tab suspension logic** (`TabLifecycle`) is a pure function over a list of tabs that runs every
  30 seconds. It takes microseconds. Moving it gains nothing and adds an FFI boundary.
- **Session storage** writes a small JSON file, debounced. Not a hot path.
- **Arc import** runs once, on demand, on a file of a few hundred KB.
- **Filter list conversion** is the only real CPU work: turning EasyList and EasyPrivacy (113,000
  rules) into WebKit rules takes about 4 seconds in Swift, then WebKit's own compiler takes about 6.
  A Rust converter might cut the 4 seconds, but this runs in the background once every 4 days and
  the result is cached, so nobody waits for it.
- There's no background service that runs all the time; everything lives in the app process.
- Rust isn't installed on this Mac, and adding it would make a fresh clone need two toolchains.

If one of these ever shows up in a profile as a real cost, the converter is the first candidate.

## What changed in this pass

- Custom icon set: 49 SVG icons on one grid, stroke and corner style, replacing every SF Symbol.
  Spaces use them instead of emoji; old emoji map to the nearest icon or the first letter.
- App icon, About window, first-run welcome, Settings window (suspend time, pinned tabs, blocking,
  memory per Space).
- Pinned tabs are never suspended unless `tab-discard-pinned` is on.
- Defaults: content blocking on, tabs suspended after 30 minutes instead of 60. Both were your call.
- Time asleep no longer counts toward tab timers. Before, waking the Mac unloaded every
  background tab at once.
- A page that crashes twice in 30 seconds stops reloading instead of looping.
- Reduce motion is respected: nothing slides, things fade.
- Camera, microphone and location usage messages in Info.plist, and matching entitlements for
  signed builds. Without them, macOS could stop the app when a site asked for the camera.
- docs/config.md had drifted from the schema; a test now catches that.
- Release script, PUBLISHING.md, CONTRIBUTING.md, issue templates. Old build report and QA
  screenshots removed.

## Checks

- Arc import with a real profile: 4 Spaces, 34 pinned tabs, 4 folders, and a second import adds
  nothing. The importer only calls `Data(contentsOf:)` on Arc's file. The in-app import (from the
  welcome screen) then ran on that profile: it added the one pin made in Arc since the last import,
  and afterwards every Arc pin was in ArcLite. Arc's favourites in that file belong to the default
  profile, which none of the Spaces use, so there was nothing to bring over for them.
- Fresh clone: `git clone`, `scripts/build-app.sh`, `swift test` all pass with nothing else installed.
- Hardened runtime: an ad hoc build signed with `--options runtime` and the entitlements loads pages.

## Security review (2026-11-09)

- Engine patches come with macOS and Safari updates, the same WebKit Safari uses. Keeping macOS
  current keeps ArcLite current.
- Bad TLS certificates are rejected (the challenge handler leaves server trust to WebKit) and there
  is no way to click past them.
- Fraudulent site warnings and HTTPS upgrades for known hosts are on (WebKit defaults, checked).
- Downloads get the quarantine flag from WebKit's network process, so Gatekeeper checks them.
- Fixed: pages could open unlimited tabs with window.open without a click.
- Limits: no passkeys (WebKit needs a browser entitlement Apple grants on request), no private
  window, no built-in password manager, and the app's own code hasn't had an outside review.

## Open questions for you

- The name. "ArcLite" uses Arc's name, and Arc is a trademark of The Browser Company. Worth
  renaming before posting publicly. The bundle id `dev.arclite.browser` would change with it.
