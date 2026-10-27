# Memory: tab freeze and discard

## How tabs are unloaded

`Browser/TabLifecycle.swift` decides; `BrowserController` applies. Every `tab-lifecycle-interval`
(default 30s) each tab gets one action:

| Action | When | Effect |
|---|---|---|
| freeze | idle > `tab-freeze-timeout` (15m) | media paused and suspended, CSS/JS animations paused. Web view stays. |
| discard | idle > `tab-discard-timeout` (60m) | web view released, so its WebContent process exits. Reloads when selected. |
| archive | unpinned, idle > `tab-archive-timeout` (12h) | tab closed (Arc behavior). |

Never touched: the visible active tab, tabs playing audible media, tabs using camera or microphone.
Freeze and discard skip `tab-freeze-exclude` domains (subdomains match: `slack.com` covers
`app.slack.com`, not `evilslack.com`; `*.x.com` and `.x.com` also work). The selected tab of
another Space is never archived. "Idle" counts from the later of last selection and web view
creation, so a tab is never discarded right after it loaded.

Audio detection: a user script in every frame (`Browser/MediaTracker.swift`) reports when any
unmuted `<audio>`/`<video>` starts or stops playing. Muted autoplay videos do not count. Web Audio
without a media element is not seen.

Discard keeps history: before the web view goes away, `WKWebView.interactionState` is saved and
assigned to the new web view on reload, so back/forward history and scroll position come back
(`tab-discard-keep-history`). Checked in a standalone test: after restore, `canGoBack` was true and
`scrollY` was 3000 as before. The state lives in memory only (not saved across launches).
No page snapshot is kept: the sidebar already shows discarded tabs dimmed, and a bitmap per tab
would cost more RAM than it saves.

Memory pressure: `tab-discard-on-memory-pressure` (default true) listens to
`DispatchSource.makeMemoryPressureSource`. On a warning it discards least recently used background
tabs, keeping the `tab-memory-pressure-keep` (default 2) most recent ones. On critical it keeps
none. The same protections apply (active, media, capture, excluded). Not exercised live: simulating
pressure affects the whole machine.

## Measuring

`scripts/measure-memory.sh [PID]` sums one ArcLite process plus the WebKit XPC processes it owns.
WebKit helpers are children of launchd, so parent pids are useless; `launchctl print pid/<PID>`
lists the XPC services that instance created, which is exact per instance and needs no root.
It prints RSS (`ps`) and phys_footprint (`footprint`, what Activity Monitor calls Memory).
Footprint is the better number: RSS counts shared framework pages in every process and drops when
macOS compresses pages, while footprint includes compressed memory.

Hidden flag for repeatable runs: `ArcLite --open-urls-file FILE` opens each line as a tab at launch.

Hidden measurement signals (only with `--open-urls-file`): `kill -USR1 PID` re-reads the URL
file and selects the tab showing each URL, or opens one (so a discarded tab reloads);
`kill -USR2 PID` closes every unpinned tab. No UI scripting or Accessibility permission needed.

Leak checks: `heap PID` counts live objects by class (`NSKVONotifying_WKWebView`,
`WKUserContentController`, `WeakScriptHandler`, `Tab`); `leaks PID` lists unreferenced memory.

## Results (2026-10-27, macOS 26.6.2, Apple Silicon, 16 GB, release build)

Method: `open -n "$PWD/build/ArcLite.app" --args --config /tmp/arclite-mem2/config --open-urls-file FILE`,
private config with `restore-session = false`, `tab-lifecycle-interval = 10s` and
`tab-discard-on-memory-pressure = false` (so a system pressure event cannot discard tabs mid-run).
Sites: the same 20 light sites as below. `scripts/measure-memory.sh PID` for totals (the instance plus
its own WebContent, Networking and GPU processes). Each opened tab is selected, so all 20 loaded;
lazy restore does not apply. Stages changed live through the private config.

| Scenario | WebContent processes | Footprint MB | RSS MB | Method | Date |
|---|---|---|---|---|---|
| App, no tabs | 0 | 26 | 85 | launched with an empty URL file, idle 30s | 2026-10-27 |
| App, 1 blank tab | 1 | 71 | 155 | `about:blank`, idle 40s | 2026-10-27 |
| 20 sites + blank tab, loaded | 21 | 819 to 839 | 663 to 1054 | 2 min after opening | 2026-10-27 |
| Same, frozen | 21 | 797 to 812 | 717 to 746 | `tab-freeze-timeout = 20s`, 1 and 2 min later | 2026-10-27 |
| Same, discarded | 1 | 102 | 200 | `tab-discard-timeout = 20s`, 45s and 75s later | 2026-10-27 |
| 3 discarded tabs reselected | 4 | 216 | 298 | SIGUSR1 on 3 URLs (Wikipedia, python.org, HN), 45s later | 2026-10-27 |
| 20 tabs open, cycle 1 / 2 / 3 | 20 | 699 / 804 / 818 | 655 / 1185 / 792 | SIGUSR1 then 60s | 2026-10-27 |
| All closed, cycle 1 / 2 / 3 | 0 | 62 / 63 / 69 | 151 / 158 / 155 | SIGUSR2 then 30s | 2026-10-27 |

