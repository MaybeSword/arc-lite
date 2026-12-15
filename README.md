# ArcLite

A small Arc-style browser for macOS. It has Spaces with separate cookies, pinned tabs and folders, a Liquid Glass look, colors taken from your wallpaper, and one plain text config file in the style of Ghostty.

It runs on WebKit (the engine in Safari), so it uses much less memory than a Chromium browser.

## Build and run

Runs on macOS 14 or later (Liquid Glass needs macOS 26). Building needs Xcode 26 or later (the macOS 26 SDK). There are no third-party dependencies.

```sh
cd /path/to/arc-lite
./scripts/build-app.sh      # builds build/ArcLite.app and regenerates docs/config.md
open build/ArcLite.app
swift test                  # unit tests
```

Copy `build/ArcLite.app` to `/Applications` if you want it in Launchpad. The app is signed ad hoc, so the first launch from Finder may need right-click, Open.

## Config

One file: `~/.config/arclite/config`. It is created on first launch with every option listed and commented out. Save the file and the browser applies the change right away.

- Every key, its default and the priority rules: [docs/config.md](docs/config.md)
- A complete sample setup: [examples/config](examples/config)
- Open it from the menu (ArcLite, Open Config), with ⌘, or from the command bar.

```sh
APP=build/ArcLite.app/Contents/MacOS/ArcLite
$APP --validate-config   # exit 0 = valid, 1 = problems, printed as file:line: message
$APP --show-config       # effective config
$APP --list-options      # every key with its description
$APP --config PATH       # run with another config (state is kept next to it)
```

Problems show as a small notice at the bottom of the window. The same text goes to `~/Library/Logs/ArcLite/arclite.log`.

## Import from Arc

1. Quit Arc (so its sidebar file is fully written).
2. In ArcLite press ⌘K, type `Import from Arc`, press Enter.
3. Choose pinned tabs, folders, Favorites, Today tabs or browsing history, then click **Import**. Spaces, colors and icons come along automatically.

ArcLite reads `~/Library/Application Support/Arc/StorableSidebar.json` (change it with `arc-import-path`). History is opt-in and uses temporary copies of linked profiles’ History databases. ArcLite leaves Arc’s files unchanged. Sign in to sites again after migration. See [Importing from Arc](docs/arc-import.md).


## Moving your daily browsing over

- Use **Passwords → Import Passwords from CSV** to select an exported password file. Existing entries are preserved. Remove the plaintext export when finished. **Passwords for This Site** requires local authentication and uses the current HTTPS origin. All Spaces in one ArcLite profile share these Keychain entries.
- Press **⌘⇧J** to see transfer progress, cancel downloads or reveal completed files in Finder. Clearing the list leaves downloaded files intact.
- Right-click a sidebar tab and choose **Rename Tab**. Save an empty name to return to the page title.
- With history enabled, **⌘⇧T** can restore closed tabs after restarting. Unsaved form contents are not restored.
- Sized sign-in popups open in separate windows. Set `popup-windows = false` to keep them in tabs.
- Chrome extensions and active login sessions do not transfer. Keep Arc available until you have checked your essential sites.

## Sidebar, windows and Peek

- **Drag** tabs and folders to reorder them. Drop a Today tab on the pinned section to pin it, or a pinned tab below New Tab to unpin it. Drop a tab on a Space button to move it there. Links dragged in from a page or another app open where you drop them.
- **Folders** nest. Right-click a tab and choose Add to New Folder, or right-click empty sidebar space and choose New Folder. Double-click a folder (or right-click, Rename Folder) to rename it in place.
- **Windows** (⌘N) share the same Spaces and tabs. Each window shows its own Space and selected tab. A page is on screen in one window at a time; the other window shows "Show Here".
- **Peek**: a link from a pinned tab to another site, or any shift-click, opens in a floating card. Escape closes it, the expand button keeps it as a tab. `peek = shift-click` or `peek = off` changes this.

## History, archive and blocking

- The command bar mixes in pages you visited and tabs you closed. Type `history:` or `archive:` first to search only those. Choosing an archived tab reopens it in its own Space. History is kept per Space in `history.json`, closed and auto-archived tabs in `archive.json`, both next to `state.json`.
- `content-blocking = true` turns on ad and tracker blocking with EasyList and EasyPrivacy (downloaded only while it is on, cached, refreshed every 4 days). `content-blocker-allow = example.com` turns it off for one site. Details: [docs/design/06-sidebar-windows-blocking.md](docs/design/06-sidebar-windows-blocking.md).

## Engine version

There is no Chromium version to bump. ArcLite uses the WebKit that ships with macOS, so a macOS update updates the engine. Why WebKit and not Chromium: [docs/design/01-engine-webkit.md](docs/design/01-engine-webkit.md).

## Default keys

| Key | Action |
|---|---|
| ⌘T | New tab (opens the command bar) |
| ⌘K | Command bar |
| ⌘L | Address field |
| ⌘W, ⌘⇧T | Close tab, reopen closed tab |
| ⌃1 to ⌃5, ⌥⌘← ⌥⌘→ | Switch Space |
| ⌃Tab, ⌃⇧Tab | Next, previous tab |
| ⌘D | Pin or unpin tab |
| ⌘S | Toggle sidebar |
| ⌘⇧, | Reload config |
| ⌘, | Open config |
| ⌘F | Find in page |
| ⌘N | New window |
| Shift-click a link | Peek |

Change any of them with `keybind = ...`. `keybind = cmd+s=unbind` removes one.

## Layout

| Path | What |
|---|---|
| `Sources/ArcLite/Config` | Schema, parser, watcher, keybinds |
| `Sources/ArcLite/Browser` | Window controller, tabs, Spaces, tab lifecycle, user CSS |
| `Sources/ArcLite/UI` | Sidebar, address bar, command bar, glass |
| `Sources/ArcLite/Theme` | Theme rules and wallpaper watcher |
| `Sources/ArcLitePalette` | Palette extraction and contrast (module) |
| `Sources/ArcLiteImport` | Arc sidebar parser (module) |
| `docs/design` | Notes on each design choice |

## License

MIT. See [LICENSE](LICENSE). No code from Flecha or Crest is used.
