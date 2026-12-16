# ArcLite

A small, native, Arc-style browser for macOS: vertical sidebar, Spaces with separate logins, pinned tabs and folders, a command bar, Peek, auto-archiving, and one plain-text config file. It runs on WebKit, the engine in Safari, so it uses far less memory than a Chromium browser. Ad blocking, per-tab volume and short-video limits are built in, and AI coding agents such as Claude Code and Codex can drive it through MCP, inside limits you set.

> [!IMPORTANT]
> **ArcLite is a personal project, shared as is.** It is maintained by one person for their own daily use. Security fixes land when the maintainer needs them, not on a schedule, and there are **no guarantees** of updates, support, security or fitness for any purpose (see [LICENSE](LICENSE)). If you run it or fork it, **you are responsible for your own copy**: its upkeep, its security, and checking that it is safe for what you use it for. Read [Safety and your responsibility](#safety-and-your-responsibility) before you browse with it.

> [!NOTE]
> ArcLite is an independent project. It is not affiliated with, endorsed by, or connected to The Browser Company or Arc. "Arc" is used only to describe compatibility and inspiration. ArcLite contains no Arc code or assets.

## Contents

- [Why ArcLite exists](#why-arclite-exists)
- [How it compares to Arc](#how-it-compares-to-arc)
- [Coming from Safari: why fork ArcLite](#coming-from-safari-why-fork-arclite)
- [Requirements](#requirements)
- [Install](#install)
- [Moving over from Arc](#moving-over-from-arc)
- [Using ArcLite](#using-arclite)
- [Letting AI agents use ArcLite (MCP)](#letting-ai-agents-use-arclite-mcp)
- [Safety and your responsibility](#safety-and-your-responsibility)
- [Maintenance and forking](#maintenance-and-forking)
- [Configuration](#configuration)
- [Default keys](#default-keys)
- [Documentation](#documentation)
- [Project layout](#project-layout)
- [Contributing](#contributing)
- [License](#license)

## Why ArcLite exists

Arc changed how a lot of people browse: the sidebar instead of a tab strip, Spaces for separate parts of life, pinned tabs that act like apps, and Today tabs that clean themselves up. When Arc stopped getting new features, some of us wanted to keep that way of working in something small that we control.

ArcLite keeps the parts of Arc that shape daily work and leaves out the rest. It is about 13,000 lines of Swift, has no third-party dependencies, and builds in under a minute. That makes it practical to read, change and maintain yourself.

## How it compares to Arc

**What feels the same**

- A vertical sidebar with pinned tabs, nested folders and Today tabs.
- Spaces, each with its own color, icon, tabs and (by default) its own cookies and logins.
- Today tabs archive themselves after 12 hours. Pinned tabs return to their pinned page.
- A ⌘K command bar for tabs, history, archived tabs and commands. ⌘T opens it too.
- Peek: links from a pinned tab to another site open in a floating card.
- ⌘⇧C copies the page URL. ⌃1 to ⌃5 switch Spaces.
- Colors taken from your wallpaper, and a Liquid Glass look on macOS 26.
- A one-step **Import from Arc** for Spaces, pins, folders, Favorites, Today tabs, history, sign-ins, saved passwords and addresses.

**What is different**

| | Arc | ArcLite |
|---|---|---|
| Engine | Chromium | WebKit (Safari's engine), updated with macOS |
| Memory | Chromium-level | Much lower; idle tabs are paused, then unloaded |
| Settings | Settings screens | One text file, applied the moment you save it ([docs/config.md](docs/config.md)) |
| Extensions | Chrome Web Store | None. Built in instead: ad and tracker blocking, per-tab volume up to 600%, YouTube Shorts and recommendation hiding, Instagram Reels and TikTok feed blocking, per-site CSS instead of Boosts |
| Accounts and sync | Arc account, sync across devices | None. Everything stays on your Mac |
| Profiles | Profiles assigned to Spaces | Each Space has its own cookie store; no separate Profile objects |
| Passwords | Chromium password manager | macOS Keychain, filled on request after Touch ID or your password |
| Updates | Automatic | You build and install new versions yourself |

**What ArcLite does not have:** Split View, Little Arc, Air Traffic Control, Easels, Notes, Arc Max (AI features), Mini Player, a Media Library, private windows, a Favorites grid (Favorites import as a folder), Chrome extensions, and an iOS app.

The full feature-by-feature list is in [docs/arc-comparison.md](docs/arc-comparison.md).

## Coming from Safari: why fork ArcLite

ArcLite runs on the same WebKit engine as Safari, so pages render the same, battery life is similar, and sites see it as the Safari version installed on your Mac. On top of that engine it adds:

**Arc-style browsing**

- Spaces, each with its own cookies and logins, so a work account and a personal account live side by side in one browser.
- A vertical sidebar with nested folders, and pinned tabs that go back to their home page when closed.
- Today tabs that archive themselves when idle, with an archive you can search to bring them back.
- A ⌘K command bar for every action, and Peek, which opens links in a floating card over the current page.
- Colors taken from your wallpaper, and window glass effects.

**Built in, no extensions needed**

- Ad and tracker blocking with the full EasyList and EasyPrivacy lists (over 100,000 rules). Safari's content-blocker extensions are capped at far fewer.
- Volume for each tab from 0 to 600% (⌥⌘↑, ⌥⌘↓), like Volume Master.
- YouTube Shorts hidden and Shorts links opened as normal videos; recommendations and comments can be hidden from the command bar, like Unhook.
- Instagram Reels and TikTok's endless feed blocked (single videos people send you still open).
- Per-site custom CSS, the replacement for Arc's Boosts.
- Address autofill and a password manager kept in your macOS Keychain.

**Control over the browser itself**

- One plain-text config file holds every setting, keybind and Space. Back it up, keep it with your dotfiles, or diff it.
- Every shortcut can be rebound.
- Tab memory settings: when idle tabs are paused and unloaded, and memory limits per Space.
- HTTPS first, with a clear open lock when a site only offers plain HTTP.

**For developers and AI users**

- Claude Code, Codex and other MCP clients can drive your real, signed-in browser, with real clicks and typing, embedded frames, dialogs and uploads. See [Letting AI agents use ArcLite](#letting-ai-agents-use-arclite-mcp).
- Limits on which Spaces and sites agents can touch, a visible outline while they work, and an off switch.
- Import from Arc: Spaces, pinned tabs, bookmarks, passwords, addresses, and only the sign-in cookies you actually use.

**Why fork it rather than wait**

It is a small Swift codebase with no dependencies that you can read in an afternoon, so adding the feature you want is realistic. With Safari, you wait for Apple.

**What you give up compared with Safari:** Safari and Chrome extensions, iCloud sync of tabs and passwords with your iPhone, Apple Pay on the web, and automatic updates. Once you fork, keeping your copy secure is your job (see [Maintenance and forking](#maintenance-and-forking)).

## Requirements

- macOS 14 or later. Liquid Glass needs macOS 26.
- Xcode 26 or later (the macOS 26 SDK) to build. No other tools or dependencies.

## Install

ArcLite is distributed as source. Build it yourself:

```sh
git clone https://github.com/<you>/arc-lite.git
cd arc-lite
swift test                  # run the tests first
scripts/install.sh --build  # builds build/ArcLite.app and copies it to /Applications
```

Or build without installing: `scripts/build-app.sh`, then `open build/ArcLite.app`.

The build is signed ad hoc, which is fine on your own Mac. The first launch from Finder may need right-click, Open. To hand a signed and notarized copy to other people, see [PUBLISHING.md](PUBLISHING.md).

To make it your default browser, use **ArcLite → Make ArcLite the Default Browser…**, or System Settings → Desktop & Dock → Default web browser.

**Try it without touching your real profile** first:

```sh
open -n build/ArcLite.app --args --config "$PWD/build/trial/config"
```

A `--config` run keeps its own tabs, cookies, history and Keychain entries next to that file.

## Moving over from Arc

1. Quit Arc, so its files are fully written.
2. In ArcLite, press ⌘K and choose **Import from Arc**.
3. Pick what to bring over and click **Import**. If you chose sign-ins or passwords, macOS asks whether ArcLite may use "Arc Safe Storage". That is the key Arc encrypts them with. Enter your Mac password and choose **Allow**.

What comes across:

- **Spaces** with their names, colors and icons, each linked to the Arc profile it used.
- **Pinned tabs, nested folders, Favorites, Today tabs and bookmarks.**
- **History** of each linked profile (optional).
- **Sign-ins**: only cookies of sites you visited in the last 180 days. Tracker, ad, expired and embedded third-party cookies are left behind. Some sites still ask you to sign in again.
- **Saved passwords**, into your macOS Keychain. Existing ArcLite entries are never replaced.
- **Addresses**, for **Passwords → Fill Address**. Payment cards and saved form entries are not imported.

ArcLite only reads Arc's files and never changes them. You can run the import again at any time. Details: [docs/arc-import.md](docs/arc-import.md). A checklist for the first week: [docs/transition-checks.md](docs/transition-checks.md).

Keep Arc installed until you have checked the sites you depend on.

## Using ArcLite

The day-to-day guide covers the sidebar, Spaces, folders, Peek, windows, history and archive, passwords and addresses, downloads, blocking and tab memory: **[docs/usage.md](docs/usage.md)**.

A few things that surprise people coming from Arc:

- **Spaces are defined in the config file.** Add a line like `space = work,#4A90D9,briefcase`. Listing any `space` line replaces the built-in Personal and Work Spaces. The Arc import adds its Spaces for you.
- **Each Space is signed in separately** by default, like separate Arc profiles. Set `space-separate-cookies = false` to share one login store.
- **Passwords are filled when you ask**, with **Passwords → Passwords for This Site**, after Touch ID or your Mac password. Nothing is filled automatically.
- **Idle tabs are paused after 15 minutes and unloaded after 30.** They reload when you click them. Change this in Settings (⌘,) or with the `tab-*` keys.

## Letting AI agents use ArcLite (MCP)

ArcLite can be driven the way Playwright drives its own browsers, but in your real browser, already signed in to your accounts. It is **off by default**.

**Turn it on** in the config:

```
remote-control = true
```

ArcLite then listens on `127.0.0.1` only, and writes a fresh random token to `~/.config/arclite/remote-control.json`, readable only by your Mac user. The token changes every launch.

**Connect your agents.** ArcLite has a built-in MCP server that agents start themselves; they never see the token:

```sh
claude mcp add --scope user arclite -- /Applications/ArcLite.app/Contents/MacOS/ArcLite --mcp
codex mcp add arclite -- /Applications/ArcLite.app/Contents/MacOS/ArcLite --mcp
```

**What agents can do** (22 tools, all named `arclite_*`):

- List Spaces and tabs; open, navigate, go back and forward, reload, switch to and close tabs.
- Take a snapshot that numbers the page's links, buttons and fields, including inside embedded frames, then click and fill them by number.
- Click and type with **real** mouse and keyboard events, which sites treat as you (`event.isTrusted` is true), or simulated ones for covered elements.
- Press keys, wait for text or elements, read page text, run JavaScript and take screenshots.
- See and answer page dialogs (alert, confirm, prompt, "leave this page?").
- Upload files, but only from one folder you choose.

**Limits you set:**

```
remote-control-space = school                       # Spaces agents may use; none listed = all
remote-control-block = mybank.com                   # sites agents can never open, read or act on
remote-control-upload-folder = ~/Downloads/ArcLite Uploads
```

**Built-in safety:**

- Only programs on your Mac with the token can connect. Web pages are refused even if they somehow have the token, including through DNS rebinding.
- Agents can't open local files, and can't upload from outside the upload folder, even through symlinks.
- Blocked sites stay out of reach: agents can't open them, and a click, script redirect, new tab or popup that would take a driven page there is stopped.
- Snapshots never return what is typed in password or card fields, and running JavaScript is refused on pages that have such fields.
- Command shortcuts are refused (except ⌘A), so an agent can't quit ArcLite, close tabs or read your clipboard.
- Camera, microphone, location and notification prompts are ArcLite's own windows, which agents can't reach.
- An orange outline shows while an agent works. **View ▸ Stop Remote Control** turns it off at once.

**Known gaps compared with Playwright:** menus that open only on CSS `:hover` don't open (WebKit ignores mouse movement that isn't from the real pointer); no network interception, device emulation, headless mode or parallel browsers; screenshots cover the visible area only.

> [!WARNING]
> Anything that can read the token can act as you on every site you are signed in to, and that includes any program running as your user. Block the sites that matter most, limit agents to the Spaces they need, and turn remote control off when you are not using it.

Full reference: [docs/remote-control.md](docs/remote-control.md).

## Safety and your responsibility

ArcLite is not a big, professionally maintained browser. Large browsers have security teams, bug bounties, fuzzing, staged rollouts and automatic updates. ArcLite has one maintainer and none of those. **By using ArcLite you accept that keeping your copy safe is your job.**

What protects you:

- **The web engine is Apple's.** Page rendering, JavaScript, the sandbox around web content and TLS certificate checks are WebKit's, and macOS security updates update them. Keep macOS up to date. This matters more than anything else on this list.
- Known phishing and malware sites get Safari's red warning page.
- Pages are tried over HTTPS first, and fall back to plain HTTP only when a site has no HTTPS.
- Downloads are quarantined, so Gatekeeper checks downloaded apps.
- Plain-HTTP password prompts are blocked. Site permissions such as camera, microphone, location and notifications are asked per site.
- Passwords and addresses live in the macOS Keychain, not in files.

What is on you:

- **Bugs in ArcLite's own code** (sidebar, permissions, downloads, the import, the password fill) are not reviewed by anyone but the maintainer and occasional automated audits. Fixes come when the maintainer needs them. You may need to find and fix problems yourself.
- **There are no automatic updates.** Pull, build and reinstall to get fixes. Check the commit history now and then.
- **Ad-hoc signing:** every rebuild looks like a new app to macOS. Expect Keychain and privacy prompts again after you update.
- **Sites without HTTPS still load** over plain HTTP (the address bar shows an open lock). Don't type passwords or personal details on those pages.
- **Some private WebKit settings** are used for features like Picture in Picture. A macOS update can change or break them.
- **Remote control lets programs act as you** in every site you are signed in to. It is off by default; if you turn it on, set `remote-control-space` and `remote-control-block` and read [docs/remote-control.md](docs/remote-control.md).
- **The Arc import decrypts your Arc sign-ins and passwords** with your permission. Run it only on your own Mac and account.
- **For banking, work accounts or anything high-stakes**, consider keeping a mainstream browser (Safari, Chrome, Firefox) for those sites.

Found a security problem? See [SECURITY.md](SECURITY.md).

## Maintenance and forking

This repository is maintained for one person's use. In practice that means:

- Security fixes and updates are made when the maintainer needs them. That may be often or rarely, and it **comes with no promise to you**.
- Issues and pull requests are welcome but may not get an answer. There is no support.
- Breaking changes to the config, saved state or features can happen without notice.

**Forking is encouraged.** If you liked Arc and want your own browser, take this one and make it yours. Once you fork, **your fork is yours to maintain**: keeping up with macOS changes, fixing security problems, and deciding what is safe for your users. [FORKING.md](FORKING.md) lists what to rename and how to keep a fork healthy.

## Configuration

One file: `~/.config/arclite/config`. It is created on first launch with every option listed and commented out. Save it and ArcLite applies the change immediately. Open it from the ArcLite menu (Open Config File) or the command bar. Settings (⌘,) has the most common options.

```
space = personal,#759E90,house
space = school,auto,S
sidebar-position = left
content-blocking = true
tab-discard-timeout = 1h
keybind = cmd+shift+p=pin-tab
```

- Every key, its default and what it does: [docs/config.md](docs/config.md)
- A complete example: [examples/config](examples/config)

```sh
APP=/Applications/ArcLite.app/Contents/MacOS/ArcLite
$APP --validate-config   # exit 0 = valid, 1 = problems (file:line: message)
$APP --show-config       # the effective config
$APP --list-options      # every key with its description
$APP --config PATH       # run with a separate profile
$APP --mcp               # MCP server for AI agents (needs remote-control = true)
```

Problems show as a notice at the bottom of the window and in `~/Library/Logs/ArcLite/arclite.log`.

## Default keys

| Key | Action |
|---|---|
| ⌘T | New tab (opens the command bar) |
| ⌘K | Command bar |
| ⌘L | Address field |
| ⌘W, ⌘⇧T | Close tab, reopen closed tab |
| ⌃1 to ⌃5, ⌥⌘← ⌥⌘→ | Switch Space |
| ⌃Tab, ⌃⇧Tab | Next, previous tab |
| ⌘D | Pin or unpin tab |
| ⌘S | Toggle sidebar |
| ⌘⇧C | Copy page URL |
| ⌘⇧J | Downloads |
| ⌥⌘↑ ⌥⌘↓ ⌥⌘0 | Tab volume up, down, reset |
| ⌘F | Find in page |
| ⌘N | New window |
| ⌘, / ⌘⇧, | Settings, reload config |
| Shift-click a link | Peek |

Change any key with `keybind = ...`. `keybind = cmd+s=unbind` removes one.

## Documentation

| Document | What it covers |
|---|---|
| [docs/usage.md](docs/usage.md) | Everyday use |
| [docs/arc-comparison.md](docs/arc-comparison.md) | Feature-by-feature comparison with Arc |
| [docs/arc-import.md](docs/arc-import.md) | What the Arc import reads and how |
| [docs/transition-checks.md](docs/transition-checks.md) | Checklist for switching from Arc |
| [docs/config.md](docs/config.md) | Every config key (generated) |
| [docs/remote-control.md](docs/remote-control.md) | Letting AI agents and scripts drive ArcLite (MCP) |
| [docs/user-css.md](docs/user-css.md) | Per-site CSS, the Boosts replacement |
| [docs/memory.md](docs/memory.md) | How memory is measured and saved |
| [docs/design](docs/design) | Why things are built the way they are |
| [SECURITY.md](SECURITY.md) | Reporting vulnerabilities, known limitations |
| [FORKING.md](FORKING.md) | Making your own browser from this one |
| [PUBLISHING.md](PUBLISHING.md) | Signing and notarizing a release |
| [CHANGELOG.md](CHANGELOG.md) | Notable changes |

## Project layout

| Path | What |
|---|---|
| `Sources/ArcLite/Browser` | Window controller, tabs, Spaces, lifecycle, history, downloads, blocking, site rules and volume, remote control |
| `Sources/ArcLite/MCPBridge.swift` | The `--mcp` server that agents start |
| `Sources/ArcLite/UI` | Sidebar, address bar, command bar, settings, glass |
| `Sources/ArcLite/Config` | Schema (the one list of every option), parser, watcher, keybinds |
| `Sources/ArcLite/Passwords` | Keychain logins and address fill |
| `Sources/ArcLite/Import` | Reading Arc's Chromium profile data (cookies, logins, addresses) |
| `Sources/ArcLite/Theme` | Theme rules and wallpaper watcher |
| `Sources/ArcLiteImport` | Arc sidebar parser (standalone module) |
| `Sources/ArcLitePalette` | Palette extraction and contrast (standalone module) |
| `Tests` | Unit tests (`swift test`) |
| `scripts` | Build, install, release, memory measurement, full test run |

## Contributing

Bug reports, fixes and ideas are welcome, with the expectations in [Maintenance and forking](#maintenance-and-forking). Read [CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md) first.

## License

MIT. See [LICENSE](LICENSE). The software is provided "as is", without warranty of any kind.

ArcLite is not affiliated with The Browser Company. Arc is a trademark of its owner. If you publish a fork, give it your own name and icon.
