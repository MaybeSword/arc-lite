import AppKit

/// The value type of a config option. Validation, the generated default file and the docs all read this.
enum OptionKind {
    case string
    case bool
    case int(ClosedRange<Int>)
    case double(ClosedRange<Double>)
    /// `#rgb`, `#rrggbb` or `#rrggbbaa`. Empty means "unset" (fall back to the next source in the priority chain).
    case color
    /// `90s`, `15m`, `1h30m`, `2d`. `0` disables.
    case duration
    case choice([String])
    case path
    /// A compound value with its own validator (keybind, space, site-css, search-engine).
    case custom(String, (String) -> String?)

    var typeName: String {
        switch self {
        case .string: return "string"
        case .bool: return "bool"
        case .int(let r): return "integer \(r.lowerBound)...\(r.upperBound)"
        case .double(let r): return "number \(fmt(r.lowerBound))...\(fmt(r.upperBound))"
        case .color: return "color (#rrggbb)"
        case .duration: return "duration (e.g. 90s, 15m, 1h)"
        case .choice(let c): return c.joined(separator: " | ")
        case .path: return "path"
        case .custom(let name, _): return name
        }
    }

    /// Returns an error message, or nil when the value is valid.
    func validate(_ v: String) -> String? {
        switch self {
        case .string, .path: return nil
        case .bool: return ConfigValue.bool(v) == nil ? "expected true or false, got \"\(v)\"" : nil
        case .int(let r):
            guard let i = Int(v) else { return "expected an integer, got \"\(v)\"" }
            return r.contains(i) ? nil : "\(i) is out of range \(r.lowerBound)...\(r.upperBound)"
        case .double(let r):
            guard let d = Double(v), d.isFinite else { return "expected a number, got \"\(v)\"" }
            return r.contains(d) ? nil : "\(fmt(d)) is out of range \(fmt(r.lowerBound))...\(fmt(r.upperBound))"
        case .color:
            if v.isEmpty { return nil }
            return ConfigValue.rgba(v) == nil ? "expected a color like #7aa2f7, got \"\(v)\"" : nil
        case .duration: return ConfigValue.duration(v) == nil ? "expected a duration like 15m, got \"\(v)\"" : nil
        case .choice(let c): return c.contains(v) ? nil : "expected one of \(c.joined(separator: ", ")), got \"\(v)\""
        case .custom(_, let f): return f(v)
        }
    }
}

/// Never traps: Int(d) would crash on infinity or values beyond Int's range (e.g. 1e100).
func fmt(_ d: Double) -> String { Int(exactly: d).map(String.init) ?? String(d) }

struct OptionDef {
    let key: String
    let kind: OptionKind
    /// Default values. Empty array = unset. Repeatable options can have several.
    let defaults: [String]
    let description: String
    let category: String
    var repeatable = false
    /// For repeatable options: true = user values add to the defaults (`clear` empties the list),
    /// false = any user value replaces the defaults.
    var appendsToDefaults = false
    var needsRestart = false
}

/// The single source of truth for every option. Parser, validation, the default config file,
/// `--list-options` and docs/config.md are all generated from this list.
enum Schema {
    static let actions = [
        "new-tab", "close-tab", "reopen-closed-tab", "reload", "hard-reload", "back", "forward",
        "focus-address", "command-bar", "toggle-sidebar", "next-tab", "previous-tab",
        "next-space", "previous-space", "goto-space:N", "goto-tab:N", "last-tab", "pin-tab", "reload-config", "open-config", "open-settings",
        "zoom-in", "zoom-out", "zoom-reset", "copy-url", "import-arc", "fill-address", "stop-remote-control", "find",
        "find-next", "find-previous", "print", "web-inspector", "view-source",
        "volume-up", "volume-down", "volume-reset",
        "full-page-screenshot", "copy-markdown", "duplicate-tab", "close-other-tabs", "clear-today", "watch-page", "mute-tab", "picture-in-picture", "reader-mode",
        "translate-page", "split-view", "keep-little-window",
        "downloads", "new-window", "new-private-window", "new-folder", "reopen-closed-window",
        "unbind",
    ]

