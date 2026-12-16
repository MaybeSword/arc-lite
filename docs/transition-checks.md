# ArcLite transition checks

The integration copy starts from `71d2789`. Keep Arc installed while checking your workflow. Opening ArcLite normally uses its existing profile. For a trial with separate settings, cookies, passwords and session data, run the following from this checkout.

```sh
mkdir -p build/trial
open -n build/ArcLite.app --args --config "$PWD/build/trial/config"
```

Keep that path stable to reuse the trial profile. Imported browsing data remains in the trial directory. Passwords go to a separate macOS Keychain service shared by the trial's Spaces. Clearing the trial directory does not delete Keychain items.

1. Quit Arc. Use **⌘K → Import from Arc**. Check multiple Spaces, nested folders, Favorites, Today order and duplicate links. History is optional. Repeat the import and check that existing tabs stay in place.
2. Rename a tab, close another, quit and relaunch with the same config. Confirm the custom title survives and **⌘⇧T** reopens the closed tab in its original Space.
3. Check that the sites you use most are still signed in after the import, in the right Space. Try a sign-in flow that uses a sized popup. Verify the site receives the result and the popup closes.
4. Try **Passwords → Passwords for This Site** and **Passwords → Fill Address** on a site you trust. Confirm that a login is not offered on a different HTTPS site.
5. Download two files with the same name. Check **⌘⇧J**, cancellation, Finder reveal, and that clearing the list leaves files intact. Check quarantine metadata before trusting downloaded software.
6. Check notification allow, deny and reset in a normal desktop session. The WebKit page loads timed out in the restricted test environment.

## Remaining gaps

- Chrome extensions, Arc sync, Split View and Little Arc are unavailable in this build.
- Closing a tab checks tracked unsent text. It cannot detect every website's custom unload handler.
- Download retry and per-site blocked-popup controls remain unfinished.
- Live authentication, Keychain operations, real-profile imports, and video wallpaper decoding still need desktop verification.

## Running all tests

Use a folder containing the EasyList and EasyPrivacy snapshots, named `easylist.txt` and `easyprivacy.txt`. The full runner reads the current Arc sidebar and system wallpapers. Set `ARC_SIDEBAR_FILE` to use a separate sidebar export. The importer reports aggregate counts.

```sh
FILTER_LIST_DIR=/path/to/lists scripts/test-full.sh
```

On hosts that cannot launch WebKit content processes, use the explicit in-process mode.

```sh
ARCLITE_HEADLESS=1 FILTER_LIST_DIR=/path/to/lists scripts/test-full.sh
```

This runs the same notification assertions using JavaScriptCore, a minimal DOM adapter and the native message handler. It does not verify WebKit IPC or Notification Center delivery. Run the desktop mode on an unrestricted Mac for those WebKit checks. The headless runner locates FFmpeg for the video test. ArcLite itself only attempts software decoding when you explicitly set `ARCLITE_FFMPEG` to a trusted absolute executable path, and only for system desktop videos after native decoding fails.
