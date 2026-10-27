# Morning report

Finished at about 04:30. Branch `overnight-mvp` in `~/dev/arc-lite`. Nothing was pushed.

## Start here

```sh
open ~/dev/arc-lite/build/ArcLite.app
```

To rebuild:

```sh
cd ~/dev/arc-lite
./scripts/build-app.sh     # builds build/ArcLite.app, regenerates docs/config.md
swift test                 # 121 tests, 0 failures, 3 skipped (they need real files)
```

Your config is at `~/.config/arclite/config`. It lists all 64 options, commented out. `⌘,` opens it. Save and the browser changes right away.

## Things to know first

**Done (Oct 27):** you answered both system dialogs and emptied the Trash, so items 1, 2 and 4 below are finished.

1. **Two system dialogs may be on screen.** Click **Deny** on "xcodebuild wants to use ... github.com" (left over from my stopped Crest build test). Click **Don't Allow** on "Allow ArcLite to find devices on local networks?" unless you browse local dev servers on other machines.
2. **Test cookies.** Before 00:20, test runs used the real WebKit stores of the default "Personal" and "Work" Spaces. They may hold cookies from httpbin.org, github.com and other test sites. To start clean, quit ArcLite and run:
   `rm -rf ~/Library/WebKit/dev.arclite.browser`
   I did not delete it because your rules say never to delete files outside `~/dev/arc-lite`.
3. **I reset ArcLite's session file** (`~/Library/Application Support/ArcLite/state.json`) to empty, because test agents had filled it with 33 test tabs. You had not used ArcLite yet. I also replaced the generated config with the current one (64 options). You had not edited it.
4. **Leftovers outside the repo** that you can delete: `~/Desktop/Developer/arclite` (my first draft, before your full brief arrived), `~/Desktop/Developer/flecha` and `~/dev/crest-investigate` (clones read in Phase 1), and `/tmp/arclite-*` (test configs).

## Base: native WebKit, not Chromium

| Candidate | Result |
|---|---|
| Flecha | Failed Phase 1. Chromium 158 plus 45 patches. A build needs 50 to 70 GB of disk and 4 to 8 hours. This Mac had 20 GB free. |
| Crest (pauljoda/Crest, MPL-2.0) | Failed Phase 1. Its Chromium engine is also a source build (10 GB source plus build output). Its WebKit-only scheme was not built: the session's safety check blocked running a third-party project's build scripts. |
| CEF fallback | Not used. You were awake at about 23:40 and chose WebKit for low RAM. The CEF rule also allowed only features 0, 1, 3 and 4. |
| **ArcLite (chosen)** | Swift, AppKit and WKWebView. No third-party dependencies. No code from Flecha or Crest. MIT license. |

## What works, what is partial, what failed

| # | Feature | Status | Notes |
|---|---|---|---|
| 0 | Config system | **Works** | One schema makes the parser, default file, validation, `--list-options` and docs/config.md. FSEvents hot reload. Errors name file and line, keep the last good value, and go to the log. `--show-config`, `--validate-config`, `--list-options`. Menu: Open Config, Reload Config. |
| 1 | Build, tabs, address bar | **Works** | Tabs, address bar, back and forward, command bar, find in page, downloads, zoom. |
| 2 | Spaces, pinned tabs, cookies per Space | **Works** | Cookie isolation confirmed in the app and on disk (QA loop 1). Spaces come from the config. Pinned tabs return to their URL when closed. Collapsible pinned folders. |
| 3 | Frosted glass | **Works** | Liquid Glass on macOS 26 (NSGlassEffectView), classic NSVisualEffectView otherwise. Material, opacity, blur and blending come from the config. Safari-style sidebar and Spotlight-style command bar, as you asked. |
| 4 | Wallpaper theming | **Works** | The palette comes from the current wallpaper, including rotating folders, dynamic HEIC and Aerials. It updates when the wallpaper changes. All text meets 4.5:1 contrast on 17 real macOS wallpapers. |
| 5 | Arc import | **Works** | Spaces, pinned tabs, folders, Space colors and emoji. Your real file maps to 4 Spaces, 37 pinned tabs, 4 folders (an independent count matches). Re-import adds no duplicates. |
| 6 | Tab freeze and discard | **Works** | Discard frees memory. Freeze only pauses media and animations; it saves almost no memory. Tabs playing audio or using the camera are never touched. Memory pressure discards old tabs. |
| 7 | User CSS | **Works** | `user-css` and `site-css` through WKUserScript in an isolated content world. Live edits confirmed on screen. |

**Partial:**
- Nested Arc folders show as one level named "Outer / Inner". Collapsing a parent does not hide the child folders.
- Empty Arc folders are not imported (ArcLite folders exist only through their tabs).
- No drag to reorder tabs. No split view, no Peek, one window only.
- Keybinds were tested by QA with real key presses. F13 to F20 work only on keyboards that have them.

**Failed:** nothing.

## Test results

