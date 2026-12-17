# Using ArcLite

Everyday use, for people who know Arc and for people who don't. Every setting named here is described in [config.md](config.md).

> ArcLite is a small, independently maintained browser. Read [Safety](#safety) at the end before relying on it for sensitive accounts.

## The sidebar

- **Pinned tabs** sit at the top. They stay until you unpin them (⌘D or right-click). Closing a pinned tab unloads it, and clicking it again returns to its pinned page.
- **Today tabs** sit below **New Tab**, newest first. A Today tab you haven't used for 12 hours is closed and kept in the archive (`tab-archive-timeout`).
- **Folders** nest. Right-click a tab and choose **Add to New Folder**, or right-click empty sidebar space and choose **New Folder**. Double-click a folder to rename it. Right-click a folder for **Delete Folder (Keep Tabs)**, which moves its contents up a level, or **Delete Folder and Tabs…**, which asks first and sends the tabs to the archive.
- **Drag** to reorder. Drop a Today tab on the pinned section to pin it, or a pinned tab below New Tab to unpin it. Drop a tab on a Space button to move it there. Links dragged from a page or another app open where you drop them.
- **Rename a tab** with right-click, **Rename Tab**. Save an empty name to go back to the page title.
- ⌘S hides and shows the sidebar. `sidebar-position = right` moves it. `sidebar-auto-hide` hides it until the pointer reaches the edge.

## Spaces

A Space is a set of tabs with its own color, icon and, by default, its own cookies and logins. Being signed in to one account in one Space doesn't sign you in anywhere else.

- Switch with ⌃1 to ⌃5, ⌥⌘← and ⌥⌘→, or the Space buttons at the bottom of the sidebar.
- **Add, rename or remove Spaces in the config file**:

  ```
  space = personal,#759E90,house
  space = school,auto,S
  ```

  The fields are name, color (`auto` takes an accent from your wallpaper) and icon (a name from the icon set, or a letter). Listing any `space` line replaces the built-in Personal and Work Spaces.
- Renaming a Space in the config keeps its tabs, history and logins. Removing one hides it; adding the same name back later brings its tabs back.
- `space-separate-cookies = false` makes all Spaces share one login store.

## The command bar

⌘K (or ⌘T for a new tab) opens the command bar. Type to search open tabs in every Space, your history, archived tabs, commands and the web. Start with `history:` or `archive:` to search only those. Search engine keywords are set with `search-engine` keys.


Type a site's name before your search to search that site: `youtube lofi`, `amazon usb c cable`, `maps coffee`, `wiki swift`, `gmail invoice`. The row under the text says where it goes ("Search YouTube for “lofi”"). The name alone opens the site. The names are listed under `search-site-names` in [config.md](config.md); `search-engine = keyword,url-template` adds your own.

## Peek and windows

- **Peek**: a link from a pinned tab to another site, or any shift-click, opens in a floating card. Escape closes it; the expand button keeps it as a tab. Set `peek = shift-click` or `peek = off` to change this.
- **Windows** (⌘N) share your Spaces and tabs. Each window shows its own Space. A page is on screen in one window at a time; the other window offers **Show Here**.
- Sized sign-in popups open in their own window, so "Sign in with…" flows work. `popup-windows = false` keeps them in tabs.

## History, archive and closed tabs

- History is kept per Space. Turn it off with `history = false`.
- ⌘⇧T reopens closed tabs in their original Space, also after a restart.
- **History → Search Archive** finds tabs that were auto-archived or closed. Choosing one reopens it in its Space.
- Clearing history or the archive also removes the backup copies on disk.

## Passwords

Logins are stored in the macOS Keychain and shared by every Space.

- **Passwords → Passwords for This Site** shows the logins for the current HTTPS site after Touch ID or your Mac password. From there you can fill, add, update or delete a login.
- Nothing is filled automatically. A login is only offered on the exact HTTPS origin it was saved for.
- **Import from Arc** brings over Arc's saved passwords. **Passwords → Import Passwords from CSV** takes an export from Chrome, Safari, Firefox or a password manager. Delete the CSV afterwards; it is plain text.
- Keychain entries survive deleting ArcLite. Remove them in Keychain Access by searching for "ArcLite.Passwords".

## Addresses

**Passwords → Fill Address** (or ⌘K, "Fill Address") fills the empty name, email, phone and address fields of the form on the page. If you have more than one saved address, it asks which. Addresses come from the Arc import and live in the Keychain ("ArcLite.Autofill").

Payment cards are not stored or filled.

## Downloads

⌘⇧J lists downloads: progress, cancel, and reveal in Finder. Clearing the list leaves the files. Downloaded files carry macOS quarantine, so Gatekeeper checks apps before they first open.

## YouTube, Instagram and TikTok

Built-in replacements for extensions like Unhook, plus limits on short-video feeds. Each is a config key; the YouTube ones are also in the command bar (⌘K, type "YouTube").

| Setting | Default | What it does |
|---|---|---|
| `youtube-block-ads` | on | Blocks video ads (taken out of the player data; any that still start are muted and skipped) and hides feed ads. Applies to tabs opened after the change |
| `youtube-hide-shorts` | on | Hides Shorts shelves, tabs and links. A Shorts link opens as a normal video |
| `youtube-hide-recommendations` | off | Hides the home feed, related videos and end-screen suggestions |
| `youtube-hide-comments` | off | Hides comments |
| `instagram-block-reels` | on | Blocks Reels pages and hides links to them. Posts, stories and messages still work |
| `tiktok-block-scrolling` | on | Blocks the For You, Following and Explore feeds and scrolling to the next video. A link to one video still opens |

The Instagram and TikTok limits are deliberately not one-click toggles: change them in the config file.

## Everyday shortcuts

| Shortcut | What it does |
|---|---|
| ⌥⌘\ | Split view with the tab you used before this one; again to end it. Right-click a tab ▸ Open in Split View picks another |
| ⇧⌘M | Mute or unmute the tab. Tabs playing sound show a speaker you can click |
| ⇧⌘P | Picture in picture for the video on the page |
| ⌥⌘R | Reader mode; Esc closes it |
| ⇧⌥⌘C | Copy the link as Markdown: `[Title](url)` |
| ⇧⌘D | Duplicate the tab |

Also in the command bar: Close Other Tabs, Translate Page.

**Links from other apps** open in a small Little Arc window instead of a new tab. ⌘O (or **Open in ArcLite**) keeps the page as a tab; closing the window throws it away. `external-links = tab` goes back to new tabs.

**Clean links**: tracking parameters (`utm_*`, `fbclid`, `gclid`, YouTube and Spotify `si`, and others) come off links before they load and off copied URLs. `clean-links = false` turns it off.

**Sleeping tabs** (unloaded or frozen to save memory) fade their icon in the sidebar.

**iCloud sync**: run **Sync with iCloud Drive** from the command bar. Your config moves to iCloud Drive ▸ ArcLite (the local file includes it, and anything you add below that line stays on this Mac), and pinned tabs sync between Macs: changes go up when you make them and come down at launch or when ArcLite comes to the front. Run it on each Mac.

## Volume

Each tab has its own volume, like the Volume Master extension: **⌥⌘↑** and **⌥⌘↓** (also in View and the command bar), **⌥⌘0** to reset. It goes from 0 to 600%. Above 100%, WebKit needs one click in the page first; the notice tells you when. A few players that stream from another site can't go above 100%. The volume lasts until the tab closes.

## Remote control

Claude Code, Codex and scripts can drive ArcLite when `remote-control = true`. See [remote-control.md](remote-control.md), including what it means for your accounts.

## Blocking and site styles

- Ad and tracker blocking is on by default (`content-blocking`), using EasyList and EasyPrivacy, refreshed every few days. `content-blocker-allow = example.com` turns it off for one site. It blocks ad networks and hides ad slots; it can't run uBlock Origin's scripts (`+js(...)` lines are skipped), so ads a site serves from its own servers can get through. YouTube has its own handling (`youtube-block-ads`).
- Per-site CSS is ArcLite's take on Arc's Boosts. See [user-css.md](user-css.md).

## Memory and tab lifecycle

Most of a browser's memory belongs to its open pages. ArcLite saves memory by keeping fewer pages loaded:

| After | What happens | Setting |
|---|---|---|
| 15 minutes in the background | Media stops and animations freeze (saves CPU) | `tab-freeze-timeout` |
| 30 minutes in the background | The page is unloaded and reloads when you click it | `tab-discard-timeout` |
| 12 hours unused (Today tabs) | The tab is archived | `tab-archive-timeout` |

Pinned tabs stay loaded unless `tab-discard-pinned = true`. Tabs playing audio, and domains in `tab-freeze-exclude`, are never paused. Settings (⌘,) shows memory per Space. Details: [memory.md](memory.md).

## Profiles for testing

`--config PATH` runs ArcLite with a separate profile kept next to that file: its own tabs, cookies, history and Keychain entries.

```sh
open -n /Applications/ArcLite.app --args --config ~/arclite-test/config
```

## Troubleshooting

- The log is at `~/Library/Logs/ArcLite/arclite.log` (**Help → Show Log**, or ⌘K, "Show Log").
- `ArcLite --validate-config` checks the config and prints `file:line: message` for each problem.
- If a site misbehaves, try `content-blocker-allow` for it, then reload with ⌘⇧R. Some sites only support Chromium; keep another browser around for those.
- Your tabs and Spaces are saved in `~/Library/Application Support/ArcLite/state.json`, with a `.bak` copy. Back up that folder before big changes.

## Safety

ArcLite does not have a security team, bug bounty or automatic updates. You are responsible for keeping your copy up to date and deciding what you trust it with. In practice:

- Keep macOS updated. It updates WebKit, the part that handles web content and does most of the protecting.
- Rebuild and reinstall ArcLite regularly to pick up fixes.
- Pages are tried over HTTPS first. A site without HTTPS loads over plain HTTP with an open lock in the address bar: don't type anything sensitive there.
- A red **Deceptive Website Warning** means the site is a reported phishing or malware page. Choose **Go Back**.
- For banking, work and other high-stakes accounts, a mainstream browser is the safer choice.
- Report vulnerabilities as described in [SECURITY.md](../SECURITY.md).