    static let materials = ["sidebar", "hudWindow", "underWindowBackground", "windowBackground",
                            "contentBackground", "headerView", "menu", "popover", "titlebar",
                            "sheet", "fullScreenUI", "toolTip", "selection", "headerView"]
        .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }

    static let options: [OptionDef] = [
        // General
        OptionDef(key: "config-file", kind: .path, defaults: [],
                  description: "Load another config file. Relative paths are relative to this file. Prefix with ? to make it optional.",
                  category: "General", repeatable: true),
        OptionDef(key: "sync-folder", kind: .path, defaults: [],
                  description: "Folder (normally in iCloud Drive) where pinned tabs sync between Macs. Set up with the command bar's Sync with iCloud Drive. Empty: no sync.",
                  category: "General"),
        OptionDef(key: "startup-url", kind: .string, defaults: [],
                  description: "Page opened at launch. Empty restores the previous session only.",
                  category: "General"),
        OptionDef(key: "new-tab-url", kind: .string, defaults: [],
                  description: "Page a new tab opens. Empty opens the command bar instead (Arc style).",
                  category: "General"),
        OptionDef(key: "restore-session", kind: .bool, defaults: ["true"],
                  description: "Restore Today tabs from the last session.",
                  category: "General"),
        OptionDef(key: "search-engine", kind: .custom("[keyword,]url-template with {query}", validateSearchEngine),
                  defaults: ["https://www.google.com/search?q={query}",
                             "ddg,https://duckduckgo.com/?q={query}",
                             "gh,https://github.com/search?q={query}",
                             "yt,https://www.youtube.com/results?search_query={query}"],
                  description: "Search engines. The first one without a keyword is the default; \"ddg rust\" uses the ddg keyword.",
                  category: "General", repeatable: true),
        OptionDef(key: "search-site-names", kind: .bool, defaults: ["true"],
                  description: "Type a site's name first to search it: \"youtube lofi\", \"amazon usb c cable\", \"maps coffee\". The name alone opens the site. Names: youtube, google, images, maps, gmail, gdrive, translate, duckduckgo, github, wikipedia, amazon, ebay, reddit, twitter, spotify, netflix, linkedin, indeed, stackoverflow, npm, mdn, claude, chatgpt, perplexity. search-engine keywords add more and take precedence.",
                  category: "General"),
        OptionDef(key: "arc-import-path", kind: .path,
                  defaults: ["~/Library/Application Support/Arc/StorableSidebar.json"],
                  description: "Arc sidebar file read by the import-arc command (Spaces and pinned tabs).",
                  category: "General"),
        OptionDef(key: "log-file", kind: .path, defaults: ["~/Library/Logs/ArcLite/arclite.log"],
                  description: "Where config problems and other notices are logged. Relative paths are relative to the config folder.",
                  category: "General"),
        OptionDef(key: "notice-duration", kind: .duration, defaults: ["6s"],
                  description: "How long the small notice at the bottom of the window stays.",
                  category: "General"),
        OptionDef(key: "mini-player", kind: .bool, defaults: ["true"],
                  description: "Show a mini-player in the sidebar when a tab plays audio in the background (title, play/pause, close), and let the system media keys control it.",
                  category: "General"),

        // Theme
        OptionDef(key: "theme", kind: .string, defaults: ["wallpaper"],
                  description: "wallpaper: colors from the desktop picture. none: system colors. Anything else: a file in ~/.config/arclite/themes/.",
                  category: "Theme"),
        OptionDef(key: "wallpaper-theme-mode", kind: .choice(["auto", "light", "dark"]), defaults: ["auto"],
                  description: "Light or dark UI. auto picks from the wallpaper brightness (or the system setting when theme = none).",
                  category: "Theme"),
        OptionDef(key: "wallpaper-palette-colors", kind: .int(1...4), defaults: ["3"],
                  description: "Number of accent colors taken from the wallpaper (besides the dominant color).",
                  category: "Theme"),
        OptionDef(key: "wallpaper-poll-interval", kind: .duration, defaults: ["5s"],
                  description: "How often to check whether the wallpaper changed. 0 checks only on Space and screen changes. Minimum 1s.",
                  category: "Theme"),
        OptionDef(key: "accent-color", kind: .color, defaults: [],
                  description: "Accent color. Overrides the wallpaper and theme accent.",
                  category: "Theme"),
        OptionDef(key: "foreground-color", kind: .color, defaults: [],
                  description: "Sidebar text color. Overrides the computed one (contrast is still enforced).",
                  category: "Theme"),
        OptionDef(key: "window-tint-color", kind: .color, defaults: [],
                  description: "Color laid over the glass. Overrides the wallpaper dominant color.",
                  category: "Theme"),
        OptionDef(key: "window-tint-opacity", kind: .double(0...1), defaults: ["0.22"],
                  description: "Strength of the tint over the glass.",
                  category: "Theme"),
        OptionDef(key: "space-tint-opacity", kind: .double(0...1), defaults: ["0.12"],
                  description: "Strength of the active Space color over the sidebar.",
                  category: "Theme"),
        OptionDef(key: "min-text-contrast", kind: .double(1...21), defaults: ["4.5"],
                  description: "Minimum WCAG contrast ratio for sidebar text. Colors are adjusted until they reach it.",
                  category: "Theme"),

        // Glass
        OptionDef(key: "window-glass-style", kind: .choice(["liquid", "classic"]), defaults: ["liquid"],
                  description: "liquid: macOS 26 Liquid Glass for the window and its controls. classic: NSVisualEffectView frosted glass. liquid falls back to classic before macOS 26.",
                  category: "Glass"),
        OptionDef(key: "window-glass-material", kind: .choice(materials), defaults: ["sidebar"],
                  description: "NSVisualEffectView material behind the sidebar and window.",
                  category: "Glass"),
        OptionDef(key: "window-glass-opacity", kind: .double(0...1), defaults: ["1.0"],
                  description: "Opacity of the glass. Lower values show more of the desktop.",
                  category: "Glass"),
        OptionDef(key: "window-glass-blur", kind: .int(0...100), defaults: ["0"],
                  description: "Extra background blur radius for the see-through part (used when window-glass-opacity < 1). 0 = off.",
                  category: "Glass"),
        OptionDef(key: "window-glass-blending", kind: .choice(["behindWindow", "withinWindow"]), defaults: ["behindWindow"],
                  description: "Blur what is behind the window (desktop) or only the window's own content.",
                  category: "Glass"),
        OptionDef(key: "page-corner-radius", kind: .double(0...40), defaults: ["16"],
                  description: "Corner radius of the web page area. 16 sits concentric inside a macOS 26 window with the default page-inset.",
                  category: "Glass"),
        OptionDef(key: "page-inset", kind: .double(0...40), defaults: ["8"],
                  description: "Gap between the web page and the window edge, showing the glass around it.",
                  category: "Glass"),
        OptionDef(key: "webview-transparent", kind: .bool, defaults: ["false"],
                  description: "Let pages without a background show the glass through them.",
                  category: "Glass"),

        // Window
        OptionDef(key: "window-titlebar", kind: .choice(["unified", "compact"]), defaults: ["unified"],
                  description: "unified: tall title bar like Safari and Finder, the window buttons line up with the sidebar buttons. compact: short title bar.",
                  category: "Window"),
        OptionDef(key: "animation-duration", kind: .double(0...1), defaults: ["0.18"],
                  description: "Length of interface animations in seconds (hover, sidebar, command bar, notices). 0 turns them off. With Reduce motion on in System Settings, nothing slides; things only fade.",
                  category: "Window"),
        OptionDef(key: "command-bar-width", kind: .int(360...1200), defaults: ["680"],
                  description: "Width of the command bar, which opens Spotlight style near the top of the window.",
                  category: "Window"),
        OptionDef(key: "command-bar-max-results", kind: .int(1...30), defaults: ["8"],
                  description: "Most rows the command bar lists at once.",
                  category: "Window"),

        // Sidebar
        OptionDef(key: "sidebar-tab-style", kind: .choice(["card", "list"]), defaults: ["card"],
                  description: "card: the selected tab is a raised card, like Safari and Arc. list: a flat rounded highlight, like the Finder sidebar.",
                  category: "Sidebar"),
        OptionDef(key: "address-bar-style", kind: .choice(["capsule", "rounded", "plain"]), defaults: ["capsule"],
                  description: "Shape of the address field: capsule (macOS 26), rounded rectangle, or plain text without a background.",
                  category: "Sidebar"),
        OptionDef(key: "address-bar-full-url", kind: .bool, defaults: ["false"],
                  description: "Show the full address instead of only the site name, like Safari's Show full website address.",
                  category: "Sidebar"),
        OptionDef(key: "sidebar-width", kind: .int(160...600), defaults: ["260"],
                  description: "Sidebar width in points.", category: "Sidebar"),
        OptionDef(key: "sidebar-position", kind: .choice(["left", "right"]), defaults: ["left"],
                  description: "Which side the sidebar is on.", category: "Sidebar"),
        OptionDef(key: "sidebar-auto-hide", kind: .bool, defaults: ["false"],
                  description: "Hide the sidebar; it slides in when the pointer touches that window edge.",
                  category: "Sidebar"),
        OptionDef(key: "sidebar-auto-hide-trigger-width", kind: .int(1...100), defaults: ["6"],
                  description: "With sidebar-auto-hide, how close (in points) the pointer must come to the window edge to slide the sidebar in.",
                  category: "Sidebar"),
        OptionDef(key: "sidebar-show-favicons", kind: .bool, defaults: ["true"],
                  description: "Fetch and show site icons in the sidebar.", category: "Sidebar"),
        OptionDef(key: "sidebar-row-height", kind: .int(20...60), defaults: ["30"],
                  description: "Height of a tab row.", category: "Sidebar"),
        OptionDef(key: "font-family", kind: .string, defaults: [],
                  description: "Font for the browser UI. Empty = system font.", category: "Sidebar"),
        OptionDef(key: "font-size", kind: .double(8...24), defaults: ["13"],
                  description: "Font size for the browser UI.", category: "Sidebar"),

        // Tabs & memory
        OptionDef(key: "tab-freeze-timeout", kind: .duration, defaults: ["15m"],
                  description: "Background tabs unused this long are paused: media stops and animations freeze. Saves CPU, not memory. 0 = never.",
                  category: "Tabs"),
        OptionDef(key: "battery-freeze-after", kind: .duration, defaults: ["0"],
                  description: "On battery power, freeze background tabs unused this long instead of tab-freeze-timeout. 0 = off (keep using tab-freeze-timeout).",
                  category: "Tabs"),
        OptionDef(key: "tab-discard-timeout", kind: .duration, defaults: ["30m"],
                  description: "Background tabs unused this long are unloaded from memory and reload when you select them (Settings calls this suspending). Tabs playing sound or using the camera or microphone are never suspended. 0 = never.",
                  category: "Tabs"),
        OptionDef(key: "tab-discard-pinned", kind: .bool, defaults: ["false"],
                  description: "Pinned tabs can be frozen and discarded like other tabs. Off keeps them loaded.",
                  category: "Tabs"),
        OptionDef(key: "tab-freeze-exclude", kind: .string, defaults: [],
                  description: "Domain never frozen or discarded (subdomains included).",
                  category: "Tabs", repeatable: true),
        OptionDef(key: "tab-archive-timeout", kind: .duration, defaults: ["12h"],
                  description: "Today (unpinned) tabs unused this long are closed and moved to the archive, like Arc. 0 = never.",
                  category: "Tabs"),
        OptionDef(key: "external-links", kind: .choice(["little", "tab"]), defaults: ["little"],
                  description: "Links opened from other apps. little: a small window of its own (Little Arc); ⌘O or Open in ArcLite keeps it as a tab. tab: a new tab.",
                  category: "Tabs"),
        OptionDef(key: "close-tab-selects", kind: .choice(["recent", "below", "above"]), defaults: ["recent"],
                  description: "Which tab to show after closing one. recent: the tab you used before it. below or above: its neighbor in the sidebar.",
                  category: "Tabs"),
        OptionDef(key: "closed-tab-history", kind: .int(0...1000), defaults: ["100"],
                  description: "How many closed tabs reopen-closed-tab remembers. 0 turns it off.",
                  category: "Tabs"),
        OptionDef(key: "peek", kind: .choice(["pinned", "shift-click", "off"]), defaults: ["pinned"],
                  description: "Peek opens a link in a floating card over the page. pinned: links from a pinned tab to another site, and shift-click. shift-click: only shift-click. off: never.",
                  category: "Tabs"),
        OptionDef(key: "tab-lazy-restore", kind: .bool, defaults: ["true"],
                  description: "Restored tabs load only when first selected.", category: "Tabs"),
        OptionDef(key: "tab-lifecycle-interval", kind: .duration, defaults: ["30s"],
                  description: "How often background tabs are checked for freezing, discarding and archiving. Minimum 1s.",
                  category: "Tabs"),
        OptionDef(key: "tab-discard-on-memory-pressure", kind: .bool, defaults: ["true"],
                  description: "When macOS reports memory pressure, unload least recently used background tabs.",
                  category: "Tabs"),
        OptionDef(key: "tab-memory-pressure-keep", kind: .int(0...100), defaults: ["2"],
                  description: "Background tabs kept loaded on a memory pressure warning (most recently used). Critical pressure keeps none.",
                  category: "Tabs"),
        OptionDef(key: "tab-discard-keep-history", kind: .bool, defaults: ["true"],
                  description: "Discarded tabs remember back/forward history and scroll position and restore them when reloaded.",
                  category: "Tabs"),
        OptionDef(key: "memory-budget", kind: .custom("size (e.g. 2GB, 512MB) or a bare number of MB, or 0", validateMemoryBudget), defaults: ["0"],
                  description: "When ArcLite's total memory goes over this, least recently used background tabs are unloaded until it's back under budget. A bare number means MB. 0 = off; below 512MB is clamped up to 512MB.",
                  category: "Tabs"),

        // History
        OptionDef(key: "history", kind: .bool, defaults: ["true"],
                  description: "Remember visited pages, per Space, so the command bar can find them. Saved in history.json beside state.json.",
                  category: "History"),
        OptionDef(key: "history-max-entries", kind: .int(0...200_000), defaults: ["10000"],
                  description: "Most pages history keeps (the least recently visited go first). 0 keeps none.",
                  category: "History"),
        OptionDef(key: "archive-keep", kind: .duration, defaults: ["30d"],
                  description: "How long closed and auto-archived Today tabs stay in the archive. 0 = forever.",
                  category: "History"),
        OptionDef(key: "archive-max-entries", kind: .int(0...50_000), defaults: ["2000"],
                  description: "Most tabs the archive keeps. 0 turns the archive off.",
                  category: "History"),
        OptionDef(key: "command-bar-history-results", kind: .int(0...30), defaults: ["4"],
                  description: "Most history and archive rows the command bar mixes in while you type. \"history:\" or \"archive:\" in front of the query lists only those.",
                  category: "History"),
        OptionDef(key: "page-index-max-mb", kind: .int(0...100_000), defaults: ["200"],
                  description: "Maximum MB of page content in the on-device full-text index, excluding SQLite overhead. With history enabled and a positive history limit, eligible pages are saved as reader text and HTML. The oldest pages are dropped first. 0 disables the index. Clear History removes saved copies. Private windows are skipped.",
                  category: "History"),

        // Privacy
        OptionDef(key: "content-blocking", kind: .bool, defaults: ["true"],
                  description: "Block ads and trackers with the content-blocker-list filter lists (WebKit content rules). Lists given as URLs are downloaded only while this is on.",
                  category: "Privacy"),
        OptionDef(key: "clean-links", kind: .bool, defaults: ["true"],
                  description: "Remove tracking parameters (utm_*, fbclid, gclid, YouTube and Spotify si, ...) from links before they load and from copied URLs.",
                  category: "Privacy"),
        OptionDef(key: "content-blocker-list", kind: .string,
                  defaults: ["https://easylist.to/easylist/easylist.txt", "https://easylist.to/easylist/easyprivacy.txt",
                             "https://easylist-downloads.adblockplus.org/fanboy-cookiemonster.txt",
                             "https://easylist-downloads.adblockplus.org/fanboy-annoyance.txt",
                             "https://ublockorigin.github.io/uAssets/filters/filters.txt"],
                  description: "Adblock Plus style filter list: an https URL or a file path (relative to the config folder). Any value replaces the defaults.",
                  category: "Privacy", repeatable: true),
        OptionDef(key: "block-popup-ads", kind: .bool, defaults: ["true"],
                  description: "Stop pages from opening ad tabs when you click: scripts opening another site with no window size, and anything an embedded frame from another site opens. Links and sign-in popups still open; content-blocker-allow sites are exempt.",
                  category: "Privacy"),
        OptionDef(key: "content-blocker-allow", kind: .string, defaults: [],
                  description: "Site where nothing is blocked (subdomains included), e.g. example.com.",
                  category: "Privacy", repeatable: true),
        OptionDef(key: "content-blocker-update-interval", kind: .duration, defaults: ["4d"],
                  description: "How often downloaded filter lists are fetched again. 0 downloads once and keeps that copy.",
                  category: "Privacy"),

        // Sites
        OptionDef(key: "youtube-block-ads", kind: .bool, defaults: ["false"],
                  description: "Block YouTube video ads (removed from the player data; any that still start are muted and skipped) and hide feed ads. Off by default: YouTube currently treats this script's presence as ad-blocker tampering and withholds the video entirely (a black, stuck player), on top of its usual anti-adblock wall. Turn it on with the command bar (\"YouTube: Block Ads\") if you want to risk it; general ad/tracker blocking (content-blocking) is unaffected either way. Applies to tabs opened after the change.",
                  category: "Sites"),
        OptionDef(key: "youtube-hide-shorts", kind: .bool, defaults: ["true"],
                  description: "Hide YouTube Shorts shelves, tabs and links; a Shorts link opens as a normal video.",
                  category: "Sites"),
        OptionDef(key: "youtube-hide-recommendations", kind: .bool, defaults: ["false"],
                  description: "Hide YouTube's home feed, related videos and end-screen suggestions. Also in the command bar.",
                  category: "Sites"),
        OptionDef(key: "youtube-hide-comments", kind: .bool, defaults: ["false"],
                  description: "Hide comments under YouTube videos.",
                  category: "Sites"),
        OptionDef(key: "instagram-block-reels", kind: .bool, defaults: ["true"],
                  description: "Block Instagram Reels pages and hide links to them. Posts, stories and messages still work.",
                  category: "Sites"),
        OptionDef(key: "tiktok-block-scrolling", kind: .bool, defaults: ["true"],
                  description: "Block TikTok's For You, Following and Explore feeds and scrolling to the next video. A link to one video still opens.",
                  category: "Sites"),
        OptionDef(key: "site", kind: .custom("domain: space=name, reader, mute, dark, nojs, block=HH-HH", SiteRules.validate),
                  defaults: [],
                  description: "Rules for one site (subdomains included). space sends tabs there by default; reader turns on Reader Mode; mute mutes the tab; dark forces a dark-mode filter; nojs turns off JavaScript; block=HH-HH blocks the page during those local hours (wraps past midnight, e.g. 22-6). Repeat for more sites; a later line for the same site overrides an earlier one.",
                  category: "Sites", repeatable: true),

        // Safety
        OptionDef(key: "https-first", kind: .bool, defaults: ["true"],
                  description: "Try HTTPS first for every page and fall back to plain HTTP only when a site has no HTTPS (macOS 15.2 or later; new tabs).",
                  category: "Privacy"),

        // Spaces
        OptionDef(key: "space", kind: .custom("Name,color|auto,icon", validateSpace),
                  defaults: ["Personal,auto,house", "Work,auto,briefcase"],
                  description: "A Space. color auto takes a wallpaper accent. icon is one of \(SpaceIcon.names.joined(separator: ", ")), or a letter. Any space line replaces the default Spaces.",
                  category: "Spaces", repeatable: true),
        OptionDef(key: "space-separate-cookies", kind: .bool, defaults: ["true"],
                  description: "Each Space keeps its own cookies, logins and storage.",
                  category: "Spaces", needsRestart: true),

        // Keybinds
        OptionDef(key: "keybind", kind: .custom("mods+key=action", validateKeybind),
                  defaults: [
                      "cmd+shift+j=downloads", "cmd+t=new-tab", "cmd+w=close-tab", "cmd+shift+t=reopen-closed-tab",
                      "cmd+r=reload", "cmd+shift+r=hard-reload", "cmd+[=back", "cmd+]=forward",
                      "cmd+l=focus-address", "cmd+k=command-bar", "cmd+s=toggle-sidebar",
                      "ctrl+tab=next-tab", "ctrl+shift+tab=previous-tab",
                      "cmd+alt+right=next-space", "cmd+alt+left=previous-space",
                      "ctrl+1=goto-space:1", "ctrl+2=goto-space:2", "ctrl+3=goto-space:3",
                      "ctrl+4=goto-space:4", "ctrl+5=goto-space:5",
                      "cmd+1=goto-tab:1", "cmd+2=goto-tab:2", "cmd+3=goto-tab:3", "cmd+4=goto-tab:4",
                      "cmd+5=goto-tab:5", "cmd+6=goto-tab:6", "cmd+7=goto-tab:7", "cmd+8=goto-tab:8", "cmd+9=last-tab",
                      "cmd+d=pin-tab", "cmd+shift+comma=reload-config", "cmd+comma=open-settings",
                      "cmd+equal=zoom-in", "cmd+minus=zoom-out", "cmd+0=zoom-reset",
                      "cmd+shift+c=copy-url", "cmd+f=find", "cmd+n=new-window", "cmd+shift+n=new-private-window",
                      "cmd+shift+equal=zoom-in", "cmd+g=find-next", "cmd+shift+g=find-previous", "cmd+p=print",
                      "cmd+alt+i=web-inspector", "cmd+alt+u=view-source",
                      "cmd+alt+up=volume-up", "cmd+alt+down=volume-down", "cmd+alt+0=volume-reset",
                      "cmd+shift+alt+c=copy-markdown", "cmd+shift+d=duplicate-tab", "cmd+shift+m=mute-tab",
                      "cmd+shift+p=picture-in-picture", "cmd+alt+r=reader-mode", "cmd+alt+backslash=split-view",
                      "cmd+o=keep-little-window",
                  ],
                  description: "Shortcut. Adds to the defaults; \"cmd+t=unbind\" removes one, \"clear\" removes all. Actions: \(actions.joined(separator: ", ")).",
                  category: "Keybinds", repeatable: true, appendsToDefaults: true),

        // Pages
        OptionDef(key: "user-css", kind: .path, defaults: [],
                  description: "CSS file injected into every page. Edits apply live.", category: "Pages"),
        OptionDef(key: "site-css", kind: .custom("domain,path", validateSiteCSS), defaults: [],
                  description: "CSS file for one site (subdomains included, a leading www. is ignored).", category: "Pages", repeatable: true),
        OptionDef(key: "user-css-watch-latency", kind: .duration, defaults: ["0.1s"],
                  description: "How long to wait after a CSS file changes before re-applying it (merges bursts of saves).",
                  category: "Pages"),
        OptionDef(key: "user-css-poll-interval", kind: .duration, defaults: ["2s"],
                  description: "Fallback check for CSS files whose folder doesn't exist yet and so can't be watched. 0 disables. Minimum 0.5s.",
                  category: "Pages"),
        OptionDef(key: "zoom-step", kind: .double(0.01...1), defaults: ["0.1"],
                  description: "How much zoom-in and zoom-out change the page zoom (0.1 = 10%).",
                  category: "Pages"),
        OptionDef(key: "zoom-min", kind: .double(0.1...1), defaults: ["0.3"],
                  description: "Smallest page zoom zoom-out goes to.",
                  category: "Pages"),
        OptionDef(key: "zoom-max", kind: .double(1...10), defaults: ["3"],
                  description: "Largest page zoom zoom-in goes to.",
                  category: "Pages"),
        OptionDef(key: "user-agent", kind: .string, defaults: [],
                  description: "Custom user agent. Empty = Safari's. Applies to new tabs.", category: "Pages"),
        OptionDef(key: "link-hints-enabled", kind: .bool, defaults: ["false"],
                  description: "Press F on a page (not while typing in a field) to label every link with letters; type a label to click it, hold Shift to open it in a background tab. Escape cancels. Off by default: capturing F steals it from sites with their own F shortcut (YouTube, Vimeo, Gmail).",
                  category: "Pages"),
        OptionDef(key: "page-watch-interval", kind: .duration, defaults: ["5m"],
                  description: "Default minutes between Watch This Page checks (minimum 1m). Each watch can be given its own interval when it is started.",
                  category: "Pages"),
        OptionDef(key: "remote-control", kind: .bool, defaults: ["false"],
                  description: "Let scripts and coding agents (Claude Code, Codex, through ArcLite --mcp) drive ArcLite: open pages, read them, click, type and take screenshots. Listens on 127.0.0.1 only and needs the token in remote-control.json next to this file. Anything with that token can act as you on sites you're signed in to.",
                  category: "Pages"),
        OptionDef(key: "remote-control-port", kind: .int(1024...65535), defaults: ["9555"],
                  description: "Local port for remote-control.", category: "Pages"),
        OptionDef(key: "remote-control-space", kind: .string, defaults: [],
                  description: "A Space agents may use (repeat the line for more). None listed = every Space.",
                  category: "Pages", repeatable: true),
        OptionDef(key: "remote-control-block", kind: .string, defaults: [],
                  description: "A site agents may never open, read or act on, like bank.com (subdomains included; repeat for more).",
                  category: "Pages", repeatable: true),
        OptionDef(key: "remote-control-upload-folder", kind: .path, defaults: ["~/Downloads/ArcLite Uploads"],
                  description: "The only folder agents can upload files from.", category: "Pages"),
        OptionDef(key: "developer-extras", kind: .bool, defaults: ["true"],
                  description: "Allow Inspect Element (right-click a page).", category: "Pages"),
        OptionDef(key: "popup-windows", kind: .bool, defaults: ["true"],
                  description: "Open sized popups in separate windows for sign-in and payment flows.", category: "Pages"),
        OptionDef(key: "downloads-folder", kind: .path, defaults: ["~/Downloads"],
                  description: "Where downloads are saved.", category: "Pages"),
    ]

    static let byKey: [String: OptionDef] = Dictionary(uniqueKeysWithValues: options.map { ($0.key, $0) })
    static var categories: [String] { options.map(\.category).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }

    // MARK: compound validators

    static func validateSearchEngine(_ v: String) -> String? {
        let tmpl = v.split(separator: ",", maxSplits: 1).count == 2 && !v.hasPrefix("http") ? String(v.split(separator: ",", maxSplits: 1)[1]) : v
        guard tmpl.contains("{query}") else { return "search engine needs {query} in the URL" }
        guard URL(string: tmpl.replacingOccurrences(of: "{query}", with: "x"))?.scheme != nil else { return "\"\(tmpl)\" is not a URL" }
        return nil
    }

    static func validateSpace(_ v: String) -> String? {
        let p = v.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !p[0].isEmpty else { return "space needs a name: Name,color,icon" }
        if p.count > 1, !p[1].isEmpty, p[1] != "auto", ConfigValue.rgba(p[1]) == nil { return "space color \"\(p[1])\" is not auto or #rrggbb" }
        if p.count > 3 { return "space takes Name,color,icon" }
        return nil
    }

    static func validateMemoryBudget(_ v: String) -> String? {
        ConfigValue.bytes(v) == nil ? "expected a size like 2GB or 512MB, got \"\(v)\"" : nil
    }

    static func validateSiteCSS(_ v: String) -> String? {
        let p = v.split(separator: ",", maxSplits: 1)
        return p.count == 2 && !p[0].trimmingCharacters(in: .whitespaces).isEmpty ? nil : "site-css takes domain,path"
    }

    static func validateKeybind(_ v: String) -> String? {
        if v == "clear" { return nil }
        guard let eq = v.lastIndex(of: "=") else { return "keybind takes mods+key=action" }
        let action = String(v[v.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        let parsed = KeyCombo.parse(String(v[..<eq]))
        if let err = parsed.error { return err }
        // A key with no cmd/ctrl/alt would swallow typing in every text field and page.
        if let c = parsed.combo, action != "unbind",
           NSEvent.ModifierFlags(rawValue: c.modifiers).intersection([.command, .control, .option]).isEmpty,
           !(c.key.hasPrefix("f") && c.key.count > 1) {
            return "keybind \"\(v[..<eq])\" needs cmd, ctrl or alt (plain keys would eat typing)"
        }
        for kind in ["space", "tab"] where action.hasPrefix("goto-\(kind):") {
            return Int(action.dropFirst("goto-\(kind):".count)).map { $0 >= 1 ? nil : "\(kind) number starts at 1" } ?? "goto-\(kind) needs a number"
        }
        return actions.contains(action) ? nil : "unknown action \"\(action)\""
    }
}
