# ArcLite configuration

> Generated from `Sources/ArcLite/Config/Schema.swift` by `ArcLite --gen-docs`. Do not edit by hand.

ArcLite reads one plain text file, `~/.config/arclite/config` (or `$XDG_CONFIG_HOME/arclite/config`).
It is created on first launch with every option commented out. A missing or empty file gives a fully working browser.

## Syntax

- One `key = value` per line. Lines starting with `#` are comments; blank lines are ignored.
- Values may be wrapped in double quotes. An empty value (`key =`) resets the key to its default.
- `config-file = path` includes another file at that point. Relative paths are relative to the including file. `?path` makes it optional.
- Repeatable keys (`keybind`, `space`, `search-engine`, `site-css`, `tab-freeze-exclude`):
  - `keybind` **adds** to the default bindings. `keybind = cmd+t=unbind` removes one; `keybind = clear` removes all.
  - The others **replace** their defaults as soon as you write one line. `key =` (empty) clears the list.
- Later lines win over earlier lines; included files act as if pasted at the include point.

## Reloading and errors

- The file and all included files are watched (FSEvents). Saving applies changes live.
- The `reload-config` action (default `cmd+shift+,`) and the command bar entry **Reload Config** reload by hand.
- A bad line never crashes the browser. Unknown keys are skipped; bad values keep the last good value.
  A small notice at the bottom of the window names the file, line and problem, and the same text goes to the log file.
- Options marked **restart** take effect on the next launch; the notice says so when you change one.

## Command line

| Flag | Does |
|---|---|
| `--show-config` | Print the effective config (defaults + your file) |
| `--validate-config` | Check the file. Exit 0 if valid, 1 with `file:line: problem` lines if not |
| `--list-options` | Print every key with its type, default and description |
| `--default-config` | Print the commented default file |
| `--gen-docs` | Print this document |
| `--config PATH` | Use another config file |

## Priority rules

Highest wins:

1. **Explicit keys** in your config: `accent-color`, `foreground-color`, `window-tint-color`, a Space's own `#color`.
2. **Theme file** (`theme = name` → `~/.config/arclite/themes/name`), which may set `accent-color`, `foreground-color`, `window-tint-color`, `wallpaper-theme-mode`.
3. **Wallpaper palette** (`theme = wallpaper`): dominant color → window tint; accents → accent color and `auto` Space colors (Space *n* takes accent *n*).
4. **System**: macOS accent color and light/dark setting.

Light or dark: `wallpaper-theme-mode = light|dark` forces it; `auto` uses the theme file, then wallpaper brightness, then the system.

Text readability always wins over color choice: any text color (including a manual `foreground-color` or an accent used for text) is lightened or darkened until it reaches `min-text-contrast` against the computed sidebar background.

Tabs: `tab-freeze-exclude` beats both timeouts. On battery power `battery-freeze-after` (when set) replaces `tab-freeze-timeout` as the freeze threshold, so background tabs pause sooner; it never changes discarding or archiving. The active tab is never frozen or discarded. Pinned tabs are frozen and discarded like others but never archived.

## Options

### General