The ArcLite process alone: 26 MB with no tabs, 30 MB with one blank tab, 50 to 53 MB with 20 tabs,
47 to 53 MB after each close cycle. It does not grow from cycle to cycle.

Freezing does not change footprint in a meaningful way (about 3 percent, inside run to run noise).
It stops work (media, animations; WebKit already throttles timers in hidden views), it does not
free memory. Discarding is what frees memory: 21 to 1 WebContent processes, about 820 to 102 MB.
Reselecting a discarded tab reloads it in a new WebContent process (here 28 to 62 MB each).

Object counts from `heap` in the open/close cycles (20 tabs, 3 cycles):

| After | WKWebView | WKUserContentController + WeakScriptHandler, before fix | same, after fix |
|---|---|---|---|
| cycle 1 closed | 0 | 20 | 0 |
| cycle 2 closed | 0 | 40 | 0 |
| cycle 3 closed | 0 | 60 | 0 |

Web views and WebContent processes were always released. The leak was WebKit retaining each
web view's `WKUserContentController` through its script message handler, so every closed,
discarded or archived tab kept its controller, the MediaTracker handler and the user scripts
(including the user CSS source). Small per tab (a few KB, more with large user CSS), but it
grew without bound. Fixed: `destroy()` calls `MediaTracker.uninstall`, which removes the
handlers and scripts once no other live web view (a popup or its opener) shares the controller.
`MediaTrackerTests` reproduces the retention and checks the fix.

`leaks PID` after the cycles reports about 290 objects, 14 KB, all in system frameworks
(LinkServices XPC connections, the tokens of AppKit local event monitors installed once at
launch). Same size before and after the cycles, so not growing.

Caveats:
- Single run per scenario on a machine with other apps running. Footprint varies about 2 to 5
  percent between back-to-back samples; RSS varies far more because macOS compresses idle pages.
- Light sites only. Heavy web apps cost more per tab and save more when discarded.
- In an earlier run with `tab-discard-on-memory-pressure` on (the default), a real macOS memory
  pressure warning discarded 18 of 21 tabs, keeping the active tab and the 2 most recent. That
  path works live; it was turned off for the table above so it would not skew results.
- No comparison with Safari or other browsers: the user's browsers were not touched, and no
  measurement was made of them.

### Earlier run (2026-10-26, before the controller leak fix)

Method: `open -n build/ArcLite.app --args --config /tmp/arclite-lifecycle/config --open-urls-file urls.txt`
with `restore-session = false`, 20 light sites (example.com, 5 Wikipedia articles,
developer.apple.com, gnu.org, python.org, rust-lang.org, go.dev, swift.org, news.ycombinator.com,
lite.cnn.com, text.npr.org, iana.org, w3.org, developer.mozilla.org, debian.org, httpbin.org/html).
Waited about 2 minutes for loads to settle, measured. Then set `tab-discard-timeout = 1m` and
`tab-lifecycle-interval = 10s` in that private config (live reload), waited 40s, measured.

| | WebContent processes | Footprint total | RSS total |
|---|---|---|---|
| 20 tabs loaded | 20 | 803 MB | 693 MB |
| after discard (1 active tab left) | 1 | 113 MB | 161 MB |

Breakdown before: ArcLite 51 MB, 20 WebContent 678 MB, Networking 53 MB, GPU 21 MB.
After: ArcLite 49 MB, 1 WebContent 24 MB, Networking 23 MB, GPU 17 MB.
So each discarded tab of a light site freed about 34 MB of footprint on average.

Caveats:
- Single run, light sites. Heavy apps (Gmail, Figma) cost far more per tab, and save more.
- Right after loading, RSS was about 1.6 GB and fell to about 700 MB within a minute as macOS
  compressed idle pages; footprint was steadier (881 then 803 MB). Numbers depend on system
  memory pressure at the time.
- Other ArcLite instances were running from other worktrees; only this instance's pid and its
  launchd-listed helpers were counted. They share `state.json`, which does not affect memory.
- Networking and GPU processes stay alive while any tab exists; they are per app, not per tab.
