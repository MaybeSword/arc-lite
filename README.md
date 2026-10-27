# ArcLite

A small Arc-style browser for macOS: Spaces, pinned and Today tabs, frosted glass, wallpaper theming, and one plain text config file in the style of Ghostty.

## Build and run

```sh
./scripts/build-app.sh          # builds build/ArcLite.app and regenerates docs/config.md
open build/ArcLite.app          # or copy it to /Applications
```

Needs macOS 14+ and Xcode / Swift 6. There are no dependencies.

## Config

`~/.config/arclite/config`. It is created on first launch with every option commented out. Save the file and changes apply live. See **[docs/config.md](docs/config.md)** for every key and the priority rules.

```sh
build/ArcLite.app/Contents/MacOS/ArcLite --validate-config   # exit 0 = ok, 1 = problems (file:line: message)
build/ArcLite.app/Contents/MacOS/ArcLite --show-config
build/ArcLite.app/Contents/MacOS/ArcLite --list-options
```

Problems show as a small notice at the bottom of the window and are logged to `~/Library/Logs/ArcLite/arclite.log`.

## Default keys

| Key | Action |
|---|---|
| ⌘T / ⌘K | New tab (command bar) / command bar |
| ⌘L | Address field |
| ⌘W, ⌘⇧T | Close tab, reopen closed tab |
| ⌃1…⌃5, ⌥⌘← / ⌥⌘→ | Switch Space |
| ⌃Tab / ⌃⇧Tab | Next / previous tab |
| ⌘D | Pin / unpin tab |
| ⌘S | Toggle sidebar (auto-hide) |
| ⌘⇧, | Reload config |
| ⌘, | Open config |
| ⌘F | Find in page (command bar, `find …`) |

All of these can be changed with `keybind = ...`.

## Design decisions (made overnight, unattended)

1. **Not built on Flecha's Chromium fork.** Flecha is Chromium 158 plus about 45 patches. Building it needs a Chromium checkout of roughly 100 GB and hours of compiling, and this Mac had 22 GB free. ArcLite is instead a native Swift/AppKit app on WKWebView (WebKit). It rebuilds Flecha's ideas without its code: Spaces with separate cookies, pinned tabs that return to their URL when closed, Today tabs that archive, the command bar, and Arc import. This was also the better fit for the goals: native NSVisualEffectView glass, a Swift wallpaper watcher, FSEvents, and much less RAM than Chromium. The cost: no Chrome extensions, and Google sign-in works as it does in Safari.
2. **Separate cookies per Space** use `WKWebsiteDataStore(forIdentifier:)`. The ID comes from the Space name, so renaming a Space gives it a fresh cookie jar.
3. **Tab freeze vs. discard.** WebKit has no public freeze API. "Freeze" pauses media and animations (WebKit already throttles hidden views). "Discard" destroys the web view and reloads the tab when you select it. Restored tabs load lazily.
4. **`window-glass-blur`** uses the private `CGSSetWindowBackgroundBlurRadius` call, looked up at runtime. It only matters when `window-glass-opacity` < 1.
5. **Text contrast.** Your brief was cut off at "Text must stay…". I read it as "readable": every text color is adjusted to meet `min-text-contrast` (WCAG, default 4.5).
6. **Keybinds** add to the defaults (as in Ghostty). Other repeatable keys replace their defaults.

## Not done yet

Drag to reorder tabs, folders in pinned tabs, split view, Peek, a history/archive search, multiple windows, a Settings UI (the config file is the settings).
