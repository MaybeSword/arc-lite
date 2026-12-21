# ArcLite compared with Arc

ArcLite copies the parts of Arc that shape how you work every day, and leaves out the rest. This page lists each Arc feature and where ArcLite stands.

**Legend:** ✅ same idea · 🟡 partly, or done differently · ❌ not in ArcLite

ArcLite is not affiliated with The Browser Company. This comparison is based on Arc for macOS as publicly documented.

## The big differences

- **Engine.** Arc is built on Chromium. ArcLite uses WebKit, the engine in Safari, through Apple's `WKWebView`. WebKit updates come with macOS. It uses much less memory, but a few sites made only for Chrome may work less well.
- **Settings are a text file.** Instead of settings screens, everything is in `~/.config/arclite/config`, applied the moment you save. Settings (⌘,) covers the common options.
- **Local only.** No account, no sync, no cloud features. Nothing leaves your Mac except your browsing and the ad-block list downloads.
- **No extensions.** Ad and tracker blocking and per-site CSS are built in instead.
- **You maintain it.** There are no automatic updates. You build new versions yourself.

## Sidebar and tabs

| Arc | ArcLite | Notes |
|---|---|---|
| Vertical sidebar | ✅ | Left or right, auto-hide, adjustable width |
| Pinned tabs | ✅ | Return to their pinned page when closed |
| Today tabs | ✅ | Newest first |
| Auto-archive after 12 hours | ✅ | Configurable with `tab-archive-timeout` |
| Nested folders | ✅ | Create, nest, rename, collapse, drag |
| Drag and drop | ✅ | Reorder, pin, unpin, move to another Space |
| Rename tabs | ✅ | Right-click, Rename Tab |
| Reopen closed tabs | ✅ | ⌘⇧T, back into the original Space, also after a restart |
| Duplicate tab | ✅ | Tab menu |
| Favorites grid | 🟡 | Imported Favorites become a folder |
| Multiple tab selection | ❌ | |
| Split View | ❌ | |

## Spaces and profiles

| Arc | ArcLite | Notes |
|---|---|---|
| Spaces | ✅ | Defined in the config file |
| Space colors and icons | ✅ | `auto` color takes a wallpaper accent |
| Separate logins | 🟡 | Each Space has its own cookie store by default. Arc does this with Profiles |
| Profiles assigned to Spaces | 🟡 | No Profile objects. The Arc import gives each Space the sign-ins of the Arc profile it used |
| Swipe between Spaces | ❌ | Use ⌃1 to ⌃5 or ⌥⌘← ⌥⌘→ |

## Navigation and windows

| Arc | ArcLite | Notes |
|---|---|---|
| Command Bar (⌘T, ⌘L) | ✅ | ⌘K and ⌘T. Searches tabs, history, archive and commands |
| Search engine keywords | ✅ | `search-engine` |
| Peek | ✅ | Shift-click, or links from pinned tabs to other sites |
| Multiple windows | ✅ | Windows share Spaces and tabs |
| Copy URL (⌘⇧C) | ✅ | Plain URL. No Markdown or tracker-stripping variants |
| Custom keyboard shortcuts | ✅ | `keybind` |
| Little Arc | ❌ | Links from other apps open as Today tabs |
| Air Traffic Control | ❌ | |
| Private windows | ❌ | Use a `--config` profile for a throwaway session |
| Recent-tab switcher overlay | ❌ | ⌃Tab cycles in sidebar order |

## Content and media

| Arc | ArcLite | Notes |
|---|---|---|
| Boosts | 🟡 | Per-site CSS files. No visual editor or element zapper |
| Ad blocking | ✅ | Built in: EasyList and EasyPrivacy |
| Picture in Picture | 🟡 | Uses WebKit's PiP. No automatic PiP |
| Mini Player | 🟡 | A background tab playing audio shows in the sidebar with play/pause and close; media keys control it |
| Media Library | ❌ | |
| Easels, Notes | ❌ | Arc has since dropped Notes |
| Arc Capture | ❌ | Use macOS screenshots (⌘⇧5) |
| Arc Max (AI) | ❌ | |
| Chrome extensions | ❌ | Built-in volume control, YouTube Shorts and recommendation hiding, Reels and TikTok feed blocking replace common ones |

## Data and privacy

| Arc | ArcLite | Notes |
|---|---|---|
| History | ✅ | Per Space, can be turned off |
| Downloads list | ✅ | ⌘⇧J |
| Password manager | 🟡 | macOS Keychain, filled on request after Touch ID. No automatic fill or password generator |
| Address autofill | 🟡 | Passwords → Fill Address, on request |
| Payment card autofill | ❌ | |
| Phishing and malware warnings | ✅ | WebKit's, the same as Safari |
| HTTPS-first | ✅ | Falls back to HTTP when a site has none (macOS 15.2+) |
| Sync across devices | ❌ | |
| iOS app | ❌ | |
| Automatic updates | ❌ | Build and install new versions yourself |

## Moving from Arc

**Import from Arc** brings over Spaces with colors and icons, pinned tabs, folders, Favorites, Today tabs, history, sign-in cookies for sites you use, saved passwords and addresses. It doesn't bring over extensions, Boosts, Easels, Split Views, payment cards or Arc's settings. See [arc-import.md](arc-import.md).
