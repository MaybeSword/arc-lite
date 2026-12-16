# ArcLite

A small Arc-style browser for macOS. Vertical tabs in a sidebar, Spaces that keep their own logins,
pinned tabs and folders, a command bar, and colors that follow your wallpaper. It runs on WebKit,
the engine Safari uses, and it's built to use as little memory as it can.

![ArcLite with the sidebar, pinned folders and Spaces](docs/screenshot.png)

## Why I made this

I liked how Arc works: tabs on the side, Spaces for work and personal stuff, pinned tabs that
reset when you close them, and tabs that clean themselves up after a day. Two things kept bugging
me. It's a Chromium browser, so it gets heavy fast, and it isn't getting new features anymore.

So this is the part of Arc I actually use, on top of WebKit, in plain Swift with no dependencies.
Everything you'd want to change is in one text file, the way Ghostty does it.

## Memory

Measured with `bench/run.sh`: the same pages, a fresh profile, and the total of the app plus every
WebKit process it owns (what Activity Monitor calls Memory).

MEMORY_TABLE

Most of the drop comes from two defaults: ads and trackers are blocked, so news sites load a lot
less, and tabs you haven't looked at in 30 minutes are unloaded until you click them. Pinned tabs,
and tabs playing sound or using the camera, are never unloaded. [docs/memory.md](docs/memory.md)
explains how it works.

## What works

- Spaces, each with its own cookies and logins. Switch with ⌃1 to ⌃5.
- Pinned tabs with nested folders, drag to reorder, pinned tabs going back to their URL when closed.
- Unpinned tabs archived after 12 hours, searchable afterwards with `archive:` in the command bar.
- A command bar (⌘K) for open tabs, history, commands and search.
- Peek: links from a pinned tab to another site open in a floating card.
- Frosted glass sidebar, Liquid Glass on macOS 26, colors picked from your wallpaper with text
  kept readable on any of them.
- Ad and tracker blocking with EasyList and EasyPrivacy, on by default, with a per-site allow list.
- Import from Arc: Spaces, pinned tabs, folders and Space colors. It only reads Arc's file.
- Your own CSS for every page or for one site, applied live as you save.
- Multiple windows, find in page, downloads, zoom.

## What doesn't work yet

- Browser extensions. WebKit in an app can't run Chrome or Safari extensions.
- Sync between Macs.
- A built-in password manager. 1Password, Bitwarden and the like work through their desktop
  apps' autofill, not through an extension.
- Split view, Little Arc, Boosts (user CSS covers part of it) and the favourites row.
- Importing Arc's unpinned tabs, history or logins. Arc doesn't keep logins in a file ArcLite can
  read anyway.

## Build it

You need macOS 14 or later and Xcode 26 or later. Nothing else.

```sh
git clone <this repo> arclite
cd arclite
./scripts/build-app.sh      # builds build/ArcLite.app
open build/ArcLite.app
swift test                  # the tests
```

The build is signed ad hoc, so macOS may ask you to confirm the first launch (right-click the app,
Open). [PUBLISHING.md](PUBLISHING.md) has the steps for a signed, notarized release.

## Setting it up

The first launch writes `~/.config/arclite/config` with every option in it, commented out.
Change a line, save, and the browser picks it up right away. ⌘, opens a small Settings window
for the things people change most (when tabs get unloaded, blocking), and it writes to the
same file.

```
space = Personal,auto,house
space = Work,#5e81ac,briefcase
tab-discard-timeout = 30m
sidebar-position = right
```

Every option is in [docs/config.md](docs/config.md), and [examples/config](examples/config) is a
full setup to copy from. If a line is wrong, a small notice says which file and line, and the
rest of the file still applies.

```sh
APP=build/ArcLite.app/Contents/MacOS/ArcLite
$APP --validate-config      # check the file without starting the browser
$APP --list-options         # every option with a short description
$APP --config PATH          # run with a different config and its own profile
```

## Moving over from Arc

Quit Arc first so its sidebar file is fully written. Then in ArcLite press ⌘K and pick Import
from Arc. Spaces, pinned tabs and folders show up; running it again doesn't duplicate anything.
Details in [docs/arc-import.md](docs/arc-import.md).

## Keys

| Key | What it does |
|---|---|
| ⌘T | New tab |
| ⌘K | Command bar |
| ⌘L | Address field |
| ⌘W, ⌘⇧T | Close tab, reopen it |
| ⌃1 to ⌃5 | Go to a Space |
| ⌃Tab, ⌃⇧Tab | Next, previous tab |
| ⌘D | Pin or unpin |
| ⌘S | Show or hide the sidebar |
| ⌘F | Find in page |
| ⌘N | New window |
| ⌘, | Settings |
| Shift-click a link | Peek |

Any of them can be changed with `keybind = ...` in the config.

## Where things are

| Path | What |
|---|---|
| `Sources/ArcLite/Browser` | Tabs, Spaces, suspending, blocking, history |
| `Sources/ArcLite/UI` | Sidebar, command bar, glass, Settings, icons |
| `Sources/ArcLite/Config` | The config schema, parser and file watcher |
| `Sources/ArcLite/Theme` | Wallpaper watching and theme rules |
| `Sources/ArcLitePalette` | Picking colors from the wallpaper |
| `Sources/ArcLiteImport` | Reading Arc's sidebar file |
| `Resources/Icons` | The icon set, as SVG |
| `bench` | Memory benchmark and soak test |
| `docs` | How the pieces work |

## License

MIT. See [LICENSE](LICENSE). Contributions are welcome; [CONTRIBUTING.md](CONTRIBUTING.md) has
the short version of how.
