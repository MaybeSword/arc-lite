# Memory

Almost all of a browser's memory goes to the pages, not the app around them. In ArcLite each
loaded tab has its own WebKit WebContent process; the ArcLite process itself stays around 30 to
50 MB. So saving memory mostly means loading less (content blocking) and keeping fewer tabs loaded
(suspending).

## How tabs are suspended

`Browser/TabLifecycle.swift` decides; `BrowserController` applies. Every `tab-lifecycle-interval`
(30 seconds) each tab gets at most one action:

| Action | When | Effect |
|---|---|---|
| freeze | idle > `tab-freeze-timeout` (15m) | media paused, animations stopped. Saves CPU, not memory. |
| discard | idle > `tab-discard-timeout` (30m) | web view released, its WebContent process exits. Reloads when selected. Settings calls this suspending. |
| archive | unpinned, idle > `tab-archive-timeout` (12h) | tab closed and kept in the archive, like Arc. |

Never touched:

- the tab on screen in any window
- tabs playing sound, and tabs using the camera, microphone or screen capture
- pinned tabs, unless `tab-discard-pinned = true`
- sites listed in `tab-freeze-exclude` (subdomains count)

Idle time counts from the later of the last time you selected the tab and when it loaded, so a tab
opened in the background isn't unloaded right away. Time the Mac spends asleep doesn't count.

Sound detection is a small script in every frame (`Browser/MediaTracker.swift`) that reports when
an unmuted `<audio>` or `<video>` starts or stops. Muted autoplay doesn't count. Web Audio without a
media element isn't seen.

A suspended tab keeps its back and forward history and scroll position
(`tab-discard-keep-history`): `WKWebView.interactionState` is saved before the web view goes away
and handed to the new one. It lives in memory only, not across launches.

When macOS reports memory pressure (`tab-discard-on-memory-pressure`), the least recently used
background tabs are suspended right away. A warning keeps the 2 most recent
(`tab-memory-pressure-keep`); critical keeps none. The same protections apply.

## Content blocking

On by default. EasyList and EasyPrivacy are turned into WebKit content rules (about 113,000 rules)
and compiled once; the compiled lists are cached and refreshed every 4 days. Blocking ads and
trackers is the biggest single memory saving on news sites, because the scripts never load.
`content-blocker-allow = example.com` turns it off for one site, and Settings has a switch.

## Measuring

`bench/run.sh APP N "120 900"` opens the first N pages of `bench/urls-30.txt` in a throwaway
profile and prints the total memory at each sample time (seconds after launch).
`scripts/measure-memory.sh PID` does the adding up: one ArcLite process plus the WebKit processes it
owns. WebKit's helpers are children of launchd, not of ArcLite, so it asks `launchctl print pid/PID`
which XPC services that instance started. It prints RSS and phys_footprint; footprint is the one to
use (it's what Activity Monitor shows as Memory, and it counts compressed pages).

`bench/soak.sh APP MINUTES` is the stability run: 8 Spaces, 30 pages, a 2 minute discard timeout,
and a cycle of open everything, wait, close everything. It prints the app's own footprint each
cycle so growth shows up, and runs `leaks` at the end.

Two hidden switches make these scripts possible without UI scripting. With
`--open-urls-file FILE`, `kill -USR1 PID` selects or reopens every URL in the file and
`kill -USR2 PID` closes every unpinned tab. Without that flag the signals do nothing.

Leak checks: `heap PID` counts live objects by class (`WKWebView`, `WKUserContentController`,
`Tab`); `leaks PID` lists memory nothing points to. One leak was found and fixed this way: WebKit
kept each closed tab's `WKUserContentController` alive through its script message handler. Closing
or suspending a tab now removes the handler.

Results are in [NOTES.md](../NOTES.md).
