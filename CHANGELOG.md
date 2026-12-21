# Changelog

Notable changes. ArcLite has no fixed release schedule; versions are tagged when the maintainer cuts one. Dates are in YYYY-MM-DD.

## Unreleased

### Added
- The command bar keeps Open or Search first for dates, phone numbers and ambiguous arithmetic. Run Shortcut loads names in the background.
- Focus hours now cover open tabs, restored and frozen tabs, and in-page navigation.
- Keyboard Shortcuts (⌘/ or Help ▸ Keyboard Shortcuts) lists active config bindings by category. Type to search by action or key.
- Page Watch: **Watch This Page** in the command bar checks a CSS selector (or the whole page text) every few minutes in the background and posts a macOS notification when it changes. Watches are saved between launches (`page-watch-interval`).
- Battery-aware freezing (`battery-freeze-after`, off by default): while running on battery power, background tabs freeze after the given idle time instead of `tab-freeze-timeout`, pausing media and animations sooner to save energy.
- Tidy Tabs (⌘K) suggests topic folders on device. Review the groups and pin related Today tabs in one click.
- On-device page index (`page-index-max-mb`, default 200, `0` = off): reader-mode text and a saved reader copy (text and HTML) of eligible pages are kept when history recording is enabled in SQLite FTS5 through the system libsqlite3; private windows are skipped and Clear History clears it.
- Command bar search now searches the on-device page index and shows matching results with a text snippet. Opening a result whose live page is gone or fails to load shows the saved reader copy instead.
- Command bar extras: type arithmetic (`2+2`, `sqrt(16)`) for an inline calculator, convert units (`10 km to mi`, `100 F to C`) or time zones (`3pm EST to PST`), or type `Run Shortcut <name>` to run a macOS Shortcut; Enter copies a calculation/conversion result.
- Favorites: a grid of pinned-site icons at the top of each Space's sidebar, separate from the pinned tab tree. Click to open; right-click a tab to add it, right-click an icon to remove it. Imported Arc favorites land here too. Persisted per Space in `favorites.json`.
- Memory budget (`memory-budget`, e.g. `2GB` or a bare number of MB, `0` = off, clamped up to 512MB minimum): when total memory goes over it, least recently used non-pinned background tabs are unloaded until it's back under budget, keeping `tab-memory-pressure-keep` loaded.
- Clear Today (⌘K or Tabs ▸ Clear Today) archives Today tabs in the current Space.
- Private window (⇧⌘N, File ▸ New Private Window): a window of its own with a non-persistent `WKWebsiteDataStore`; its pages leave no history, archive entry or saved session behind, and closing it destroys its tabs and store.
- Full-Page Screenshot saves a PNG to Downloads. Hold ⌥ to copy it instead.
- **Open anyway** in the blocked pop-up notice opens the link in a new tab.
- Discarded tabs return to your reading position even when WebKit misses the scroll offset (`tab-discard-keep-history`).
- Little Arc: links from other apps open in a small window of their own; ⌘O or **Open in ArcLite** keeps one as a tab (`external-links`).
- Split view: two tabs side by side (⌥⌘\, View ▸ Split View, or Open in Split View on a tab). Moving between the two keeps the split; any other tab ends it.
- Mute a tab (⇧⌘M, or the speaker that appears on tabs playing sound).
- Mini-player: a tab playing audio in the background shows its title in the sidebar with play/pause and close, and the system media keys control it (`mini-player`).
- Picture in picture for any video (⇧⌘P).
- Link hints: press F on a page (not while typing in a field) to label every link with letters; type a label to click it, hold Shift to open it in a background tab. Off by default since it steals F from sites with their own shortcut (YouTube, Vimeo, Gmail); turn on with `link-hints-enabled = true`.
- Tracking parameters (utm_*, fbclid, gclid, YouTube and Spotify si, ...) are removed from links before they load and from copied URLs (`clean-links`).
- Copy Link as Markdown (⇧⌥⌘C), Duplicate Tab (⇧⌘D), Close Other Tabs.
- Cookie banners hidden: EasyList Cookie List added to the default filter lists.
- Ad pop-ups blocked: clicking a page no longer opens ad tabs (`block-popup-ads`). Fanboy's Annoyance List (newsletter and in-page pop-ups) and uBlock filters added to the default filter lists.
- Reader mode (⌥⌘R): the article as clean text; Esc closes it.
- Translate Page (Google Translate, into your system language).
- Sleeping tabs (unloaded or frozen) fade their icon in the sidebar.
- iCloud Drive sync for pinned tabs and the config across Macs (command bar: Sync with iCloud Drive; `sync-folder`).
- Search a site by typing its name first: "youtube lofi", "amazon usb c cable", "maps coffee", "reddit …", "wiki …" and more (`search-site-names`). The command bar shows which site it will search; the name alone opens the site.
- Closing a tab now shows the tab you used before it instead of its sidebar neighbor (often the last pinned tab). `close-tab-selects = below` or `above` brings back neighbor selection.
- YouTube ad blocking (`youtube-block-ads`, on by default): video ads removed from the player data, any that still start muted and skipped, feed and sidebar ads hidden.
- Remote control: real mouse and keyboard input, embedded frames, page dialogs (`arclite_dialog`), uploads from one folder (`arclite_upload`), Space limits (`remote-control-space`), a site blocklist (`remote-control-block`), an orange outline while an agent works, and View ▸ Stop Remote Control.
- Remote control (`remote-control`, off by default) and a built-in MCP server (`ArcLite --mcp`) so Claude Code, Codex and scripts can drive ArcLite.
- Pages see ArcLite as the installed Safari version, so Gmail no longer says the browser is unsupported.
- **Delete Folder and Tabs…** in the folder menu: deletes a folder with everything in it after asking; the tabs go to the archive.
- Per-tab volume from 0 to 600% (⌥⌘↑, ⌥⌘↓, ⌥⌘0).
- YouTube Shorts hiding (on by default), recommendation and comment hiding (off), Instagram Reels blocking and TikTok feed and scroll blocking (on).
- Import from Arc can bring over each profile's bookmarks as a Bookmarks folder.
- HTTPS-first navigation (`https-first`, on by default on macOS 15.2+), with phishing and malware warnings and HTTPS upgrades for known hosts set explicitly.
- Import from Arc can now bring over sign-in cookies (only sites visited in the last 180 days, without tracker, ad, expired or embedded third-party cookies), saved passwords and addresses, per Arc profile.
- Per-site rules (`site = domain: space=name, reader, mute, dark, nojs, block=HH-HH`): send a site's tabs to a Space, default Reader Mode, mute, a dark-mode filter, turn off JavaScript, and block the site during focus hours.
- **Passwords → Fill Address** fills a form's empty name, contact and address fields from a saved address.
- Arc migration: Favorites, history, Keychain logins, downloads list, tab renaming, closed-tab restore after restart.
- Documentation for users and forks: usage guide, Arc comparison, security policy, forking guide.