- **Unit tests:** 121, 0 failures, 3 skipped (they need the real Arc file or real wallpapers).
- **Review loops:** 3. Each used fresh agents that did not write the code. Loop 3 found no crash-level bugs, so I stopped there.
- **Crash hunting:** 3,700 random key presses, 550 rapid config rewrites, window close and reopen, quitting while tabs load. No crash reports at any point.

| Loop | Agents | Main fixes |
|---|---|---|
| 1 | QA, config, code review, theming and importer | Space data loss on rename, pages launching apps by URL scheme, favicon cookie sharing, unsafe download names, invalid UTF-8 config ignored, huge config hang, CRLF line numbers, live glass switch hid the toolbar |
| 2 | QA, memory, code review | Unreadable session overwritten, crash opening a link at launch, window freed on close, a script controller leaked per closed tab, ⌘F searched the web, commands never ranked first |
| 3 | QA, code review | Session overwritten when also not backed up, file read scope, reopen into the wrong Space, command bar reopened during its fade, find-next, re-downloads on reopen |

**Screenshots (41):** `docs/screens/`. The best views are `ui-light.png`, `ui-dark.png`, `ui-command-bar.png`, `qa3-arc-import-folder.png`, `qa-beta-no-cookie.png` (cookie isolation) and `css-2-live-edit.png`.

## Memory

From docs/memory.md (release build, 20 light sites, macOS 26.6, M4 with 16 GB):

| Scenario | WebContent processes | Footprint |
|---|---|---|
| App, no tabs | 0 | 26 MB |
| 20 sites loaded | 21 | about 820 MB |
| Same, frozen | 21 | about 800 MB |
| Same, discarded | 1 | 102 MB |
| 3 discarded tabs reselected | 4 | 216 MB |

The app process itself stays at about 50 MB with 20 tabs. It does not grow over open and close cycles.

## Update, Oct 27 morning: the next 5 are built

Branch `next-five` (from `overnight-mvp`). Nothing was pushed. 147 unit tests pass (2 skipped).

| # | Feature | Checked in the app |
|---|---|---|
| 1 | Drag to reorder tabs and folders, pin or unpin by dragging, drop on a Space, new folder, rename in place | Yes: a Today tab dragged into a folder, a pinned tab moved to the top, a folder renamed, all saved |
| 2 | Real nested folders, empty Arc folders kept, old state files converted | Yes: Docs › Inner › Doc 2 and an empty folder shown |
| 3 | History and archive search in the command bar (`history:`, `archive:`) | Yes: visited pages listed with Space and time |
| 4 | Multiple windows (⌘N, File > New Window) and Peek | Yes: Peek card, Open as Tab, second window, "Show Here" placeholder, window close |
| 5 | Content blocking (`content-blocking = true`, off by default) | Yes: a blocked image was never requested and an allowed one loaded. Real EasyList and EasyPrivacy compile to 110,000 rules in about 3 s |

Notes:
- Your config file was not touched. The 10 new keys use their defaults; `--list-options` shows them.
- Extra windows are not restored at launch, only the main one.
- Cleanup: the leftover folders and the test cookie store were moved to the Trash (`~/.Trash/arclite-cleanup-075315`), not deleted. Empty the Trash to free the space.

### Bug fixes after that

- A session file missing a field was set aside as unreadable. It now loads, with defaults for what is missing.
- A link dropped on the toolbar or address area of the sidebar was pinned at the top. Drops now count only over the tab list.
- Renaming a folder stopped when another tab opened or closed. The rename now keeps going.
- Reopening a tab from the archive left it in ⌘⇧T's list (and the reverse), so it could open twice. Both lists now stay in step.
- In the command bar, "content bl" now ranks "Turn Content Blocking Off" first. A query can match the start of any word in a command's name.
- Sorting a config with thousands of problems took 2.5 s; it now takes well under 1 s.
- ⌘N, Escape on the command bar and Escape on Peek were checked with real key presses and work. Earlier misses came from the test tool, not the app.

## Next 5 things, ranked (original list)

1. **Drag to reorder** tabs, pinned tabs and folders in the sidebar. A way to make and rename folders in the app.
2. **Real nested folders** (a tree, not "Outer / Inner" names), and keep empty Arc folders.
3. **History and archive search** in the command bar (Arc's Today archive is closed tabs only right now).
4. **Multiple windows** and a small Peek window for links from pinned tabs.
5. **Content blocking** with WKContentRuleList (EasyList), with a config key to switch it on. It would also cut memory on heavy sites.

## Docs

- `README.md`: build steps, config, Arc import, why there is no Chromium version to bump.
- `docs/config.md`: every option and the priority rules (generated).
- `examples/config`: a complete sample setup.
- `docs/design/`: notes on each design choice.
- `docs/memory.md`, `docs/theming-tests.md`, `docs/arc-import.md`, `docs/user-css.md`.

## Checkpoints

The tags are `checkpoint-0` to `checkpoint-7` and `checkpoint-final`. Feature branches and review branches are kept.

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
- 04:10 Review loop 3 done (QA, code review). No crash-level bugs. Stopped looping.
- 04:25 Final fixes: command bar reopen race, find-next, reopen history. Final build. Report written.