| Key | Type | Default | Description |
|---|---|---|---|
| `config-file` | path | *(unset)* | Load another config file. Relative paths are relative to this file. Prefix with ? to make it optional. *Repeatable.* |
| `sync-folder` | path | *(unset)* | Folder (normally in iCloud Drive) where pinned tabs sync between Macs. Set up with the command bar's Sync with iCloud Drive. Empty: no sync. |
| `startup-url` | string | *(unset)* | Page opened at launch. Empty restores the previous session only. |
| `new-tab-url` | string | *(unset)* | Page a new tab opens. Empty opens the command bar instead (Arc style). |
| `restore-session` | bool | `true` | Restore Today tabs from the last session. |
| `search-engine` | [keyword,]url-template with {query} | `https://www.google.com/search?q={query}`<br>`ddg,https://duckduckgo.com/?q={query}`<br>`gh,https://github.com/search?q={query}`<br>`yt,https://www.youtube.com/results?search_query={query}` | Search engines. The first one without a keyword is the default; "ddg rust" uses the ddg keyword. *Repeatable.* |
| `search-site-names` | bool | `true` | Type a site's name first to search it: "youtube lofi", "amazon usb c cable", "maps coffee". The name alone opens the site. Names: youtube, google, images, maps, gmail, gdrive, translate, duckduckgo, github, wikipedia, amazon, ebay, reddit, twitter, spotify, netflix, linkedin, indeed, stackoverflow, npm, mdn, claude, chatgpt, perplexity. search-engine keywords add more and take precedence. |
| `arc-import-path` | path | `~/Library/Application Support/Arc/StorableSidebar.json` | Arc sidebar file read by the import-arc command (Spaces and pinned tabs). |
| `log-file` | path | `~/Library/Logs/ArcLite/arclite.log` | Where config problems and other notices are logged. Relative paths are relative to the config folder. |
| `notice-duration` | duration (e.g. 90s, 15m, 1h) | `6s` | How long the small notice at the bottom of the window stays. |
| `mini-player` | bool | `true` | Show a mini-player in the sidebar when a tab plays audio in the background (title, play/pause, close), and let the system media keys control it. |

### Theme