### Fixed
- Private windows no longer leak: a new tab in a Private window no longer follows a `site = … space=name` rule into a normal Space; zoom, site permissions and finished downloads from Private windows stay in memory instead of being written to zoom.json, site-permissions.json and downloads.json; sleep/wake tab timers, link-hint and site-tweak updates now reach Private tabs too; and **Open anyway** on a blocked pop-up opens in the opener's own Space (so a Private pop-up stays Private).
- The command bar no longer goes blank when its result list grows while you type (with Liquid Glass the field and rows were laid out for the old, shorter size and ended up hidden).
- Site location requests: ArcLite now asks macOS for Location Services access when a site you allowed needs it, and says how to turn it on in System Settings when it's off, instead of failing silently.
- No more system beep when pressing keys a page doesn't use (arrows at the end of a page, letters with no text field focused).
- Ad blocking: uBlock Origin scriptlet lines (`##+js(...)`) in the filter lists were read as CSS, which made WebKit drop the whole group of up to 250 hiding rules they were in. They are now skipped, and site-specific `:has()` hiding rules (such as EasyList's YouTube feed-ad rules) are kept.
- `scripts/install.sh` no longer mistakes the `ArcLite --mcp` agent bridges for the browser and refuses to install.

### Fixed
- The plain-HTTP exception now covers web pages only; ArcLite's own requests must use HTTPS.
- Space renames no longer share cookies between Spaces; clearing history removes its backups; insecure HTTP sign-in prompts are blocked; downloads are quarantined.

## 0.1.0 — 2026-10-26

First version: sidebar with pinned tabs, folders and Today tabs, Spaces with separate cookies, command bar, Peek, auto-archive, wallpaper colors, Liquid Glass, text config, Arc sidebar import.
