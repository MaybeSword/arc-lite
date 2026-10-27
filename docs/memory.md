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

## Results (2026-10-26, macOS 26, Apple Silicon, release build)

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