| Key | Type | Default | Description |
|---|---|---|---|
| `theme` | string | `wallpaper` | wallpaper: colors from the desktop picture. none: system colors. Anything else: a file in ~/.config/arclite/themes/. |
| `wallpaper-theme-mode` | auto \| light \| dark | `auto` | Light or dark UI. auto picks from the wallpaper brightness (or the system setting when theme = none). |
| `wallpaper-palette-colors` | integer 1...4 | `3` | Number of accent colors taken from the wallpaper (besides the dominant color). |
| `wallpaper-poll-interval` | duration (e.g. 90s, 15m, 1h) | `5s` | How often to check whether the wallpaper changed. 0 checks only on Space and screen changes. Minimum 1s. |
| `accent-color` | color (#rrggbb) | *(unset)* | Accent color. Overrides the wallpaper and theme accent. |
| `foreground-color` | color (#rrggbb) | *(unset)* | Sidebar text color. Overrides the computed one (contrast is still enforced). |
| `window-tint-color` | color (#rrggbb) | *(unset)* | Color laid over the glass. Overrides the wallpaper dominant color. |
| `window-tint-opacity` | number 0...1 | `0.22` | Strength of the tint over the glass. |
| `space-tint-opacity` | number 0...1 | `0.12` | Strength of the active Space color over the sidebar. |
| `min-text-contrast` | number 1...21 | `4.5` | Minimum WCAG contrast ratio for sidebar text. Colors are adjusted until they reach it. |

### Glass

| Key | Type | Default | Description |
|---|---|---|---|
| `window-glass-style` | liquid \| classic | `liquid` | liquid: macOS 26 Liquid Glass for the window and its controls. classic: NSVisualEffectView frosted glass. liquid falls back to classic before macOS 26. |
| `window-glass-material` | sidebar \| hudWindow \| underWindowBackground \| windowBackground \| contentBackground \| headerView \| menu \| popover \| titlebar \| sheet \| fullScreenUI \| toolTip \| selection | `sidebar` | NSVisualEffectView material behind the sidebar and window. |
| `window-glass-opacity` | number 0...1 | `1.0` | Opacity of the glass. Lower values show more of the desktop. |
| `window-glass-blur` | integer 0...100 | `0` | Extra background blur radius for the see-through part (used when window-glass-opacity < 1). 0 = off. |
| `window-glass-blending` | behindWindow \| withinWindow | `behindWindow` | Blur what is behind the window (desktop) or only the window's own content. |
| `page-corner-radius` | number 0...40 | `16` | Corner radius of the web page area. 16 sits concentric inside a macOS 26 window with the default page-inset. |
| `page-inset` | number 0...40 | `8` | Gap between the web page and the window edge, showing the glass around it. |
| `webview-transparent` | bool | `false` | Let pages without a background show the glass through them. |

### Window

| Key | Type | Default | Description |
|---|---|---|---|
| `window-titlebar` | unified \| compact | `unified` | unified: tall title bar like Safari and Finder, the window buttons line up with the sidebar buttons. compact: short title bar. |
| `animation-duration` | number 0...1 | `0.18` | Length of interface animations in seconds (hover, sidebar, command bar, notices). 0 turns them off. With Reduce motion on in System Settings, nothing slides; things only fade. |
| `command-bar-width` | integer 360...1200 | `680` | Width of the command bar, which opens Spotlight style near the top of the window. |
| `command-bar-max-results` | integer 1...30 | `8` | Most rows the command bar lists at once. |

### Sidebar

| Key | Type | Default | Description |
|---|---|---|---|
| `sidebar-tab-style` | card \| list | `card` | card: the selected tab is a raised card, like Safari and Arc. list: a flat rounded highlight, like the Finder sidebar. |
| `address-bar-style` | capsule \| rounded \| plain | `capsule` | Shape of the address field: capsule (macOS 26), rounded rectangle, or plain text without a background. |
| `address-bar-full-url` | bool | `false` | Show the full address instead of only the site name, like Safari's Show full website address. |
| `sidebar-width` | integer 160...600 | `260` | Sidebar width in points. |
| `sidebar-position` | left \| right | `left` | Which side the sidebar is on. |
| `sidebar-auto-hide` | bool | `false` | Hide the sidebar; it slides in when the pointer touches that window edge. |
| `sidebar-auto-hide-trigger-width` | integer 1...100 | `6` | With sidebar-auto-hide, how close (in points) the pointer must come to the window edge to slide the sidebar in. |
| `sidebar-show-favicons` | bool | `true` | Fetch and show site icons in the sidebar. |
| `sidebar-row-height` | integer 20...60 | `30` | Height of a tab row. |
| `font-family` | string | *(unset)* | Font for the browser UI. Empty = system font. |
| `font-size` | number 8...24 | `13` | Font size for the browser UI. |

### Tabs

| Key | Type | Default | Description |
|---|---|---|---|
| `tab-freeze-timeout` | duration (e.g. 90s, 15m, 1h) | `15m` | Background tabs unused this long are paused: media stops and animations freeze. Saves CPU, not memory. 0 = never. |
| `battery-freeze-after` | duration (e.g. 90s, 15m, 1h) | `0` | On battery power, freeze background tabs unused this long instead of tab-freeze-timeout. 0 = off (keep using tab-freeze-timeout). |
| `tab-discard-timeout` | duration (e.g. 90s, 15m, 1h) | `30m` | Background tabs unused this long are unloaded from memory and reload when you select them (Settings calls this suspending). Tabs playing sound or using the camera or microphone are never suspended. 0 = never. |
| `tab-discard-pinned` | bool | `false` | Pinned tabs can be frozen and discarded like other tabs. Off keeps them loaded. |
| `tab-freeze-exclude` | string | *(unset)* | Domain never frozen or discarded (subdomains included). *Repeatable.* |
| `tab-archive-timeout` | duration (e.g. 90s, 15m, 1h) | `12h` | Today (unpinned) tabs unused this long are closed and moved to the archive, like Arc. 0 = never. |
| `external-links` | little \| tab | `little` | Links opened from other apps. little: a small window of its own (Little Arc); ⌘O or Open in ArcLite keeps it as a tab. tab: a new tab. |
| `close-tab-selects` | recent \| below \| above | `recent` | Which tab to show after closing one. recent: the tab you used before it. below or above: its neighbor in the sidebar. |
| `closed-tab-history` | integer 0...1000 | `100` | How many closed tabs reopen-closed-tab remembers. 0 turns it off. |
| `peek` | pinned \| shift-click \| off | `pinned` | Peek opens a link in a floating card over the page. pinned: links from a pinned tab to another site, and shift-click. shift-click: only shift-click. off: never. |
| `tab-lazy-restore` | bool | `true` | Restored tabs load only when first selected. |
| `tab-lifecycle-interval` | duration (e.g. 90s, 15m, 1h) | `30s` | How often background tabs are checked for freezing, discarding and archiving. Minimum 1s. |
| `tab-discard-on-memory-pressure` | bool | `true` | When macOS reports memory pressure, unload least recently used background tabs. |
| `tab-memory-pressure-keep` | integer 0...100 | `2` | Background tabs kept loaded on a memory pressure warning (most recently used). Critical pressure keeps none. |
| `tab-discard-keep-history` | bool | `true` | Discarded tabs remember back/forward history and scroll position and restore them when reloaded. |
| `memory-budget` | size (e.g. 2GB, 512MB) or a bare number of MB, or 0 | `0` | When ArcLite's total memory goes over this, least recently used background tabs are unloaded until it's back under budget. A bare number means MB. 0 = off; below 512MB is clamped up to 512MB. |

### History

| Key | Type | Default | Description |
|---|---|---|---|
| `history` | bool | `true` | Remember visited pages, per Space, so the command bar can find them. Saved in history.json beside state.json. |
| `history-max-entries` | integer 0...200000 | `10000` | Most pages history keeps (the least recently visited go first). 0 keeps none. |
| `archive-keep` | duration (e.g. 90s, 15m, 1h) | `30d` | How long closed and auto-archived Today tabs stay in the archive. 0 = forever. |
| `archive-max-entries` | integer 0...50000 | `2000` | Most tabs the archive keeps. 0 turns the archive off. |
| `command-bar-history-results` | integer 0...30 | `4` | Most history and archive rows the command bar mixes in while you type. "history:" or "archive:" in front of the query lists only those. |
| `page-index-max-mb` | integer 0...100000 | `200` | Maximum MB of page content in the on-device full-text index, excluding SQLite overhead. With history enabled and a positive history limit, eligible pages are saved as reader text and HTML. The oldest pages are dropped first. 0 disables the index. Clear History removes saved copies. Private windows are skipped. |

### Privacy

| Key | Type | Default | Description |
|---|---|---|---|
| `content-blocking` | bool | `true` | Block ads and trackers with the content-blocker-list filter lists (WebKit content rules). Lists given as URLs are downloaded only while this is on. |
| `clean-links` | bool | `true` | Remove tracking parameters (utm_*, fbclid, gclid, YouTube and Spotify si, ...) from links before they load and from copied URLs. |
| `content-blocker-list` | string | `https://easylist.to/easylist/easylist.txt`<br>`https://easylist.to/easylist/easyprivacy.txt`<br>`https://easylist-downloads.adblockplus.org/fanboy-cookiemonster.txt`<br>`https://easylist-downloads.adblockplus.org/fanboy-annoyance.txt`<br>`https://ublockorigin.github.io/uAssets/filters/filters.txt` | Adblock Plus style filter list: an https URL or a file path (relative to the config folder). Any value replaces the defaults. *Repeatable.* |
| `block-popup-ads` | bool | `true` | Stop pages from opening ad tabs when you click: scripts opening another site with no window size, and anything an embedded frame from another site opens. Links and sign-in popups still open; content-blocker-allow sites are exempt. |
| `content-blocker-allow` | string | *(unset)* | Site where nothing is blocked (subdomains included), e.g. example.com. *Repeatable.* |
| `content-blocker-update-interval` | duration (e.g. 90s, 15m, 1h) | `4d` | How often downloaded filter lists are fetched again. 0 downloads once and keeps that copy. |
| `https-first` | bool | `true` | Try HTTPS first for every page and fall back to plain HTTP only when a site has no HTTPS (macOS 15.2 or later; new tabs). |

### Sites

| Key | Type | Default | Description |
|---|---|---|---|
| `youtube-block-ads` | bool | `false` | Block YouTube video ads (removed from the player data; any that still start are muted and skipped) and hide feed ads. Off by default: YouTube currently treats this script's presence as ad-blocker tampering and withholds the video entirely (a black, stuck player), on top of its usual anti-adblock wall. Turn it on with the command bar ("YouTube: Block Ads") if you want to risk it; general ad/tracker blocking (content-blocking) is unaffected either way. Applies to tabs opened after the change. |
| `youtube-hide-shorts` | bool | `true` | Hide YouTube Shorts shelves, tabs and links; a Shorts link opens as a normal video. |
| `youtube-hide-recommendations` | bool | `false` | Hide YouTube's home feed, related videos and end-screen suggestions. Also in the command bar. |
| `youtube-hide-comments` | bool | `false` | Hide comments under YouTube videos. |
| `instagram-block-reels` | bool | `true` | Block Instagram Reels pages and hide links to them. Posts, stories and messages still work. |
| `tiktok-block-scrolling` | bool | `true` | Block TikTok's For You, Following and Explore feeds and scrolling to the next video. A link to one video still opens. |
| `site` | domain: space=name, reader, mute, dark, nojs, block=HH-HH | *(unset)* | Rules for one site (subdomains included). space sends tabs there by default; reader turns on Reader Mode; mute mutes the tab; dark forces a dark-mode filter; nojs turns off JavaScript; block=HH-HH blocks the page during those local hours (wraps past midnight, e.g. 22-6). Repeat for more sites; a later line for the same site overrides an earlier one. *Repeatable.* |

### Spaces

| Key | Type | Default | Description |
|---|---|---|---|
| `space` | Name,color\|auto,icon | `Personal,auto,house`<br>`Work,auto,briefcase` | A Space. color auto takes a wallpaper accent. icon is one of house, briefcase, flask, book, code, star, heart, music, leaf, coffee, camera, globe, lock, dot, or a letter. Any space line replaces the default Spaces. *Repeatable.* |
| `space-separate-cookies` | bool | `true` | Each Space keeps its own cookies, logins and storage. **Restart.** |

### Keybinds

| Key | Type | Default | Description |
|---|---|---|---|
| `keybind` | mods+key=action | `cmd+shift+j=downloads`<br>`cmd+t=new-tab`<br>`cmd+w=close-tab`<br>`cmd+shift+t=reopen-closed-tab`<br>`cmd+r=reload`<br>`cmd+shift+r=hard-reload`<br>`cmd+[=back`<br>`cmd+]=forward`<br>`cmd+l=focus-address`<br>`cmd+k=command-bar`<br>`cmd+s=toggle-sidebar`<br>`ctrl+tab=next-tab`<br>`ctrl+shift+tab=previous-tab`<br>`cmd+alt+right=next-space`<br>`cmd+alt+left=previous-space`<br>`ctrl+1=goto-space:1`<br>`ctrl+2=goto-space:2`<br>`ctrl+3=goto-space:3`<br>`ctrl+4=goto-space:4`<br>`ctrl+5=goto-space:5`<br>`cmd+1=goto-tab:1`<br>`cmd+2=goto-tab:2`<br>`cmd+3=goto-tab:3`<br>`cmd+4=goto-tab:4`<br>`cmd+5=goto-tab:5`<br>`cmd+6=goto-tab:6`<br>`cmd+7=goto-tab:7`<br>`cmd+8=goto-tab:8`<br>`cmd+9=last-tab`<br>`cmd+d=pin-tab`<br>`cmd+shift+comma=reload-config`<br>`cmd+comma=open-settings`<br>`cmd+equal=zoom-in`<br>`cmd+minus=zoom-out`<br>`cmd+0=zoom-reset`<br>`cmd+shift+c=copy-url`<br>`cmd+f=find`<br>`cmd+n=new-window`<br>`cmd+shift+n=new-private-window`<br>`cmd+shift+equal=zoom-in`<br>`cmd+g=find-next`<br>`cmd+shift+g=find-previous`<br>`cmd+p=print`<br>`cmd+alt+i=web-inspector`<br>`cmd+alt+u=view-source`<br>`cmd+alt+up=volume-up`<br>`cmd+alt+down=volume-down`<br>`cmd+alt+0=volume-reset`<br>`cmd+shift+alt+c=copy-markdown`<br>`cmd+shift+d=duplicate-tab`<br>`cmd+shift+m=mute-tab`<br>`cmd+shift+p=picture-in-picture`<br>`cmd+alt+r=reader-mode`<br>`cmd+alt+backslash=split-view`<br>`cmd+o=keep-little-window` | Shortcut. Adds to the defaults; "cmd+t=unbind" removes one, "clear" removes all. Actions: new-tab, close-tab, reopen-closed-tab, reload, hard-reload, back, forward, focus-address, command-bar, toggle-sidebar, next-tab, previous-tab, next-space, previous-space, goto-space:N, goto-tab:N, last-tab, pin-tab, reload-config, open-config, open-settings, zoom-in, zoom-out, zoom-reset, copy-url, import-arc, fill-address, stop-remote-control, find, find-next, find-previous, print, web-inspector, view-source, volume-up, volume-down, volume-reset, full-page-screenshot, copy-markdown, duplicate-tab, close-other-tabs, clear-today, watch-page, mute-tab, picture-in-picture, reader-mode, translate-page, split-view, keep-little-window, downloads, new-window, new-private-window, new-folder, reopen-closed-window, unbind. *Repeatable.* |

### Pages

| Key | Type | Default | Description |
|---|---|---|---|
| `user-css` | path | *(unset)* | CSS file injected into every page. Edits apply live. |
| `site-css` | domain,path | *(unset)* | CSS file for one site (subdomains included, a leading www. is ignored). *Repeatable.* |
| `user-css-watch-latency` | duration (e.g. 90s, 15m, 1h) | `0.1s` | How long to wait after a CSS file changes before re-applying it (merges bursts of saves). |
| `user-css-poll-interval` | duration (e.g. 90s, 15m, 1h) | `2s` | Fallback check for CSS files whose folder doesn't exist yet and so can't be watched. 0 disables. Minimum 0.5s. |
| `zoom-step` | number 0.01...1 | `0.1` | How much zoom-in and zoom-out change the page zoom (0.1 = 10%). |
| `zoom-min` | number 0.1...1 | `0.3` | Smallest page zoom zoom-out goes to. |
| `zoom-max` | number 1...10 | `3` | Largest page zoom zoom-in goes to. |
| `user-agent` | string | *(unset)* | Custom user agent. Empty = Safari's. Applies to new tabs. |
| `link-hints-enabled` | bool | `false` | Press F on a page (not while typing in a field) to label every link with letters; type a label to click it, hold Shift to open it in a background tab. Escape cancels. Off by default: capturing F steals it from sites with their own F shortcut (YouTube, Vimeo, Gmail). |
| `page-watch-interval` | duration (e.g. 90s, 15m, 1h) | `5m` | Default minutes between Watch This Page checks (minimum 1m). Each watch can be given its own interval when it is started. |
| `remote-control` | bool | `false` | Let scripts and coding agents (Claude Code, Codex, through ArcLite --mcp) drive ArcLite: open pages, read them, click, type and take screenshots. Listens on 127.0.0.1 only and needs the token in remote-control.json next to this file. Anything with that token can act as you on sites you're signed in to. |
| `remote-control-port` | integer 1024...65535 | `9555` | Local port for remote-control. |
| `remote-control-space` | string | *(unset)* | A Space agents may use (repeat the line for more). None listed = every Space. *Repeatable.* |
| `remote-control-block` | string | *(unset)* | A site agents may never open, read or act on, like bank.com (subdomains included; repeat for more). *Repeatable.* |
| `remote-control-upload-folder` | path | `~/Downloads/ArcLite Uploads` | The only folder agents can upload files from. |
| `developer-extras` | bool | `true` | Allow Inspect Element (right-click a page). |
| `popup-windows` | bool | `true` | Open sized popups in separate windows for sign-in and payment flows. |
| `downloads-folder` | path | `~/Downloads` | Where downloads are saved. |
