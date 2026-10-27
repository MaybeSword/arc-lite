# Morning report (live log)

Last update: see the bottom of this file.

## Base chosen: native WebKit (Swift + AppKit + WKWebView)

- **Flecha:** cloned and read. It is Chromium 158 plus about 45 patches and a TypeScript shell extension. A build needs about 50 to 70 GB of disk (source, toolchains, `out/`). This Mac had 20 GB free. It cannot build here. Failed at Phase 1.
- **Crest** (pauljoda/Crest, MPL-2.0): cloned and read. It is 240k lines of Swift. Its Chromium engine is also a source build of about 10 GB of source plus build output, so it cannot build here either. It also has a WebKit-only `Crest` scheme; I time-boxed a test build of it (result below).
- **CEF fallback:** not used. You were awake at about 23:40 and chose to stay on WebKit because you want low RAM use. WebKit also lets every feature (0 to 7) ship, while the CEF rule allowed only 0, 1, 3 and 4.
- **Result:** ArcLite is my own native browser (about 2,500 lines). It reuses no code from Flecha or Crest. It rebuilds their ideas: Spaces with separate cookies, pinned tabs that return to their URL, Today tabs that archive, a command bar and Arc import.

## Feature status

| # | Feature | Status |
|---|---|---|
| 0 | Config system | in progress |
| 1 | Build, tabs, address bar | works (first build) |
| 2 | Spaces, pinned tabs, cookies per Space | works (first build) |
| 3 | Frosted glass | works (first build) |
| 4 | Wallpaper theming | works (first build) |
| 5 | Arc import | partial: no folders yet |
| 6 | Tab freeze and discard | works (first build), not measured |
| 7 | User CSS | works (first build), not tested |

## Log

- 23:20 First build launched. Screenshots taken. Hot reload and error notice confirmed.
- 23:45 You asked for a Safari-like, Apple-native UI. Added to the plan for the glass/UI agent.
- 23:50 Moved work to `~/dev/arc-lite`, branch `overnight-mvp`. Writing config unit tests.
- 23:50 Crest WebKit test build was blocked by the session's safety check (it runs a third-party project's build scripts). Not needed after your choice of WebKit. Crest code is not used.
- 23:52 checkpoint-0: config core with 14 unit tests. Fixed a reload stall on very long unknown keys. Fixed default keybinds being listed twice when uncommented.
- 23:53 Swarm started: UI/glass, palette, importer, tab lifecycle, user CSS. Each works in its own git worktree.
- 23:58 Importer merged. Real Arc file (read from a /tmp copy, then deleted): 4 Spaces, 37 pinned tabs, 4 folders, depth 1. An independent Python count matches. Fixtures use only example.com URLs.
- 00:00 User CSS merged, checkpoint-7. Runs in an isolated WebKit content world. Live edits confirmed on screen (docs/screens/css-*.png).
- 00:01 Pinned folders added to the model, saved state and import. Sidebar folder display comes after the UI merge.
- 00:05 Palette merged (checkpoint-4). New `ArcLitePalette` module. 8 synthetic wallpapers, all text at 10:1 or better. Fixed: text could miss 4.5:1 on mid-grey backgrounds. Fixed: greys counted as red when picking accents.
- 00:07 Tab lifecycle merged (checkpoint-6). 20 light tabs: 803 MB footprint loaded, 113 MB after discarding 19 (docs/memory.md). Tabs playing audio or using camera or mic are never frozen or discarded. Discarded tabs keep back history and scroll position.
- 00:12 UI merged (checkpoint-3). Safari-style sidebar, Liquid Glass on macOS 26, Spotlight-style command bar. Collapsible pinned folders added. Test runs with `--config` now keep their own state, cookies and log.
- 00:14 Review loop 1, code review merged. Fixed: a Space briefly removed from the config lost its pinned tabs (data loss). Fixed: pages could open other apps through URL schemes with no click. Fixed: favicon fetches shared one cookie jar across Spaces. Fixed: download file names could escape the downloads folder. Log now rotates at 2 MB.
- 00:17 Review loop 1, theming and importer merged. 17 real wallpapers tested. Fixed: secondary text missed 4.5:1 on light wallpapers. Fixed: a rotating-wallpaper folder was themed from the folder icon. Re-import adds no duplicates. Real Arc file maps to 4 Spaces and 37 pinned tabs.
- 00:25 Review loop 1 done (QA, config, code review, theming and importer). No crashes found. Cookie isolation between Spaces confirmed on screen and on disk. Fixed: invalid UTF-8 made the whole config silently fall back to defaults. Fixed: a huge config hung the app (4 MB limit now). Fixed: CRLF doubled line numbers. Fixed: switching glass style live hid the toolbar. Fixed: closing the active pinned tab left nothing selected. 6 more hard-coded values became keys.
- 03:40 Paused about 3 hours: the API usage limit was hit. Work resumed when it reset.
- 04:00 Review loop 2 done (QA, memory, code review). No crashes. Fixed: an unreadable state.json was overwritten (now backed up). Fixed: opening a link before launch finished could crash. Fixed: the window was freed on close but still used. Fixed: each closed tab leaked its script controller (20, 40, 60 left after 3 cycles; now 0). Fixed: cmd+F became a web search. Fixed: commands never came first in the command bar. Memory: 20 sites take about 820 MB, about 102 MB after discard. The app process stays at about 50 MB.
