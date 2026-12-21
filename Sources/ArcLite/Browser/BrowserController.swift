import AppKit
import WebKit

/// The browser: Spaces, tabs, session, history and settings, shared by every window.
/// Window-specific state (which Space and tab a window shows) lives in BrowserWindow.
final class BrowserController: NSObject, NSWindowDelegate {
    private(set) var windows: [BrowserWindow] = []
    /// The window the user works in (the key window, or the last one that was).
    private(set) var current: BrowserWindow!
    var window: NSWindow { current.window }
    var sidebar: SidebarView { current.sidebar }
    var commandBar: CommandBar { current.commandBar }
    var activeSpaceIndex: Int { current.spaceIndex }

    private(set) var spaces: [Space] = []
    /// Private windows' Spaces (never saved, never in the Space switcher). See PrivateWindow.swift.
    var privateSpaces: [Space] = []
    /// Spaces removed from the config this session, unloaded, by name (see syncSpaces).
    private var removedSpaces: [String: Space] = [:]
    private(set) var theme: ResolvedTheme
    var config: Config { ConfigManager.shared.config }
    private var keymap: [KeyCombo: String] = [:]
    let wallpaper = WallpaperWatcher()
    private var state: SavedState
    /// Copy of a state.json that could not be read at launch (the user is told once the window is up).
    private var unreadableStateBackup: URL?
    private var savedBlockedNoticeShown = false
    private var lifecycleTimer: Timer?
    private var memoryPressure: DispatchSourceMemoryPressure?
    /// Destinations of downloads in progress.
    private let downloads = DownloadList()
    /// The last tracked URL cleaned in each web view, to let a redirect back to it through.
    var cleanedLinks: [ObjectIdentifier: (url: URL, at: Date)] = [:]
    var popupWindows: [ObjectIdentifier: (window: NSWindow, space: Space)] = [:]
    /// The last finished download, for "Show Last Download in Finder".
    private var lastDownload: URL?
    /// Popup web views and the tab that opened them, to return there when the popup closes itself.
    private var popupOpeners: [ObjectIdentifier: UUID] = [:]
    /// When a Peek page last crashed and was reloaded.
    private var peekCrashReloads: [ObjectIdentifier: Date] = [:]
    /// Closed Today tabs by Space name, so a reopen never lands in another Space's cookie jar, with
    /// their back/forward history (WKWebView.interactionState) when the page was loaded.
    private var closedTabs: [(url: URL, space: String, title: String, interaction: Any?)] = []
    /// Closed windows (not the last one, which stays hidden), newest last.
    private var closedWindows: [SavedState.SavedWindow] = []
    private var saveWork: DispatchWorkItem?
    /// When the oldest unsaved change was made: saves wait at most 5 s for changes to settle.
    private var savePendingSince: Date?
    /// The last session save failed (the user was told; cleared by the next good save).
    private var saveFailed = false
    private var faviconCache: [String: NSImage] = [:]
    /// Separate data stores are fixed at launch (space-separate-cookies needs a restart).
    private let separateCookies: Bool
    let history = HistoryStore(file: SavedState.directory.appendingPathComponent("history.json"))
    let archive = ArchiveStore(file: SavedState.directory.appendingPathComponent("archive.json"))
    /// On-device full-text index and saved reader copies of pages read (PageIndex.swift).
    var pageIndexGeneration = UUID()
    let pageIndex = PageIndex(file: SavedState.directory.appendingPathComponent("page-index.sqlite"),
                              maxMB: ConfigManager.shared.config.int("page-index-max-mb"))
    /// In-flight saved-copy loads, so didFinish/loadFailed skip history, re-indexing and retry loops.
    private var savedCopyNavigations: [ObjectIdentifier: WKNavigation] = [:]
    private let privateDownloadOrigins = NSHashTable<WKDownload>.weakObjects()
    private let contentBlocker = ContentBlocker(directory: SavedState.directory)
    let locationAccess = LocationAccess()
    /// Site permissions, per-host zoom, find and web notifications (PageTools.swift).
    let pageTools = PageToolsState(directory: SavedState.directory)
    /// Background page watches (PageWatch.swift).
    let pageWatch = PageWatchService()
    /// The tab the sidebar mini-player shows and the media keys control (see MiniPlayer.swift).
    var mediaState = MiniPlayer.State()
    /// Tab whose pause was just requested; its late "playing" reports are ignored until it reports paused.
    var pauseInFlight: UUID?
    let mediaKeys = MediaKeys()

    /// Peek web views and the Space whose cookies they use.
    var peekSpaces: [ObjectIdentifier: Space] = [:]

    var activeSpace: Space { current.activeSpace }
    var activeTab: Tab? { current.activeTab }

    override init() {
        theme = ThemeResolver.resolve(config: ConfigManager.shared.config, palette: nil, spaces: [], systemDark: false)
        separateCookies = ConfigManager.shared.config.bool("space-separate-cookies")
        (state, unreadableStateBackup) = SavedState.load(from: SavedState.url)
        super.init()
        if config.bool("history"), let saved = state.recentlyClosed?.bounded(maxTabs: config.int("closed-tab-history")) {
            closedWindows = saved.windows
            closedTabs = saved.tabs.compactMap { item in
                guard let url = URL(string: item.url) else { return nil }
                return (url, item.space, item.title, nil)
            }
        }

        // A --config run keeps its window frame in its own state.json, not the real profile's defaults.
        let first = BrowserWindow(browser: self, autosave: ConfigManager.overridePath == nil)
        first.window.delegate = self
        windows = [first]
        current = first

        wallpaper.window = window
        contentBlocker.notify = { [weak self] msg in self?.showNotice(msg) }
        contentBlocker.onChange = { [weak self] in self?.applyContentRules() }
        wirePageTools()
        pageWatch.attach(self)
        wallpaper.onPalette = { [weak self] _ in self?.applyTheme() }
        wireMediaKeys()

        ConfigManager.shared.notify = { [weak self] msg in self?.showNotice(msg) }
        ConfigManager.shared.observe { [weak self] cfg, changed in self?.apply(config: cfg, changed: changed) }

        syncSpaces()
        restoreSession()
        restoreWindows()
        apply(config: config, changed: Set(Schema.options.map(\.key)))
        installKeyMonitor()
        installMouseMonitor()

        let startup = config.string("startup-url")
        // Reuse a restored tab already showing the startup page instead of adding one per launch.
        if !startup.isEmpty, let u = resolveInput(startup).0,
           let existing = activeSpace.allTabs.first(where: { $0.url?.absoluteString.trimmingSuffix("/") == u.absoluteString.trimmingSuffix("/") }) {
            select(existing)
        } else if !startup.isEmpty { navigate(startup, newTab: true) }
        else if let t = activeTab { select(t) }

        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.saveNow()
            self?.history.saveNow(sync: true)
            self?.archive.save(sync: true)
            self?.mediaKeys.clear()
        }
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            self?.applyTheme()
        }
    }

    var isWindowVisible: Bool { windows.contains { $0.window.isVisible } }

    /// Opens another window on the same Spaces. It starts on the current Space with no tab selected.
    func newWindow() {
        let w = BrowserWindow(browser: self, autosave: false)
        w.window.delegate = self
        let from = current
        // A normal window opened from a Private one starts on the Space the last normal window showed.
        w.spaceIndex = from?.isPrivate == true ? (windows.first(where: { !$0.isPrivate })?.spaceIndex ?? 0) : (from?.spaceIndex ?? 0)
        if let f = from?.window.frame {
            w.window.setFrame(f, display: false)
            w.window.setFrameTopLeftPoint(w.window.cascadeTopLeft(from: NSPoint(x: f.minX, y: f.maxY)))
        } else { w.window.center() }
        w.setSelected(nil, in: w.activeSpace)
        windows.append(w)
        current = w
        w.applyTheme(theme)
        Glass.setWindowBlur(w.window, radius: config.int("window-glass-blur"))
        w.showActiveTab()
        w.window.makeKeyAndOrderFront(nil)
        Log.write("window: opened window \(windows.count), visible=\(w.window.isVisible) frame=\(w.window.frame)")
        commandBar.show(newTab: true)
    }

    /// Adds a Private window to the window list and makes it the one the user works in.
    func registerPrivateWindow(_ w: BrowserWindow) {
        windows.append(w)
        current = w
    }

    /// Takes a closed Private window out of the window list and picks the next window to work in.
    func releasePrivateWindow(_ w: BrowserWindow) {
        windows.removeAll { $0 === w }
        if current === w { current = windows.last ?? current }
        wallpaper.window = current.window
    }

    /// Every window's sidebar (tabs, titles and selection can show in all of them).
    func rebuildSidebars() { for w in windows { w.sidebar.rebuild() } }

    /// Windows showing `space` reload their page area; the others redraw their sidebar.
    private func refreshWindows(showing space: Space? = nil) {
        for w in windows {
            if space == nil || w.activeSpace === space { w.showActiveTab() } else { w.sidebar.rebuild() }
        }
    }

    private func browserWindow(for nsWindow: NSWindow?) -> BrowserWindow? { windows.first { $0.window === nsWindow } }
    func owns(_ nsWindow: NSWindow?) -> Bool { browserWindow(for: nsWindow) != nil }

    func showWindow() {
        window.makeKeyAndOrderFront(nil)
        Glass.setWindowBlur(window, radius: config.int("window-glass-blur"))
        if activeTab == nil && config.string("startup-url").isEmpty { commandBar.show(newTab: true) }
        if let b = unreadableStateBackup {
            unreadableStateBackup = nil
            showNotice((state.restoredFromBackup ? "Could not read the saved session; restored the backup. " : "Could not read the saved session; ")
                       + "a copy is at \(b.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))")
        } else if state.restoredFromBackup && !savedBlockedNoticeShown {
            savedBlockedNoticeShown = true
            showNotice("The saved session was missing; restored it from the backup")
        } else if (history.saveBlocked || archive.saveBlocked) && !savedBlockedNoticeShown {
            savedBlockedNoticeShown = true
            showNotice("Could not read history or archive; it will not be saved this time (see log)")
        } else if state.saveBlocked && !savedBlockedNoticeShown {
            savedBlockedNoticeShown = true
            showNotice("Could not read the saved session; tabs will not be saved this time (see log)")
        }
    }

    // MARK: Config

    private func apply(config c: Config, changed: Set<String>) {
        keymap = Keybinds.table(from: c)
        // history = false stops recording but keeps what is saved; only Clear History deletes it.
        history.recording = c.bool("history")
        history.maxEntries = c.int("history-max-entries")
        history.prune()
        pageIndex.maxMB = c.int("page-index-max-mb")
        archive.maxEntries = c.int("archive-max-entries")
        archive.keep = c.duration("archive-keep")
        archive.prune()
        if changed.contains(where: { ["youtube-", "instagram-", "tiktok-"].contains(where: $0.hasPrefix) }) { pushSiteTweaks() }
        if changed.contains("link-hints-enabled") { pushLinkHints() }
        if changed.contains("remote-control") || changed.contains("remote-control-port") {
            MainActor.assumeIsolated {
                RemoteControl.shared.browser = self
                RemoteControl.shared.update(enabled: c.bool("remote-control"), port: c.int("remote-control-port"))
            }
        }
        if changed.contains("mini-player") { applyMiniPlayerSetting() }
        if changed.contains(where: { $0.hasPrefix("space") }) { syncSpaces() }
        wallpaper.configure(interval: c.duration("wallpaper-poll-interval"), colors: c.int("wallpaper-palette-colors"),
                            enabled: c.string("theme") == "wallpaper")
        for w in windows {
            Glass.setWindowBlur(w.window, radius: c.int("window-glass-blur"))
            if changed.contains("sidebar-auto-hide") { w.sidebarShown = !c.bool("sidebar-auto-hide") }
        }
        let transparent = c.bool("webview-transparent")
        for s in allSpaces { for t in s.allTabs { if let w = t.webView { setTransparent(w, transparent) } } }
        if changed.contains("user-agent") {
            for s in allSpaces { for t in s.allTabs { t.webView?.customUserAgent = c.string("user-agent").isEmpty ? nil : c.string("user-agent") } }
        }
        for s in allSpaces { for t in s.allTabs { t.webView?.isInspectable = c.bool("developer-extras") } }
        startLifecycleTimer()
        startCSSWatch()
        contentBlocker.configure(c)
        applyTheme()
    }

    func applyTheme() {
        let systemDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        theme = ThemeResolver.resolve(config: config, palette: wallpaper.palette, spaces: spaces.map(\.spec), systemDark: systemDark)
        for w in windows { w.applyTheme(theme) }
    }

    private func syncSpaces() {
        var specs: [SpaceSpec] = []
        // Names are the identity of a Space (state, data store), so a repeated name is ignored.
        for spec in config.all("space").map(SpaceSpec.parse) where !specs.contains(where: { $0.name == spec.name }) { specs.append(spec) }
        for extra in state.extraSpaces where !specs.contains(where: { $0.name == extra.name }) { specs.append(extra) }
        if specs.isEmpty { specs = [SpaceSpec(name: "Personal", colorHex: nil, icon: "house")] }
        let initial = spaces.isEmpty
        // Record the current tabs first, so a Space removed from the config (or renamed while typing)
        // gets its tabs back when it reappears instead of being saved over as empty.
        if !initial { saveNow() }
        var activeNames = initial ? [state.activeSpace] : windows.map { $0.isPrivate ? nil : Optional($0.activeSpace.spec.name) }
        var old = Dictionary(spaces.map { ($0.spec.name, $0) }, uniquingKeysWith: { a, _ in a })
        // A renamed Space keeps its tabs, history and website data (logins).
        let previous = initial ? (state.spaceOrder ?? []) : spaces.map(\.spec.name)
        if let (from, to) = SavedState.detectRename(old: previous, new: specs.map(\.name)),
           removedSpaces[to] == nil, state.renameSpace(from: from, to: to) {
            Log.write("spaces: \(from) renamed to \(to)")
            history.renameSpace(from: from, to: to)
            archive.renameSpace(from: from, to: to)
            FavoritesStore.shared.renameSpace(from: from, to: to)
            for i in closedTabs.indices where closedTabs[i].space == from { closedTabs[i].space = to }
            for i in closedWindows.indices where closedWindows[i].space == from { closedWindows[i].space = to }
            if let s = old.removeValue(forKey: from) { old[to] = s }
            activeNames = activeNames.map { $0 == from ? to : $0 }
        }
        spaces = specs.map { spec in
            if let s = old[spec.name] ?? removedSpaces.removeValue(forKey: spec.name) {
                s.spec = spec; s.storeID = state.storeID(for: spec.name); return s
            }
            let s = Space(spec: spec, storeID: state.storeID(for: spec.name))
            if !initial { restoreTabs(into: s) }
            return s
        }
        // A Space removed from the config (or renamed while typing) is unloaded, not dropped: its pages
        // stop, and if it comes back this session its tabs, Today list and history come back with it.
        for (name, s) in old where !spaces.contains(where: { $0 === s }) {
            for t in s.allTabs { unload(t) }
            removedSpaces[name] = s
        }
        for (w, name) in zip(windows, activeNames) { w.spaceIndex = spaces.firstIndex { $0.spec.name == name } ?? 0 }
        if !initial { refreshWindows(); scheduleSave() }
    }

    private func installMouseMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] e in
            self?.browserWindow(for: e.window)?.mouseMoved(e)
            return e
        }
    }

    // MARK: Notices

    func showNotice(_ text: String) { current.showNotice(text) }

    // MARK: Keys

    private func installKeyMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            // Little Arc window: ⌘O keeps the page as a tab.
            if let little = e.window as? LittleWindow, let combo = KeyCombo(event: e), self?.keymap[combo] == "keep-little-window" {
                little.keepAsTab?(); return nil
            }
            guard let self, let w = self.browserWindow(for: e.window) else { return e }
            // Escape closes Peek (the page in it has the keyboard).
            if w.peek != nil, e.keyCode == 53, e.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
                self.closePeek(in: w); return nil
            }
            guard let combo = KeyCombo(event: e), let action = self.keymap[combo] else { return e }
            // Let the command bar keep Escape, arrows and Enter.
            if self.commandBar.isOpen && combo.modifiers == 0 { return e }
            self.perform(action)
            return nil
        }
    }

    func perform(_ action: String) {
        if performPageTool(action) { return }
        if performPageWatch(action) { return }
        if performQualityOfLife(action) { return }
        let wv = activeTab?.webView
        switch action {
        case "new-window": newWindow()
        case "new-private-window": newPrivateWindow()
        case "new-folder": if !activeSpace.isPrivate { newFolder(in: activeSpace) }
        case "new-tab":
            let u = config.string("new-tab-url")
            if u.isEmpty { commandBar.show(newTab: true) } else { navigate(u, newTab: true) }
        // With no tab left, Cmd-W closes the window (Arc, Safari).
        case "close-tab": if let t = activeTab { close(t) } else { window.performClose(nil) }
        case "downloads": downloads.show()
        case "reopen-closed-tab":
            if let c = closedTabs.popLast() {
                guard let si = spaces.firstIndex(where: { $0.spec.name == c.space }) else {
                    showNotice("Can't reopen: the Space \(c.space) is gone"); return
                }
                // Reopened, so it leaves the archive too.
                if let a = archive.tabs.last(where: { $0.url == c.url.absoluteString && $0.space == c.space }) { archive.remove(a) }
                switchSpace(to: si)
                let t = Tab(url: c.url, title: c.title)
                // Back/forward history comes back with it (restoreInteraction, on load).
                if let st = c.interaction { t.savedInteraction = (st, c.url) }
                spaces[si].today.append(t)
                select(t)
            } else { showNotice("No closed tabs to reopen") }
        case "reopen-closed-window": reopenClosedWindow()
        case "reload": if let t = activeTab { if t.webView == nil { select(t) } else { wv?.reload() } }
        case "hard-reload": wv?.reloadFromOrigin()
        case "back": wv?.goBack()
        case "forward": wv?.goForward()
        case "focus-address":
            if config.bool("sidebar-auto-hide") && !current.sidebarShown { current.setSidebar(shown: true) }
            sidebar.focusAddress()
        case "command-bar": commandBar.show(newTab: false, text: activeTab?.url?.absoluteString ?? "")
        case "toggle-sidebar":
            var cfgAuto = config.bool("sidebar-auto-hide")
            cfgAuto.toggle()
            // Toggling is a session override of sidebar-auto-hide; the config value wins again on reload.
            ConfigManager.shared.overrideForSession("sidebar-auto-hide", cfgAuto ? "true" : "false")
        case "next-tab", "previous-tab":
            let tabs = sidebarOrder(activeSpace)
            guard !tabs.isEmpty else { return }
            let i = tabs.firstIndex { $0.id == current.selectedID(in: activeSpace) } ?? 0
            select(tabs[(i + (action == "next-tab" ? 1 : -1) + tabs.count) % tabs.count])
        case "next-space": switchSpace(to: (activeSpaceIndex + 1) % spaces.count)
        case "previous-space": switchSpace(to: (activeSpaceIndex - 1 + spaces.count) % spaces.count)
        case "pin-tab": if let t = activeTab { togglePin(t) }
        case "reload-config": ConfigManager.shared.reload(manual: true)
        case "open-config": ConfigManager.shared.openInEditor()
        case "open-settings": showSettings()
        case "copy-url":
            if let u = activeTab?.url.map(cleanedForSharing) {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(u.absoluteString, forType: .string)
                showNotice("Copied \(u.absoluteString)")
            }
        case "import-arc": importArc()
        case "volume-up", "volume-down", "volume-reset": changeVolume(action)
        case "stop-remote-control":
            ConfigManager.shared.set("remote-control", "false")
            showNotice("Remote control is off. Turn it back on with remote-control = true.")
        case "fill-address": MainActor.assumeIsolated { fillAddress() }
        case "find": commandBar.show(newTab: false, find: true)
        case "last-tab": if let t = sidebarOrder(activeSpace).last { select(t) }
        default:
            if action.hasPrefix("goto-tab:"), let n = Int(action.dropFirst("goto-tab:".count)), n >= 1 {
                let tabs = sidebarOrder(activeSpace)
                if n <= tabs.count { select(tabs[n - 1]) }
            }
            if action.hasPrefix("goto-space:"), let n = Int(action.dropFirst("goto-space:".count)), n >= 1, n <= spaces.count {
                switchSpace(to: n - 1)
            }
        }
    }

    /// Tabs top to bottom as the sidebar lists them: pinned, then Today newest first.
    private func sidebarOrder(_ s: Space) -> [Tab] { s.pinned + s.today.reversed() }

    private var settingsWindow: SettingsWindow?

    func showSettings() {
        if settingsWindow == nil { settingsWindow = SettingsWindow(browser: self) }
        settingsWindow?.show()
    }

    func commands() -> [CommandBar.Item] {
        var out: [CommandBar.Item] = [
            .init(title: "Settings", subtitle: "Tab suspending and memory per Space", icon: "settings") { [weak self] in self?.showSettings() },
            .init(title: "Reload Config", subtitle: ConfigManager.configFile.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"), icon: "reload") { [weak self] in self?.perform("reload-config") },
            .init(title: "Open Config File", subtitle: "Edit in your text editor", icon: "document") { [weak self] in self?.perform("open-config") },
            .init(title: "Import from Arc", subtitle: "Spaces, tabs, history, sign-ins, passwords and addresses", icon: "download") { [weak self] in self?.perform("import-arc") },
            .init(title: "Fill Address", subtitle: "Fill this page’s form from a saved address", icon: "document") { [weak self] in self?.perform("fill-address") },
            .init(title: "Run Shortcut", subtitle: "Run a macOS Shortcut by name", icon: "code") { [weak self] in
                self?.commandBar.show(newTab: true, text: "Run Shortcut ", selectAll: false)
            },
            .init(title: "Toggle Sidebar", subtitle: "", icon: "sidebar-left") { [weak self] in self?.perform("toggle-sidebar") },
            .init(title: "Show Log", subtitle: Log.url.lastPathComponent, icon: "log") { NSWorkspace.shared.open(Log.url) },
            .init(title: "Search History", subtitle: "Pages you visited", icon: "clock") { [weak self] in
                self?.commandBar.show(newTab: true, text: "history: ", selectAll: false)
            },
            .init(title: "Search Archive", subtitle: "Closed and archived tabs", icon: "archive") { [weak self] in
                self?.commandBar.show(newTab: true, text: "archive: ", selectAll: false)
            },
            .init(title: "Reopen Closed Window", subtitle: "\(closedWindows.count) closed", icon: "reload") { [weak self] in
                self?.reopenClosedWindow()
            },
            .init(title: "Clear History", subtitle: "\(history.entries.count) page(s)", icon: "trash") { [weak self] in
                self?.closedTabs.removeAll()
                self?.closedWindows.removeAll()
                self?.scheduleSave()
                let cleared = self?.history.clear() == true
                self?.pageIndexGeneration = UUID()
                let indexCleared = self?.pageIndex.clear() == true
                self?.showNotice(cleared && indexCleared ? "History cleared" : "Could not clear history on disk")
            },
            .init(title: "Clear Archive", subtitle: "\(archive.tabs.count) tab(s)", icon: "trash") { [weak self] in
                self?.closedTabs.removeAll()
                self?.scheduleSave()
                self?.showNotice(self?.archive.clear() == true ? "Archive cleared" : "Could not clear archive on disk")
            },
            .init(title: config.bool("content-blocking") ? "Turn Content Blocking Off" : "Turn Content Blocking On",
                  subtitle: "Until the config is reloaded", icon: "shield") { [weak self] in
                guard let self else { return }
                let on = !self.config.bool("content-blocking")
                ConfigManager.shared.overrideForSession("content-blocking", on ? "true" : "false")
                self.showNotice(on ? "Content blocking on (reload pages to apply)" : "Content blocking off (reload pages to apply)")
            },
            .init(title: "Reset Site Permissions", subtitle: "Camera, microphone, location and notifications", icon: "shield") { [weak self] in
                self?.resetSitePermissions()
            },
            .init(title: "New Folder", subtitle: "In the pinned section", icon: "folder-plus") { [weak self] in
                guard let self else { return }
                self.newFolder(in: self.activeSpace)
            },
        ]
        if let d = lastDownload {
            out.append(.init(title: "Show Last Download in Finder", subtitle: d.lastPathComponent, icon: "download") {
                if FileManager.default.fileExists(atPath: d.path) { NSWorkspace.shared.activateFileViewerSelecting([d]) }
                else { NSWorkspace.shared.open(d.deletingLastPathComponent()) }
            })
        }
        out.append(.init(title: "Downloads", subtitle: "View transfers", icon: "download") { [weak self] in self?.downloads.show() })
        out.append(.init(title: "Open Downloads Folder", subtitle: "", icon: "download") { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.open(self.config.path("downloads-folder") ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0])
        })
        if let t = activeTab {
            if !activeSpace.isPrivate {
                out.append(.init(title: t.pinned ? "Unpin Tab" : "Pin Tab", subtitle: "", icon: "pin") { [weak self] in self?.togglePin(t) })
            }
            out.append(.init(title: "Copy URL", subtitle: "", icon: "link") { [weak self] in self?.perform("copy-url") })
            out.append(.init(title: "Full-Page Screenshot", subtitle: "Save PNG to Downloads · ⌥ to copy", icon: "download") { [weak self] in self?.perform("full-page-screenshot") })
            out.append(.init(title: "Print", subtitle: "", icon: "document") { [weak self] in self?.perform("print") })
            out.append(.init(title: "View Source", subtitle: "", icon: "document") { [weak self] in self?.perform("view-source") })
            out.append(.init(title: "Web Inspector", subtitle: "", icon: "settings") { [weak self] in self?.perform("web-inspector") })
            out.append(.init(title: "Close Tab", subtitle: "", icon: "close") { [weak self] in self?.close(t) })
        }
        out += qualityOfLifeCommands()
        out.append(.init(title: syncFolder == nil ? "Sync with iCloud Drive" : "Sync Pinned Tabs Now",
                         subtitle: syncFolder == nil ? "Pinned tabs and config across your Macs" : "Check iCloud Drive for changes from your other Macs",
                         icon: "reload") { [weak self] in
            guard let self else { return }
            if self.syncFolder == nil { self.setUpICloudSync() } else { self.importPinnedFromSync(); self.exportPinnedForSync() }
        })
        out += siteTweakCommands()
        out += pageWatchCommands()
        for (i, s) in spaces.enumerated() where i != activeSpaceIndex && !activeSpace.isPrivate {
            out.append(.init(title: "Switch to \(s.spec.name)", subtitle: "", icon: SpaceIcon.isIcon(s.spec.icon) ? s.spec.icon : "spaces") { [weak self] in self?.switchSpace(to: i) })
        }
        return out
    }

    // MARK: Navigation

    /// Turns typed text into a URL, or a search URL. Returns (url, isSearch).
    func resolveInput(_ text: String) -> (URL?, Bool) {
        let r = InputResolver.resolve(text, engines: config.all("search-engine"), siteNames: config.bool("search-site-names"))
        return (r.url, r.isSearch)
    }

    /// The site typed text will search or open by name ("YouTube" for "youtube lofi"), for the command bar.
    func searchSite(_ text: String) -> (title: String, query: String)? {
        InputResolver.siteSearch(text, engines: config.all("search-engine"), siteNames: config.bool("search-site-names"))
            .map { ($0.title, $0.query) }
    }

    func navigate(_ text: String, newTab: Bool) {
        guard let url = resolveInput(text).0 else { showNotice("Can't open \(text)"); return }
        if newTab || activeTab == nil { openTab(url: url) }
        else if let t = activeTab {
            t.url = url
            if let w = t.webView { w.open(url) } else { select(t) }
        }
    }

    func find(_ q: String) { find(q, backwards: false) }

    @discardableResult
    func openTab(url: URL?, in space: Space? = nil, webView: WKWebView? = nil, select sel: Bool = true) -> Tab {
        let sp = space ?? (activeSpace.isPrivate ? nil : siteRuleSpace(for: url)) ?? activeSpace
        if sel && commandBar.isOpen { commandBar.hide() }
        let tab = Tab(url: url)
        applySiteRuleDefaults(to: tab, url: url)
        sp.today.append(tab)
        if let webView { attach(webView, to: tab) }
        if sel {
            if sp !== activeSpace, let i = spaces.firstIndex(where: { $0 === sp }) { switchSpace(to: i) }
            select(tab)
        } else { rebuildSidebars() }
        if PrivateBrowsing.savesSession(isPrivate: sp.isPrivate) { scheduleSave() }
        return tab
    }

    /// Selects a tab in a window (the current one by default) and brings its page there.
    /// A tab from a normal Space opened from a Private window (or the reverse) goes to a window
    /// of its own kind: a Private window never shows a saved tab, and vice versa.
    func select(_ tab: Tab, in w: BrowserWindow? = nil) {
        guard let sp = spaceOf(tab) else { return }
        let w = w ?? current!
        if w.isPrivate && !sp.isPrivate {
            guard let regular = windows.first(where: { !$0.isPrivate }) else { return }
            regular.window.makeKeyAndOrderFront(nil)
            if let i = spaces.firstIndex(where: { $0 === sp }), regular.spaceIndex != i { regular.switchSpace(to: i) }
            select(tab, in: regular)
            return
        }
        if sp.isPrivate && w.privateSpace !== sp {
            guard let priv = windows.first(where: { $0.privateSpace === sp }) else { return }
            priv.window.makeKeyAndOrderFront(nil)
            select(tab, in: priv)
            return
        }
        w.setSelected(tab.id, in: sp)
        sp.activeTabID = tab.id
        tab.lastActive = Date()
        ensureLoaded(tab, in: sp)
        if sp === w.activeSpace {
            closePeek(in: w)
            w.showActiveTab(steal: true)
        }
        rebuildSidebars()
        if PrivateBrowsing.savesSession(isPrivate: sp.isPrivate) { scheduleSave() }
    }

    /// Every path that puts a tab on screen comes here: loads a discarded page and thaws a frozen one
    /// (a Space switch shows its selected tab without going through select).
    func ensureLoaded(_ tab: Tab, in space: Space) {
        if tab.webView == nil { load(tab, in: space) }
        if enforceFocusHours(tab) { return }
        if tab.frozen { thaw(tab) }
    }

    func switchSpace(to i: Int, in w: BrowserWindow? = nil) {
        (w ?? current).switchSpace(to: i)
        scheduleSave()
    }

    /// Every window (and the Space's own last selection) that had `tab` selected in `sp` selects `next`.
    private func replaceSelection(of tab: Tab, in sp: Space, with next: UUID?) {
        if sp.activeTabID == tab.id { sp.activeTabID = next }
        for w in windows where w.selectedID(in: sp) == tab.id { w.setSelected(next, in: sp) }
    }

    /// The tab to show after closing `tab`. `order` is the sidebar from top to bottom.
    /// recent: the tab used before it (so ⌘T then ⌘W goes back where you were).
    /// below / above: its neighbor in the sidebar, the other side at the end of the list.
    static func tabAfterClosing(_ tab: Tab, order: [Tab], mode: String) -> Tab? {
        let rest = order.filter { $0 !== tab }
        guard !rest.isEmpty else { return nil }
        if mode == "recent" { return rest.max { $0.lastActive < $1.lastActive } }
        let idx = order.firstIndex { $0 === tab } ?? 0
        if mode == "above" { return rest[max(0, min(idx - 1, rest.count - 1))] }
        return rest[min(idx, rest.count - 1)]
    }

    /// `remember: false` keeps the tab out of reopen-closed-tab history (download-only tabs).
    func close(_ tab: Tab, remember: Bool = true) {
        if remember && !tab.dirtyFrames.isEmpty {
            let parent = tab.webView?.window ?? window
            guard parent.attachedSheet == nil else { return }
            let alert = NSAlert()
            alert.messageText = "Close this tab?"
            alert.informativeText = "Text entered on “\(tab.displayTitle)” may be lost."
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Close Tab")
            let page = tab.webView
            alert.beginSheetModal(for: parent) { [weak self] response in
                guard response == .alertSecondButtonReturn, tab.webView === page else { return }
                self?.finishClose(tab, remember: true)
            }
            return
        }
        finishClose(tab, remember: remember)
    }

    func finishClearingToday(_ tabs: [Tab], in space: Space) {
        // Refresh once so intermediate selections don't load tabs about to close.
        for tab in tabs { finishClose(tab, remember: true, refresh: false) }
        refreshWindows(showing: space)
        if PrivateBrowsing.savesSession(isPrivate: space.isPrivate) { scheduleSave() }
    }

    private func finishClose(_ tab: Tab, remember: Bool, refresh: Bool = true) {
        guard let sp = spaceOf(tab) else { return }
        let mode = config.string("close-tab-selects")
        let next = Self.tabAfterClosing(tab, order: sp.pinned + sp.today.reversed(), mode: mode)
        let keeps = PrivateBrowsing.archivesClosedTab(isPrivate: sp.isPrivate)
        if tab.pinned {
            // Closing a pinned tab unloads it and sends it back to its pinned URL (Arc behavior).
            replaceSelection(of: tab, in: sp, with: next?.id)
            unload(tab)
            tab.url = tab.pinnedURL ?? tab.url
        } else {
            let keep = config.int("closed-tab-history")
            if remember, keeps, let u = tab.url {
                let st = config.bool("tab-discard-keep-history") ? (tab.webView?.interactionState ?? tab.savedInteraction?.state) : nil
                if keep > 0 { closedTabs.append((u, sp.spec.name, tab.title, st)) }
                archive.add(url: u, title: tab.title, space: sp.spec.name, auto: false)
            }
            if closedTabs.count > keep { closedTabs.removeFirst(closedTabs.count - keep) }
            sp.today.removeAll { $0 === tab }
            destroy(tab)
            replaceSelection(of: tab, in: sp, with: next?.id)
        }
        guard refresh else { return }
        refreshWindows(showing: sp)
        if PrivateBrowsing.savesSession(isPrivate: sp.isPrivate) { scheduleSave() }
    }

    /// Reopens an archived tab in the Space it was closed in (the current one if that Space is gone).
    func reopen(_ a: ArchivedTab) {
        guard let u = URL(string: a.url) else { return }
        archive.remove(a)
        closedTabs.removeAll { $0.url == u && $0.space == a.space }
        let sp = spaces.first { $0.spec.name == a.space } ?? activeSpace
        let t = openTab(url: u, in: sp)
        if t.title.isEmpty { t.title = a.title }
    }

    /// Selects the first tab showing `url`, or opens a new one (measurement runs).
    func selectOrOpen(url: URL) {
        if let t = spaces.flatMap(\.allTabs).first(where: { $0.url == url }) { select(t) } else { openTab(url: url) }
    }

    /// Closes every unpinned tab in every Space (measurement runs).
    func closeAllUnpinnedTabs() {
        for s in allSpaces { for t in s.today { close(t) } }
    }

    func togglePin(_ tab: Tab) {
        guard let sp = spaceOf(tab), !sp.isPrivate else { return }
        sp.move(tab.id, to: tab.pinned ? .today(index: 0) : .pinned(folder: nil, index: sp.root.items.count))
        rebuildSidebars()
        scheduleSave()
    }

    // MARK: Sidebar editing (drag and drop, folders)

    /// Moves a tab or folder to a place in `space`. A tab from another Space changes Spaces first.
    /// Private tabs stay in their Private window, and normal tabs never move into one.
    func moveItem(_ id: UUID, to place: DropPlace, in space: Space) {
        if !space.allTabs.contains(where: { $0.id == id }) && space.root.folder(id) == nil {
            guard !space.isPrivate, let from = allSpaces.first(where: { $0.allTabs.contains { $0.id == id } }), !from.isPrivate,
                  let tab = from.allTabs.first(where: { $0.id == id }), let i = spaces.firstIndex(where: { $0 === space }) else { return }
            move(tab, toSpace: i)
        }
        guard space.move(id, to: place) else { return }
        rebuildSidebars()
        if PrivateBrowsing.savesSession(isPrivate: space.isPrivate) { scheduleSave() }
    }

    /// Opens a link dropped on the sidebar where it was dropped.
    func openTab(url: URL, at place: DropPlace, in space: Space) {
        let t = Tab(url: url)
        space.insert(t, at: place)
        if space === activeSpace { select(t) } else { rebuildSidebars(); scheduleSave() }
    }

    /// Makes a folder and starts renaming it. With `holding`, the tab moves into it (and is pinned).
    @discardableResult
    func newFolder(in space: Space, parent: UUID? = nil, holding tab: UUID? = nil) -> Folder {
        let level = tab.flatMap { space.root.parent(of: $0)?.folder.id } ?? parent
        let f = space.newFolder(named: space.unusedFolderName(in: level), in: parent, holding: tab)
        if space !== activeSpace, let i = spaces.firstIndex(where: { $0 === space }) { switchSpace(to: i) }
        if config.bool("sidebar-auto-hide") && !current.sidebarShown { current.setSidebar(shown: true) }
        rebuildSidebars()
        sidebar.beginRename(f)
        if PrivateBrowsing.savesSession(isPrivate: space.isPrivate) { scheduleSave() }
        return f
    }

    func renameFolder(_ f: Folder, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        f.name = n
        rebuildSidebars()
        scheduleSave()
    }

    func toggleFolder(_ f: Folder) {
        f.collapsed.toggle()
        rebuildSidebars()
        scheduleSave()
    }

    /// Deletes a folder; its tabs and folders take its place.
    func deleteFolder(_ f: Folder, in space: Space) {
        space.removeFolderKeepingItems(f.id)
        rebuildSidebars()
        scheduleSave()
    }

    /// Deletes a folder with everything in it, after asking. Its tabs go to the archive, so
    /// Search Archive can bring any of them back.
    func deleteFolderAndTabs(_ f: Folder, in space: Space) {
        let tabs = f.tabs
        guard !tabs.isEmpty else { deleteFolder(f, in: space); return }
        guard window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Delete “\(f.name)” and its \(tabs.count) tab\(tabs.count == 1 ? "" : "s")?"
        var info = "The tabs are closed and kept in the archive (History → Search Archive)."
        if tabs.contains(where: { !$0.dirtyFrames.isEmpty }) { info += " Text you entered on some of these pages will be lost." }
        alert.informativeText = info
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, space.root.folder(f.id) != nil else { return }
            let gone = Set(f.tabs.map(\.id))
            for t in f.tabs {
                if let u = t.pinnedURL ?? t.url { self.archive.add(url: u, title: t.title, space: space.spec.name, auto: false) }
            }
            _ = space.detach(f.id)
            let next = (space.pinned + space.today.reversed()).first { !gone.contains($0.id) }?.id
            for t in tabs {
                self.replaceSelection(of: t, in: space, with: next)
                self.destroy(t)
            }
            self.rebuildSidebars()
            self.refreshWindows(showing: space)
            self.scheduleSave()
        }
    }

    func move(_ tab: Tab, toSpace i: Int) {
        guard spaces.indices.contains(i), let from = spaceOf(tab), !from.isPrivate, !spaces[i].isPrivate else { return }
        from.detach(tab.id)
        replaceSelection(of: tab, in: from, with: (from.pinned + from.today).last?.id)
        // The page belongs to the old Space's cookie jar, so it reloads in the new one (without the
        // history saved at discard, which belongs to the old jar too).
        destroy(tab)
        tab.scroll = .init()
        tab.savedInteraction = nil
        spaces[i].insert(tab, at: tab.pinned ? .pinned(folder: nil, index: spaces[i].root.items.count) : .today(index: 0))
        refreshWindows()
        scheduleSave()
    }

    // MARK: Web views

    private var dataStores: [UUID: WKWebsiteDataStore] = [:]

    private func dataStore(for space: Space) -> WKWebsiteDataStore {
        // A Private window's pages share one in-memory store: no cookies, cache or storage outlive it.
        if let store = space.nonPersistentStore { return store }
        guard let id = separateCookies ? space.storeID : SpaceSpec.sharedStoreID else { return .default() }
        // One instance per identifier, so tabs of a Space share one in-memory session.
        if let s = dataStores[id] { return s }
        let s = WKWebsiteDataStore(forIdentifier: id)
        dataStores[id] = s
        return s
    }

    /// The configuration of every page ArcLite makes (tabs and Peek), so a Peek kept as a tab has
    /// the same media and unsent-input tracking as any other tab.
    func makeConfiguration(for space: Space) -> WKWebViewConfiguration {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = dataStore(for: space)
        // Safari's protections, set explicitly so they never depend on a default: warnings for known
        // phishing and malware sites, and HTTPS for hosts known to support it.
        cfg.preferences.isFraudulentWebsiteWarningEnabled = true
        cfg.upgradeKnownHostsToHTTPS = true
        if #available(macOS 15.2, *), config.bool("https-first") {
            cfg.defaultWebpagePreferences.preferredHTTPSNavigationPolicy = .automaticFallbackToHTTP
        }
        configurePageTools(cfg)
        installSiteTweaks(cfg)
        installSiteRulesDarkFilter(cfg)
        installLinkHints(cfg)
        installRemoteFrames(cfg)
        // Without this the user agent has no "Version/… Safari/…" part and sites like Gmail call the
        // browser unsupported. ArcLite runs the system's WebKit, the same engine as the installed Safari.
        cfg.applicationNameForUserAgent = Self.safariUserAgentSuffix
        // Pages may open windows only in response to a click, like Safari's popup blocking.
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
        userCSS.install(into: cfg.userContentController)
        for l in contentBlocker.lists { cfg.userContentController.add(l) }
        MediaTracker.install(on: cfg, handler: self)
        let controller = cfg.userContentController
        controller.addUserScript(TabLifecycle.Scroll.script)
        controller.add(WeakScriptHandler(self), contentWorld: .defaultClient, name: TabLifecycle.Scroll.handler)
        return cfg
    }

    private func load(_ tab: Tab, in space: Space) {
        let w = WKWebView(frame: current.content.bounds, configuration: makeConfiguration(for: space))
        attach(w, to: tab)
        // At launch, wait (briefly) for last launch's filter lists so restored pages load filtered.
        contentBlocker.whenReady { [weak self, weak w, weak tab] in
            guard let self, let w, let tab, tab.webView === w else { return }
            guard !self.enforceFocusHours(tab) else { return }
            if !self.restoreInteraction(tab, into: w), let u = tab.url { w.open(u) }
        }
    }

    private func attach(_ w: WKWebView, to tab: Tab) {
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        w.isInspectable = config.bool("developer-extras")
        let ua = config.string("user-agent")
        if !ua.isEmpty { w.customUserAgent = ua }
        setTransparent(w, config.bool("webview-transparent"))
        tab.webView = w
        if tab.muted { Self.applyMute(true, to: w) }
        tab.frozen = false
        tab.loadedAt = Date()
        tab.playingFrames = []
        tab.mediaFrames = [:]
        tab.playingSince = nil
        tab.dirtyFrames = []
        tab.observations = [
            w.observe(\.title, options: [.new]) { [weak self, weak tab] w, _ in
                guard let tab, let t = w.title, !t.isEmpty else { return }
                tab.title = t
                if let self, let sp = self.spaceOf(tab), PrivateBrowsing.recordsHistory(isPrivate: sp.isPrivate), let u = tab.url {
                    self.history.updateTitle(url: u, space: sp.spec.name, title: t)
                }
                self?.tabChanged(tab)
            },
            w.observe(\.url, options: [.new]) { [weak self, weak tab] w, _ in
                guard let tab, let u = w.url else { return }
                // A web view torn down or reset mid-load reports about:blank; keep the real address.
                if u.absoluteString == "about:blank", let old = tab.url, old.absoluteString != "about:blank" { return }
                tab.url = u
                tab.showingFocusBlock = false
                self?.checkFocusAfterURLChange(tab, view: w)
                self?.tabChanged(tab)
            },
            w.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in self?.sidebar.updateAddress() },
        ]
    }

    private func setTransparent(_ w: WKWebView, _ on: Bool) {
        w.setValue(!on, forKey: "drawsBackground")
        w.underPageBackgroundColor = on ? .clear : nil
    }

    private func tabChanged(_ tab: Tab) {
        for w in windows where w.activeTab === tab { w.window.title = tab.displayTitle }
        updateMediaKeys()
        rebuildSidebars()
        if let sp = spaceOf(tab), PrivateBrowsing.savesSession(isPrivate: sp.isPrivate) { scheduleSave() }
    }

    func tab(for w: WKWebView) -> (Tab, Space)? {
        for s in allSpaces { if let t = s.allTabs.first(where: { $0.webView === w }) { return (t, s) } }
        return nil
    }

    func destroy(_ tab: Tab) {
        tab.observations = []
        if let w = tab.webView { releaseContentController(of: w) }
        if let w = tab.webView { popupOpeners[ObjectIdentifier(w)] = nil }
        tab.webView?.stopLoading()
        tab.webView?.removeFromSuperview()
        LeakWatch.watch(tab.webView, what: "web view of closed tab \(tab.url?.host ?? "?")")
        tab.webView = nil
        tab.showingFocusBlock = false
        tab.frozen = false
        tab.loadedAt = nil
        tab.playingFrames = []
        tab.mediaFrames = [:]
        tab.playingSince = nil
        tab.dirtyFrames = []
        clearMedia(for: tab)
    }

    /// A popup shares its opener's controller, so only the last web view using it detaches it.
    private func releaseContentController(of w: WKWebView) {
        let ucc = w.configuration.userContentController
        let others = allSpaces.flatMap(\.allTabs).compactMap(\.webView) + windows.compactMap { $0.peek?.webView }
            + popupWindows.values.compactMap { $0.window.contentView as? WKWebView }
        if !others.contains(where: { $0 !== w && $0.configuration.userContentController === ucc }) {
            MediaTracker.uninstall(from: ucc)
        }
    }

    // MARK: Freezing and discarding (RAM)
    // Decisions live in TabLifecycle (pure, unit tested); this section gathers state and applies them.

    private var sleptAt: Date?
    private var sleepObservers: [NSObjectProtocol] = []

    private func watchSleep() {
        let nc = NSWorkspace.shared.notificationCenter
        sleepObservers = [
            nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.sleptAt = Date()
            },
            nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, let slept = self.sleptAt else { return }
                self.sleptAt = nil
                let woke = Date()
                for t in self.allSpaces.flatMap(\.allTabs) {
                    t.lastActive = TabLifecycle.excludingSleep(t.lastActive, sleptAt: slept, wokeAt: woke)
                    t.loadedAt = t.loadedAt.map { TabLifecycle.excludingSleep($0, sleptAt: slept, wokeAt: woke) }
                }
                Log.write("woke after \(Int(woke.timeIntervalSince(slept)))s asleep; tab timers paused for that time")
                // Dynamic wallpapers move on while the Mac sleeps.
                self.wallpaper.check()
            },
        ]
    }

    private func startLifecycleTimer() {
        if sleepObservers.isEmpty { watchSleep() }
        lifecycleTimer?.invalidate()
        let every = max(1, config.duration("tab-lifecycle-interval"))
        lifecycleTimer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in self?.lifecycleTick() }
        lifecycleTimer?.tolerance = every / 5
        if memoryPressure == nil {
            let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
            src.setEventHandler { [weak self, weak src] in
                guard let self, let ev = src?.data, self.config.bool("tab-discard-on-memory-pressure") else { return }
                self.relieveMemoryPressure(ev.contains(.critical) ? .critical : .warning)
            }
            src.resume()
            memoryPressure = src
        }
    }

    /// Every tab in every Space with what the lifecycle needs to know about it.
    private func lifecycleSnapshot() -> [(TabLifecycle.TabInfo, Tab, Space)] {
        allSpaces.flatMap { s in
            s.allTabs.map { t in
                let w = t.webView
                let capturing = w.map { $0.cameraCaptureState != .none || $0.microphoneCaptureState != .none } ?? false
                let info = TabLifecycle.TabInfo(
                    id: t.id, lastActive: t.lastActive, loadedAt: t.loadedAt, pinned: t.pinned, loaded: w != nil,
                    frozen: t.frozen, host: t.url?.host, isActive: self.windows.contains { $0.activeTab === t },
                    isSpaceSelection: t.id == s.activeTabID || self.windows.contains { $0.selectedID(in: s) == t.id }, playingMedia: w == nil ? false : !t.playingFrames.isEmpty,
                    capturing: capturing, unsavedInput: w != nil && !t.dirtyFrames.isEmpty)
                return (info, t, s)
            }
        }
    }

    private func lifecycleTick() {
        enforceFocusHoursForLoadedTabs()
        let snap = lifecycleSnapshot()
        let byID = Dictionary(snap.map { ($0.0.id, ($0.1, $0.2)) }, uniquingKeysWith: { a, _ in a })
        var changed = false
        let onBattery = PowerSource.isOnBattery
        for (id, action) in TabLifecycle.decide(snap.map(\.0), now: Date(), policy: .init(config: config), onBattery: onBattery) {
            guard let (t, s) = byID[id] else { continue }
            switch action {
            case .archive:
                // Only a tab the archive kept is closed; with the archive off (or a page it can't keep)
                // the tab stays, so it is never lost. An empty tab has nothing to keep.
                let empty = t.url == nil || t.url?.absoluteString == "about:blank"
                guard empty || t.url.map({ archive.add(url: $0, title: t.title, space: s.spec.name, auto: true) }) == true else { continue }
                s.today.removeAll { $0 === t }; destroy(t); changed = true
            case .discard: unload(t); changed = true
            case .freeze: freezeTab(t)
            case .none: break
            }
        }
        if enforceMemoryBudget() { changed = true }
        if changed { rebuildSidebars(); scheduleSave() }
    }

    /// Unloads least recently used background tabs until total memory (app + unique WebContent processes)
    /// is back under the configured budget. Takes a fresh snapshot so tabs just archived/discarded aren't
    /// counted or selected again.
    private func enforceMemoryBudget() -> Bool {
        let policy = TabLifecycle.Policy(config: config)
        guard policy.memoryBudget > 0 else { return false }
        let snap = lifecycleSnapshot()
        var footprints: [pid_t: UInt64] = [:]
        var totalBytes = MemoryStats.appFootprint
        let infos: [TabLifecycle.TabInfo] = snap.map { info, t, _ in
            var copy = info
            if let w = t.webView, let pid = MemoryStats.webProcessID(of: w) {
                if let cached = footprints[pid] {
                    copy.bytes = cached
                } else if let bytes = MemoryStats.footprint(of: pid) {
                    footprints[pid] = bytes
                    totalBytes += bytes
                    copy.bytes = bytes
                }
            }
            return copy
        }
        let victims = Set(TabLifecycle.budgetVictims(infos, totalBytes: totalBytes, policy: policy))
        guard !victims.isEmpty else { return false }
        for (info, t, _) in snap where victims.contains(info.id) { unload(t) }
        Log.write("memory budget: unloaded \(victims.count) tab(s)")
        return true
    }

    private func relieveMemoryPressure(_ level: TabLifecycle.Pressure) {
        let snap = lifecycleSnapshot()
        let victims = Set(TabLifecycle.pressureVictims(snap.map(\.0), level: level, policy: .init(config: config)))
        guard !victims.isEmpty else { return }
        for (info, t, _) in snap where victims.contains(info.id) { unload(t) }
        Log.write("memory pressure (\(level)): discarded \(victims.count) tab(s)")
        rebuildSidebars()
    }

    private func freezeTab(_ t: Tab) {
        guard let w = t.webView else { return }
        // Hidden web views are already timer-throttled by WebKit; also stop media and pause animations.
        w.pauseAllMediaPlayback()
        w.setAllMediaPlaybackSuspended(true)
        // Only running animations are paused and remembered (in ArcLite's own script world, out of the
        // page's sight), so thawing never starts one the page had paused itself.
        w.evaluateJavaScript("""
            if (document.getAnimations) { window.__arclitePaused = document.getAnimations().filter(a => a.playState === 'running');
            window.__arclitePaused.forEach(a => a.pause()); } 0
            """, in: nil, in: .defaultClient) { _ in }
        t.frozen = true
    }

    func thaw(_ t: Tab) {
        t.webView?.setAllMediaPlaybackSuspended(false)
        t.webView?.evaluateJavaScript("(window.__arclitePaused || []).forEach(a => a.play()); window.__arclitePaused = null; 0",
                                      in: nil, in: .defaultClient) { _ in }
        t.frozen = false
    }

    /// Drops the web view (and its WebContent process share) but keeps history and scroll position.
    private func unload(_ t: Tab) {
        guard let view = t.webView else { return }
        let keep = config.bool("tab-discard-keep-history")
        t.scroll.unload(url: keep ? view.url : nil)
        if keep, !t.showingFocusBlock, let st = view.interactionState {
            t.savedInteraction = (st, t.url)
        }
        destroy(t)
    }

    /// Restores history saved at discard. Returns false if there is none for the tab's current URL.
    private func restoreInteraction(_ t: Tab, into w: WKWebView) -> Bool {
        defer { t.savedInteraction = nil }
        guard config.bool("tab-discard-keep-history"), let saved = t.savedInteraction, saved.url == t.url else { return false }
        w.interactionState = saved.state
        return true
    }

    func discard(_ t: Tab) {
        unload(t)
        let showing = windows.filter { $0.activeTab === t }
        for w in showing { w.setSelected(nil, in: w.activeSpace); w.showActiveTab() }
        if showing.isEmpty { rebuildSidebars() }
    }

    // MARK: Peek

    /// Peek for a link: shift-click always (unless peek = off); with peek = pinned, also a clicked link
    /// from a pinned tab to another site, like Arc.
    private func shouldPeek(_ a: WKNavigationAction, from tab: Tab) -> Bool {
        let mode = config.string("peek")
        guard mode != "off", a.buttonNumber != NavigationPolicy.middleButton, a.navigationType == .linkActivated, let u = a.request.url,
              ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return false }
        if a.modifierFlags.contains(.shift) && !a.modifierFlags.contains(.command) { return true }
        guard mode == "pinned", tab.pinned, a.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        return Self.site(u.host) != Self.site((tab.pinnedURL ?? tab.url)?.host)
    }

    /// The registrable part of a host ("mail.google.com" -> "google.com"); see NavigationPolicy.site.
    static func site(_ host: String?) -> String { NavigationPolicy.site(host) }

    /// Shows a Peek card in the current window, with a web view WebKit made (a popup) or a new one for `url`.
    func showPeek(_ given: WKWebView?, in space: Space, url: URL?) {
        let w = given ?? WKWebView(frame: .zero, configuration: makeConfiguration(for: space))
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        w.isInspectable = config.bool("developer-extras")
        let ua = config.string("user-agent")
        if !ua.isEmpty { w.customUserAgent = ua }
        peekSpaces[ObjectIdentifier(w)] = space
        let host = current.activeSpace === space ? current : windows.first { $0.activeSpace === space }
        (host ?? current).showPeek(w)
        if let url { w.open(url) }
    }

    /// Closes the Peek card of a window (the current one by default) and frees its page.
    func closePeek(in w: BrowserWindow? = nil) {
        guard let wv = (w ?? current).detachPeek() else { return }
        peekSpaces[ObjectIdentifier(wv)] = nil
        peekCrashReloads[ObjectIdentifier(wv)] = nil
        releaseContentController(of: wv)
        wv.stopLoading()
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
    }

    /// Keeps the Peek page as a new Today tab in its Space.
    @discardableResult
    func openPeekAsTab(in w: BrowserWindow? = nil) -> Tab? {
        guard let wv = (w ?? current).detachPeek() else { return nil }
        let sp = peekSpaces.removeValue(forKey: ObjectIdentifier(wv)) ?? activeSpace
        wv.removeFromSuperview()
        let t = openTab(url: wv.url, in: sp, webView: wv)
        if let title = wv.title, !title.isEmpty { t.title = title; rebuildSidebars() }
        return t
    }

    // MARK: Content blocking

    /// Puts the current compiled lists on every live web view (new ones get them in load).
    private func applyContentRules() {
        var done = Set<ObjectIdentifier>()
        let views = allSpaces.flatMap(\.allTabs).compactMap(\.webView) + windows.compactMap { $0.peek?.webView }
        for w in views {
            let ucc = w.configuration.userContentController
            guard done.insert(ObjectIdentifier(ucc)).inserted else { continue }
            ucc.removeAllContentRuleLists()
            for l in contentBlocker.lists { ucc.add(l) }
        }
    }

    // MARK: User CSS
    // The logic lives in UserCSS.swift; this section only connects it to the tabs.

    private lazy var userCSS: UserCSSInjector = {
        let u = UserCSSInjector()
        u.onChange = { [weak self] in
            guard let self else { return }
            for s in self.allSpaces { for t in s.allTabs { if let w = t.webView { self.userCSS.update(w) } } }
        }
        return u
    }()

    /// Re-reads user-css / site-css and (re)starts watching the files.
    private func startCSSWatch() {
        userCSS.configure(config, base: ConfigManager.configDirectory)
    }

    // MARK: Favicons

    /// Favicons are fetched outside WebKit, so this session must not carry state between Spaces:
    /// no cookies sent or stored, no credentials, no shared cache.
    private static let faviconSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    private func fetchFavicon(for tab: Tab) {
        guard config.bool("sidebar-show-favicons"), let w = tab.webView, let host = tab.url?.host,
              let sp = spaceOf(tab) else { return }
        // Per Space when Spaces have separate cookies, so one Space's history never shows in another.
        let key = separateCookies ? "\(sp.spec.name)|\(host)" : host
        if let img = faviconCache[key] { tab.favicon = img; return }
        w.evaluateJavaScript("(function(){var l=document.querySelector('link[rel~=\"icon\"]');return l?l.href:location.origin+'/favicon.ico'})()") { [weak self, weak tab] r, _ in
            // The page picks this URL: only fetch over the network (never file: or other local schemes).
            guard let s = r as? String, let u = URL(string: s), let scheme = u.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else { return }
            Self.faviconSession.dataTask(with: u) { d, _, _ in
                guard let d, d.count <= 1 << 20, let img = NSImage(data: d), img.isValid else { return }
                DispatchQueue.main.async {
                    self?.faviconCache[key] = img
                    tab?.favicon = img
                    self?.rebuildSidebars()
                }
            }.resume()
        }
    }

    // MARK: Session

    private func restoreSession() {
        for s in spaces { restoreTabs(into: s) }
        if !config.bool("tab-lazy-restore") {
            for s in spaces { for t in s.allTabs { load(t, in: s) } }
        }
    }

    /// Fills a Space with its saved pinned (and, with restore-session, Today) tabs.
    private func restoreTabs(into s: Space) {
        guard let saved = state.spaces[s.spec.name] else { return }
        s.arcSpaceID = saved.arcSpaceID
        s.importedToday = saved.importedToday ?? []
        var usedIDs = Set<UUID>()
        func make(_ st: SavedState.SavedTab, pinned: Bool) -> Tab? {
            guard let u = URL(string: st.url) else { return nil }
            let id = st.tabID.flatMap { usedIDs.insert($0).inserted ? $0 : nil } ?? UUID()
            let t = Tab(url: u, title: st.title, pinned: pinned, lastActive: st.lastActive ?? Date(), id: id)
            if pinned { t.pinnedURL = st.pinnedURL.flatMap(URL.init(string:)) ?? u }
            t.arcID = st.arcID
            t.customTitle = st.customTitle
            return t
        }
        s.root.items = []
        // A damaged tree (a node that is neither tab nor folder, or tabs missing) falls back to the
        // flat list saved beside it, so it never replaces pins that are still there.
        if let tree = saved.usableTree {
            SavedState.restoreTree(tree, into: s.root) { make($0, pinned: true) }
        } else {
            SavedState.restoreFlat(saved.pinned, into: s.root) { make($0, pinned: true) }
        }
        if config.bool("restore-session") { s.today = saved.today.compactMap { make($0, pinned: false) } }
        if let i = saved.activeIndex, s.allTabs.indices.contains(i) { s.activeTabID = s.allTabs[i].id }
    }

    /// Saves 1 s after the last change, but no later than 5 s after the first unsaved one, so a page
    /// that keeps changing its title can't hold off the save forever.
    func scheduleSave() {
        let now = Date()
        let since = savePendingSince ?? now
        savePendingSince = since
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        let delay = max(0, min(1, 5 - now.timeIntervalSince(since)))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    /// Returns false if the session could not be written (the user is told once per failure streak).
    @discardableResult
    func saveNow() -> Bool {
        saveWork?.cancel()
        saveWork = nil
        savePendingSince = nil
        for s in spaces {
            func st(_ t: Tab) -> SavedState.SavedTab {
                // The folder path is only for older builds reading the flat list.
                let path = s.depth(of: t.id) > 0 ? s.root.parent(of: t.id).map { s.path(of: $0.folder) } : nil
                return .init(url: t.url?.absoluteString ?? "about:blank", title: t.title, pinnedURL: t.pinnedURL?.absoluteString,
                             lastActive: t.lastActive, folder: path?.replacingOccurrences(of: " › ", with: " / "), arcID: t.arcID, tabID: t.id, customTitle: t.customTitle)
            }
            state.spaces[s.spec.name] = .init(pinned: s.pinned.map(st), today: s.today.map(st),
                                              activeIndex: s.allTabs.firstIndex { $0.id == s.activeTabID },
                                              pinnedTree: SavedState.savedTree(s.root, saveTab: st))
            state.spaces[s.spec.name]?.arcSpaceID = s.arcSpaceID
            state.spaces[s.spec.name]?.importedToday = s.importedToday.isEmpty ? nil : s.importedToday
        }
        let activeRegular = current.isPrivate ? (windows.first(where: { !$0.isPrivate }) ?? current!) : current!
        state.activeSpace = activeRegular.activeSpace.spec.name
        state.spaceOrder = spaces.map(\.spec.name)
        // Private windows and their tabs are never written to the saved session.
        state.windows = windows.filter { PrivateBrowsing.savesSession(isPrivate: $0.isPrivate) }.map(savedWindow)
        // Keep WebKit interaction snapshots in memory only. They can contain form data.
        state.recentlyClosed = config.bool("history") ? ClosedStacks(tabs: closedTabs.map {
            .init(url: $0.url.absoluteString, space: $0.space, title: $0.title)
        }, windows: closedWindows).bounded(maxTabs: config.int("closed-tab-history")) : nil
        let ok = state.save()
        if !ok && !state.saveBlocked && !saveFailed { showNotice("Could not save the session; recent tab changes may be lost (see log)") }
        saveFailed = !ok && !state.saveBlocked
        if ok { exportPinnedForSync() }
        return ok
    }

    private func savedWindow(_ w: BrowserWindow) -> SavedState.SavedWindow {
        let s = w.activeSpace
        return .init(frame: NSStringFromRect(w.window.frame), space: s.spec.name,
                     selected: w.selectedID(in: s).flatMap { id in s.allTabs.firstIndex { $0.id == id } },
                     selectedID: w.selectedID(in: s))
    }

    /// Puts a window back as saved: frame (if it is still on a screen), Space and selected tab.
    private func apply(_ saved: SavedState.SavedWindow, to w: BrowserWindow) {
        let f = NSRectFromString(saved.frame)
        if f.width >= 300, f.height >= 200, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(f) }) {
            w.window.setFrame(f, display: false)
        }
        if let i = spaces.firstIndex(where: { $0.spec.name == saved.space }) {
            w.spaceIndex = i
            w.setSelected(saved.selection(in: spaces[i].allTabs.map(\.id)), in: spaces[i])
        }
    }

    /// The main window gets its saved frame; the other saved windows open again.
    private func restoreWindows() {
        guard let main = state.windows.first else { return }
        apply(main, to: current)
        for saved in state.windows.dropFirst() { _ = addWindow(saved) }
        if let first = windows.first { current = first }
    }

    @discardableResult
    private func addWindow(_ saved: SavedState.SavedWindow) -> BrowserWindow {
        let w = BrowserWindow(browser: self, autosave: false)
        w.window.delegate = self
        w.window.center()
        windows.append(w)
        apply(saved, to: w)
        w.applyTheme(theme)
        Glass.setWindowBlur(w.window, radius: config.int("window-glass-blur"))
        w.showActiveTab()
        w.window.orderFront(nil)
        return w
    }

    func reopenClosedWindow() {
        guard let saved = closedWindows.popLast() else { showNotice("No closed windows to reopen"); return }
        let w = addWindow(saved)
        current = w
        w.window.makeKeyAndOrderFront(nil)
        scheduleSave()
    }

    // MARK: Arc import

    private var importingArc = false

    struct ArcImportExtras {
        var secrets: ArcSecrets?
        var logins: (added: Int, skipped: Int)?
        var addresses: Int?
        var bookmarks = 0
    }

    private func importArc() {
        guard !importingArc, let path = config.path("arc-import-path") else { return }
        guard !state.saveBlocked else { showNotice("Import unavailable until the session can be saved"); return }
        importingArc = true
        ArcImportOptions.present(on: window, historyAvailable: history.recording && history.maxEntries > 0 && !history.saveBlocked) { [weak self] options in
            guard let self else { return }
            guard let options else { self.importingArc = false; return }
            self.showNotice("Reading Arc data…")
            let limit = self.history.maxEntries
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result {
                    var spaces = try ArcImport.read(path, pinned: options.pinned, favorites: options.favorites)
                    let bookmarks = options.bookmarks ? ArcBookmarks.add(to: &spaces, sidebar: path) : 0
                    let history = options.history ? ArcHistory.read(sidebar: path, spaces: spaces, limit: limit) : nil
                    let wanted = options.secrets
                    var secrets: ArcSecrets?
                    var logins: (added: Int, skipped: Int)?
                    var addresses: Int?
                    if wanted.cookies || wanted.passwords || wanted.addresses {
                        let read = ArcSecrets.read(sidebar: path, profiles: Set(spaces.map { $0.profile ?? "default" }), options: wanted)
                        // Keychain writes need no main thread; doing them here keeps the window responsive.
                        if wanted.passwords, read.keyError == nil {
                            logins = ArcSecrets.saveLogins(read.profiles.values.flatMap(\.logins),
                                                           into: PasswordStore(config: ConfigManager.overridePath))
                        }
                        if wanted.addresses {
                            addresses = try? AutofillStore(config: ConfigManager.overridePath)
                                .merge(read.profiles.values.flatMap(\.addresses))
                        }
                        secrets = read
                    }
                    return (spaces, history, ArcImportExtras(secrets: secrets, logins: logins, addresses: addresses,
                                                             bookmarks: bookmarks))
                }
                DispatchQueue.main.async {
                    self.importingArc = false
                    do {
                        let (source, history, extras) = try result.get()
                        self.finishImport(source, today: options.today, visits: history, extras: extras)
                    } catch {
                        self.showNotice("Arc import failed: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    private func finishImport(_ source: [ArcImport.ImportedSpace], today: Bool, visits: ArcHistory?, extras: ArcImportExtras) {
        let imported = ArcImport.resolve(source, against: spaces)
        let newSpaces = ArcImport.newSpaces(imported, existing: Set(spaces.map(\.spec.name)))
        if !newSpaces.isEmpty {
            state.extraSpaces.append(contentsOf: newSpaces)
            syncSpaces()
        }
        var pins = 0, open = 0
        var pages: [HistoryEntry] = []
        var seen = Set<String>()
        var cookieStores = Set<ObjectIdentifier>()
        var cookiesSet = 0
        for sp in imported {
            guard let target = spaces.first(where: { $0.spec.name == sp.spec.name }) else { continue }
            // Each Space gets the sign-ins of the Arc profile it used; Spaces sharing a store get them once.
            if let cookies = extras.secrets?.profiles[sp.profile ?? "default"]?.cookies, !cookies.isEmpty {
                let store = dataStore(for: target)
                if cookieStores.insert(ObjectIdentifier(store)).inserted {
                    for c in cookies { store.httpCookieStore.setCookie(c) }
                    cookiesSet += cookies.count
                }
            }
            if !sp.arcID.isEmpty { target.arcSpaceID = sp.arcID }
            let index = ArcImport.MergeIndex(root: target.root, today: target.today)
            pins += ArcImport.merge(sp.pinned, into: target.root, index: index)
            // Arc's favourites (a top-level "Favorites" folder) also seed the Space's favorites grid.
            for node in sp.pinned {
                if case .folder(_, _, let arcID) = node, arcID?.hasPrefix("arclite.favorites.") == true {
                    FavoritesStore.shared.importArcFavorites(ArcImport.tabs(in: node), into: target.spec.name)
                }
            }
            if today {
                open += ArcImport.mergeToday(sp.today, into: target, index: index, imported: &target.importedToday).count
            }
            let key = sp.profile ?? "default"
            if seen.insert(key).inserted, let rows = visits?.profiles[key] {
                pages += rows.map { row in
                    var entry = row
                    entry.space = target.spec.name
                    return entry
                }
            }
        }
        applyTheme()
        var summary = "\(newSpaces.count) new Spaces, \(pins) pins, \(open) Today tabs"
        if extras.bookmarks > 0 { summary += " (with \(extras.bookmarks) bookmarks)" }
        if let visits {
            let count = history.mergeImported(pages)
            summary += ", \(count) history pages"
            if visits.failed > 0 { summary += " (\(visits.failed) profiles unreadable)" }
        }
        if let secrets = extras.secrets {
            if let e = secrets.keyError { summary += ". Sign-ins and passwords skipped: \(e)" }
            else {
                let st = secrets.cookieStats
                if st.kept + st.trackers + st.unused > 0 {
                    summary += ", \(cookiesSet) sign-in cookies (\(st.trackers) tracker and \(st.unused) unused-site cookies left out)"
                }
                if let l = extras.logins { summary += ", \(l.added) passwords" }
            }
            if let a = extras.addresses { summary += ", \(a) addresses" }
            Log.write("arc import: cookies kept=\(secrets.cookieStats.kept) trackers=\(secrets.cookieStats.trackers) unused=\(secrets.cookieStats.unused) expired=\(secrets.cookieStats.expired) partitioned=\(secrets.cookieStats.partitioned) unreadable=\(secrets.cookieStats.unreadable); logins added=\(extras.logins?.added ?? 0) skipped=\(extras.logins?.skipped ?? 0) undecryptable=\(secrets.loginFailures); addresses=\(extras.addresses ?? 0)")
        }
        if saveNow() { showNotice("Imported from Arc: \(summary)") }
        else { showNotice("Arc import could not be saved. New tabs may be lost at quit.") }
    }

    // MARK: NSWindowDelegate

    func windowDidChangeScreen(_ notification: Notification) { wallpaper.check() }
    func windowDidMove(_ notification: Notification) {
        guard let w = browserWindow(for: notification.object as? NSWindow), PrivateBrowsing.savesSession(isPrivate: w.isPrivate) else { return }
        scheduleSave()
    }
    func windowDidEndLiveResize(_ notification: Notification) {
        guard let w = browserWindow(for: notification.object as? NSWindow), PrivateBrowsing.savesSession(isPrivate: w.isPrivate) else { return }
        scheduleSave()
    }
    func windowDidEnterFullScreen(_ notification: Notification) { browserWindow(for: notification.object as? NSWindow)?.root.needsLayout = true }
    func windowDidExitFullScreen(_ notification: Notification) { browserWindow(for: notification.object as? NSWindow)?.root.needsLayout = true }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let w = browserWindow(for: notification.object as? NSWindow) else { return }
        current = w
        wallpaper.window = w.window
        Glass.setWindowBlur(w.window, radius: config.int("window-glass-blur"))
    }

    /// Closing a window keeps its tabs (they are shared). The last window stays around hidden, so
    /// the Dock icon brings it back as it was.
    func windowWillClose(_ notification: Notification) {
        if let panel = notification.object as? NSWindow, let view = panel.contentView as? WKWebView,
           popupWindows.removeValue(forKey: ObjectIdentifier(view)) != nil {
            releaseContentController(of: view)
            view.stopLoading()
            view.uiDelegate = nil
            view.navigationDelegate = nil
            panel.contentView = nil
            return
        }
        guard let w = browserWindow(for: notification.object as? NSWindow) else { return }
        // A Private window is torn down: its tabs and store are never kept, saved or reopened.
        if w.isPrivate { closePrivateWindow(w); return }
        // Keep the last regular window for Dock reopen even while browsing privately.
        guard windows.contains(where: { $0 !== w && !$0.isPrivate }) else { return }
        closePeek(in: w)
        if PrivateBrowsing.remembersClosedWindow(isPrivate: w.isPrivate) {
            closedWindows.append(savedWindow(w))
            if closedWindows.count > 10 { closedWindows.removeFirst() }
        }
        w.content.subviews.forEach { $0.removeFromSuperview() }
        w.window.delegate = nil
        windows.removeAll { $0 === w }
        scheduleSave()
        if current === w { current = windows.last }
        wallpaper.window = current.window
        // A page that was only on screen in the closed window goes to another window showing it.
        for o in windows { o.showActiveTab() }
    }
}

// MARK: - WebKit delegates

extension BrowserController: WKScriptMessageHandler {
    /// Media playing reports from MediaTracker's user script.
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        if handleLinkHintsMessage(m) { return }
        guard let w = m.webView, let (t, _) = tab(for: w) else { return }
        if m.name == TabLifecycle.Scroll.handler, m.frameInfo.isMainFrame { t.scroll.report(m.body) }
        guard m.name == MediaTracker.handlerName else { return }
        if let (frame, playing) = MediaTracker.parse(m.body) {
            mediaReport(tab: t, frame: frame, playing: playing, frameInfo: m.frameInfo)
        } else if let (frame, dirty) = MediaTracker.parseDirty(m.body) {
            if dirty { t.dirtyFrames.insert(frame) } else { t.dirtyFrames.remove(frame) }
        }
    }
}

extension BrowserController: WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // target=_blank and window.open: a new tab in the same Space. The web view must be built from
        // WebKit's configuration so window.opener and postMessage (OAuth/SSO popups) keep working.
        // An agent's page can't escape the blocklist by opening a new tab or popup.
        if remoteBlocksNavigation(webView, to: navigationAction.request.url) { return nil }
        var source = tab(for: webView)
        let parentSpace = source?.1 ?? popupWindows[ObjectIdentifier(webView)]?.space ?? peekSpaces[ObjectIdentifier(webView)] ?? activeSpace
        if config.bool("block-popup-ads"), !config.all("content-blocker-allow").contains(where: { NavigationPolicy.hostMatches(webView.url?.host, $0) }),
           NavigationPolicy.isAdPopup(linkClick: navigationAction.navigationType == .linkActivated,
                                      sized: windowFeatures.width != nil || windowFeatures.height != nil,
                                      fromMainFrame: navigationAction.sourceFrame.isMainFrame,
                                      openerHost: webView.url?.host, frameHost: navigationAction.sourceFrame.securityOrigin.host,
                                      targetHost: navigationAction.request.url?.host) {
            if webView.configuration.websiteDataStore.isPersistent {
                Log.write("blocked pop-up from \(webView.url?.host ?? "?") to \(navigationAction.request.url?.host ?? "?")")
            }
            let url = navigationAction.request.url
            current.showNotice("Blocked a pop-up to \(url?.host ?? "another site")", onOpen: url.map { url in
                { [weak self, weak parentSpace] in
                    guard let self, let parentSpace, self.allSpaces.contains(where: { $0 === parentSpace }) else { return }
                    self.openTab(url: url, in: parentSpace)
                }
            })
            return nil
        }
        let w = WKWebView(frame: current.content.bounds, configuration: configuration)
        remoteInheritDriving(from: webView, to: w)
        if config.bool("popup-windows"), windowFeatures.width != nil || windowFeatures.height != nil {
            let size = NavigationPolicy.popupSize(width: windowFeatures.width?.doubleValue,
                height: windowFeatures.height?.doubleValue, screen: webView.window?.screen?.visibleFrame.size)
            let panel = QuietWindow(contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.title = "ArcLite"
            w.uiDelegate = self
            w.navigationDelegate = self
            panel.contentView = w
            popupWindows[ObjectIdentifier(w)] = (panel, parentSpace)
            panel.center()
            panel.makeKeyAndOrderFront(nil)
            return w
        }
        if let (t, sp) = source, shouldPeek(navigationAction, from: t) {
            showPeek(w, in: sp, url: nil)
            return w
        }
        // A popup from a Peek page: keep the Peek page as a tab first, or selecting the popup would
        // close Peek and tear down the opener the popup reports back to.
        if source == nil, let pw = windows.first(where: { $0.peek?.webView === webView }), openPeekAsTab(in: pw) != nil {
            source = tab(for: webView)
        }
        if let (opener, _) = source { popupOpeners[ObjectIdentifier(w)] = opener.id }
        openTab(url: navigationAction.request.url, in: parentSpace, webView: w)
        return w
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let popup = popupWindows[ObjectIdentifier(webView)] { popup.window.close(); return }
        let openerID = popupOpeners.removeValue(forKey: ObjectIdentifier(webView))
        if let (t, sp) = tab(for: webView) {
            let showing = windows.filter { $0.activeTab === t }
            close(t, remember: false)
            // A sign-in popup that closes itself returns to the page that opened it.
            if let id = openerID, let opener = sp.allTabs.first(where: { $0.id == id }) {
                for w in showing { select(opener, in: w) }
            }
        } else if let w = windows.first(where: { $0.peek?.webView === webView }) { closePeek(in: w) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let key = ObjectIdentifier(webView)
        if let saved = savedCopyNavigations[key], saved === navigation {
            savedCopyNavigations.removeValue(forKey: key)
            if let (t, _) = tab(for: webView), t === activeTab { sidebar.updateAddress() }
            return
        }
        if let popup = popupWindows[key] {
            popup.window.title = webView.url?.host ?? "ArcLite"
            return
        }
        let peekSpace = peekSpaces[ObjectIdentifier(webView)]
        if let sp = peekSpace, PrivateBrowsing.recordsHistory(isPrivate: sp.isPrivate), config.bool("history"), let u = webView.url {
            history.record(url: u, title: webView.title ?? "", space: sp.spec.name)
        }
        guard let (t, s) = tab(for: webView) else {
            if let sp = peekSpace { indexPageIfNeeded(webView, isPrivate: sp.isPrivate) }
            return
        }
        guard !t.showingFocusBlock else { return }
        if PrivateBrowsing.recordsHistory(isPrivate: s.isPrivate), config.bool("history"), let u = webView.url {
            history.record(url: u, title: webView.title ?? t.title, space: s.spec.name)
        }
        indexPageIfNeeded(webView, isPrivate: s.isPrivate)
        fetchFavicon(for: t)
        restoreVolume(t)
        mediaNavigationFinished(t)
        if config.bool("tab-discard-keep-history") { t.scroll.restore(in: webView) }
        else { t.scroll = .init() }
        if t === activeTab { sidebar.updateAddress() }
        applyReaderDefaultIfNeeded(t)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadFailed(webView, error, navigation: navigation, isProvisional: false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadFailed(webView, error, navigation: navigation, isProvisional: true) }

    private func isPeek(_ webView: WKWebView) -> Bool { windows.contains { $0.peek?.webView === webView } }

    private func loadFailed(_ webView: WKWebView, _ error: Error, navigation: WKNavigation?, isProvisional: Bool) {
        let key = ObjectIdentifier(webView)
        if let saved = savedCopyNavigations[key], let navigation, saved === navigation {
            savedCopyNavigations.removeValue(forKey: key)
            return
        }
        let e = error as NSError
        // Cancelled, "frame load interrupted" (a download or external app took over).
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        tab(for: webView)?.0.scroll = .init()
        if webView.configuration.websiteDataStore.isPersistent {
            Log.write("load failed: \(e.domain) \(e.code) \(e.localizedDescription)")
        }
        let visible = isPeek(webView) || tab(for: webView).map { t in windows.contains { $0.activeTab === t.0 } } == true
        if visible { showNotice(e.localizedDescription) }
        // During provisional failures webView.url is still the previous page; never fall back to it.
        let failingURL = isProvisional
            ? (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
            : (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? webView.url)
        showSavedCopyIfAvailable(webView, failingURL: failingURL)
    }

    /// Wraps a saved reader copy in a self-contained UTF-8 document with a restrictive CSP so it
    /// keeps its title and cannot run active content in the failed site's origin.
    static func savedCopyDocument(title: String, bodyHTML: String) -> String {
        let escapedTitle = title
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let banner = "<div style='background:#fff3cd;color:#664d03;font:13px -apple-system;padding:8px 14px;border-bottom:1px solid #e0c36a'>Showing a saved copy — the live page didn't load.</div>"
        return "<!doctype html><html><head><meta charset='utf-8'><meta http-equiv='Content-Security-Policy' content=\"default-src 'none'; base-uri 'none'; img-src http: https: data:; style-src 'unsafe-inline'\"><title>\(escapedTitle)</title></head><body>\(banner)\(bodyHTML)</body></html>"
    }

    /// A saved reader copy stands in when the live page is gone or fails to load, so a page once
    /// read (and indexed) stays reachable even offline or after the site disappears.
    private func showSavedCopyIfAvailable(_ webView: WKWebView, failingURL: URL?) {
        guard webView.configuration.websiteDataStore.isPersistent,
              let failingURL,
              let copy = pageIndex.savedCopy(url: failingURL.absoluteString),
              !copy.html.isEmpty else { return }
        if let nav = webView.loadHTMLString(Self.savedCopyDocument(title: copy.title, bodyHTML: copy.html), baseURL: failingURL) {
            savedCopyNavigations[ObjectIdentifier(webView)] = nav
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if isPeek(webView) {
            if webView.configuration.websiteDataStore.isPersistent {
                Log.write("page process ended in Peek: \(webView.url?.host ?? "?")")
            }
            let key = ObjectIdentifier(webView)
            if let last = peekCrashReloads[key], Date().timeIntervalSince(last) < 30 {
                showNotice("This page keeps crashing. Press Escape to close it, or reload to try again.")
                return
            }
            peekCrashReloads[key] = Date()
            webView.reload()
            return
        }
        guard let (t, _) = tab(for: webView) else { return }
        if webView.configuration.websiteDataStore.isPersistent {
            Log.write("page process ended: \(t.url?.host ?? "?")")
        }
        // A background tab would otherwise show a blank page when selected: drop it so it reloads then
        // (keeping its back/forward history).
        guard webView.window != nil else { unload(t); rebuildSidebars(); return }
        if let last = t.lastCrashReload, Date().timeIntervalSince(last) < 30 {
            guard let parent = webView.window, parent.attachedSheet == nil else {
                showNotice("This page keeps crashing. Reload it when you want to try again.")
                return
            }
            let alert = NSAlert()
            alert.messageText = "This page keeps crashing"
            alert.informativeText = t.displayTitle
            alert.addButton(withTitle: "Reload")
            alert.addButton(withTitle: "Close Tab")
            alert.beginSheetModal(for: parent) { [weak self, weak webView] response in
                guard let webView, t.webView === webView else { return }
                if response == .alertFirstButtonReturn { webView.reload() }
                else if response == .alertSecondButtonReturn { self?.finishClose(t, remember: true) }
            }
            return
        }
        t.lastCrashReload = Date()
        webView.reload()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        let decisionHandler: (WKNavigationActionPolicy) -> Void = { decisionHandler($0, preferences) }
        if navigationAction.targetFrame?.isMainFrame == true, let u = navigationAction.request.url, isBlockedByFocusHours(u) {
            decisionHandler(.cancel)
            showNotice("\(u.host ?? "This site") is blocked right now (focus hours).")
            return
        }
        if navigationAction.targetFrame?.isMainFrame == true, remoteBlocksNavigation(webView, to: navigationAction.request.url) {
            decisionHandler(.cancel); return
        }
        if navigationAction.shouldPerformDownload { decisionHandler(.download); return }
        if navigationAction.targetFrame?.isMainFrame == true, siteRule(for: navigationAction.request.url)?.nojs == true {
            preferences.allowsContentJavaScript = false
        }
        // Tracking parameters (utm_*, fbclid, ...) come off before the page loads. A site that
        // redirects straight back to the tracked URL is let through, so this can never loop.
        if navigationAction.targetFrame?.isMainFrame == true, config.bool("clean-links"), navigationAction.request.httpMethod == "GET",
           let u = navigationAction.request.url {
            let clean = LinkCleaner.clean(u)
            let key = ObjectIdentifier(webView)
            if clean != u, !(cleanedLinks[key].map { $0.url == u && Date().timeIntervalSince($0.at) < 10 } ?? false) {
                cleanedLinks[key] = (u, Date())
                decisionHandler(.cancel)
                webView.load(URLRequest(url: clean))
                return
            }
        }
        // Shift-click, or a link from a pinned tab to another site: Peek.
        if let (t, sp) = tab(for: webView), let u = navigationAction.request.url, navigationAction.targetFrame?.isMainFrame == true,
           shouldPeek(navigationAction, from: t) {
            decisionHandler(.cancel)
            showPeek(nil, in: sp, url: u)
            return
        }
        // Cmd-click or middle-click opens a background tab.
        if NavigationPolicy.opensInBackground(modifiers: navigationAction.modifierFlags, buttonNumber: navigationAction.buttonNumber,
                                              type: navigationAction.navigationType, url: navigationAction.request.url),
           let u = navigationAction.request.url {
            openTab(url: u, in: tab(for: webView)?.1 ?? popupWindows[ObjectIdentifier(webView)]?.space ?? peekSpaces[ObjectIdentifier(webView)], select: false)
            decisionHandler(.cancel); return
        }
        // YouTube Shorts open as normal videos; Instagram Reels and the TikTok feed don't load.
        if navigationAction.targetFrame?.isMainFrame == true, let u = navigationAction.request.url {
            switch siteTweakDecision(for: u) {
            case .allow: break
            case .redirect(let to):
                decisionHandler(.cancel)
                webView.load(URLRequest(url: to))
                return
            case .block(let why):
                decisionHandler(.cancel)
                showNotice(why)
                return
            }
        }
        if let u = navigationAction.request.url, NavigationPolicy.isExternal(u) {
            decisionHandler(.cancel)
            // A clicked link opens its app directly; anything else (redirects, scripts, iframes) asks first,
            // so a page cannot launch apps on its own.
            if navigationAction.navigationType == .linkActivated {
                if NSWorkspace.shared.urlForApplication(toOpen: u) == nil { showNotice("No app on this Mac opens \(u.scheme ?? "") links") }
                else { NSWorkspace.shared.open(u) }
            } else { confirmOpenExternal(u, from: webView) }
            return
        }
        decisionHandler(.allow)
    }

    private func confirmOpenExternal(_ u: URL, from webView: WKWebView) {
        let window = webView.window ?? self.window
        guard window.attachedSheet == nil, let app = NSWorkspace.shared.urlForApplication(toOpen: u) else { return }
        let a = NSAlert()
        a.messageText = "Open \(FileManager.default.displayName(atPath: app.path))?"
        a.informativeText = "This page wants to open a \(u.scheme ?? "") link in another app."
        a.addButton(withTitle: "Open"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { NSWorkspace.shared.open(u) } }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        let attachment = navigationResponse.isForMainFrame && NavigationPolicy.isAttachment(disposition)
        decisionHandler(navigationResponse.canShowMIMEType && !attachment ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
        if !webView.configuration.websiteDataStore.isPersistent { privateDownloadOrigins.add(download) }
        closeIfDownloadOnly(webView)
    }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
        if !webView.configuration.websiteDataStore.isPersistent { privateDownloadOrigins.add(download) }
        closeIfDownloadOnly(webView)
    }

    /// A Today tab opened only to download a file would stay blank and download again on relaunch.
    private func closeIfDownloadOnly(_ webView: WKWebView) {
        if webView.backForwardList.currentItem == nil, let (t, _) = tab(for: webView), !t.pinned { close(t, remember: false) }
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let dir = config.path("downloads-folder") ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Names of downloads still in progress count as taken too, so two at once don't collide.
        let reserved = Set(downloads.active.map(\.file.path))
        let dest = NavigationPolicy.downloadDestination(suggested: suggestedFilename, in: dir) {
            reserved.contains($0.path) || FileManager.default.fileExists(atPath: $0.path)
        }
        showNotice("Downloading \(dest.lastPathComponent)…")
        downloads.start(download, file: dest, isPrivate: privateDownloadOrigins.contains(download))
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let dest = downloads.active.first(where: { $0.download === download })?.file else { return }
        downloads.finish(download, file: dest)
        lastDownload = dest
        showNotice("Downloaded \(dest.lastPathComponent). Open the command bar to show it in Finder")
        // Bounces the Downloads stack in the Dock, like Safari.
        DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: dest.path)
        Log.write("download: finished \(dest.lastPathComponent)")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let dest = downloads.active.first(where: { $0.download === download })?.file
        downloads.remove(download)
        if (error as NSError).code == NSURLErrorCancelled { return }
        showNotice("Download failed\(dest.map { " (\($0.lastPathComponent))" } ?? ""): \(error.localizedDescription)")
    }

    func download(_ download: WKDownload, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        answer(challenge, in: download.webView?.window ?? window, completionHandler: completionHandler)
    }

    // MARK: Authentication

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        answer(challenge, in: webView.window ?? window, completionHandler: completionHandler)
    }

    /// Password challenges (Basic, Digest, NTLM) get a sign-in sheet, client certificates a picker.
    /// Server trust is left to WebKit, which rejects bad certificates with no way to click past them.
    private func answer(_ challenge: URLAuthenticationChallenge, in window: NSWindow,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM:
            askForPassword(challenge, in: window, completionHandler: completionHandler)
        case NSURLAuthenticationMethodClientCertificate:
            chooseClientCertificate(challenge, in: window, completionHandler: completionHandler)
        default:
            completionHandler(.performDefaultHandling, nil)
        }
    }

    private func askForPassword(_ challenge: URLAuthenticationChallenge, in window: NSWindow,
                                completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodHTTPBasic,
           space.protocol?.lowercased() != "https" || !space.receivesCredentialSecurely {
            showNotice("Blocked insecure sign-in to \(space.host)")
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let a = NSAlert()
        a.messageText = "Sign in to \(space.protocol ?? "unknown")://\(space.host):\(space.port)"
        var info: [String] = []
        if let realm = space.realm, !realm.isEmpty { info.append("The site says: “\(realm)”") }
        if !space.receivesCredentialSecurely { info.append("Your password will be sent unencrypted.") }
        if challenge.previousFailureCount > 0 { info.append("The user name or password was not accepted.") }
        a.informativeText = info.joined(separator: "\n")
        a.addButton(withTitle: "Sign In"); a.addButton(withTitle: "Cancel")
        let user = NSTextField(frame: NSRect(x: 0, y: 30, width: 260, height: 24))
        user.placeholderString = "User name"
        user.stringValue = challenge.proposedCredential?.user ?? ""
        let pass = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        pass.placeholderString = "Password"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 54))
        box.addSubview(user); box.addSubview(pass)
        a.accessoryView = box
        a.window.initialFirstResponder = user.stringValue.isEmpty ? user : pass
        user.nextKeyView = pass; pass.nextKeyView = user
        a.beginSheetModal(for: window) { r in
            guard r == .alertFirstButtonReturn else { completionHandler(.performDefaultHandling, nil); return }
            completionHandler(.useCredential, URLCredential(user: user.stringValue, password: pass.stringValue, persistence: .forSession))
        }
    }

    private func chooseClientCertificate(_ challenge: URLAuthenticationChallenge, in window: NSWindow,
                                         completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        var query: [String: Any] = [kSecClass as String: kSecClassIdentity, kSecReturnRef as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitAll]
        if let issuers = challenge.protectionSpace.distinguishedNames, !issuers.isEmpty { query[kSecMatchIssuers as String] = issuers }
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let found = out as? [SecIdentity], !found.isEmpty else {
            completionHandler(.performDefaultHandling, nil); return
        }
        let names = found.map { id -> String in
            var cert: SecCertificate?
            SecIdentityCopyCertificate(id, &cert)
            return cert.flatMap { SecCertificateCopySubjectSummary($0) as String? } ?? "Certificate"
        }
        let a = NSAlert()
        a.messageText = "\(challenge.protectionSpace.host) asks for a certificate"
        a.informativeText = "Choose a certificate to identify yourself to this site."
        a.addButton(withTitle: "Continue"); a.addButton(withTitle: "Cancel")
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26), pullsDown: false)
        pop.addItems(withTitles: names)
        a.accessoryView = pop
        a.beginSheetModal(for: window) { r in
            guard r == .alertFirstButtonReturn else { completionHandler(.cancelAuthenticationChallenge, nil); return }
            completionHandler(.useCredential, URLCredential(identity: found[pop.indexOfSelectedItem], certificates: nil, persistence: .forSession))
        }
    }

    // MARK: JavaScript panels

    private func dialogAlert(_ message: String, frame: WKFrameInfo) -> NSAlert {
        let a = NSAlert()
        a.messageText = NavigationPolicy.dialogTitle(host: frame.securityOrigin.host)
        a.informativeText = message
        return a
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let a = dialogAlert(message, frame: frame)
        trackDialog(webView, kind: "alert", message: message, alert: a)
        a.beginSheetModal(for: webView.window ?? window) { [weak self] _ in self?.untrackDialog(webView); completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let a = dialogAlert(message, frame: frame)
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        trackDialog(webView, kind: "confirm", message: message, alert: a)
        a.beginSheetModal(for: webView.window ?? window) { [weak self] r in self?.untrackDialog(webView); completionHandler(r == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = dialogAlert(prompt, frame: frame)
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = defaultText ?? ""
        a.accessoryView = field
        a.window.initialFirstResponder = field
        trackDialog(webView, kind: "prompt", message: prompt, defaultText: defaultText, alert: a, field: field)
        a.beginSheetModal(for: webView.window ?? window) { [weak self] r in
            self?.untrackDialog(webView)
            completionHandler(r == .alertFirstButtonReturn ? field.stringValue : nil)
        }
    }

    /// "Leave this page?" for pages with unsaved changes, when they are navigated away or reloaded.
    /// WebKit only calls this through its private UI delegate selector; without it the page just leaves.
    @objc(_webView:runBeforeUnloadConfirmPanelWithMessage:initiatedByFrame:completionHandler:)
    func webViewRunBeforeUnload(_ webView: WKWebView, message: String, initiatedByFrame frame: WKFrameInfo,
                                completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = "Leave this page?"
        a.informativeText = "\(frame.securityOrigin.host.isEmpty ? "This page" : frame.securityOrigin.host) may have changes that aren't saved."
        a.addButton(withTitle: "Leave"); a.addButton(withTitle: "Stay")
        trackDialog(webView, kind: "beforeunload", message: a.informativeText, alert: a)
        a.beginSheetModal(for: webView.window ?? window) { [weak self] r in self?.untrackDialog(webView); completionHandler(r == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        if let files = takeRemoteUpload(webView, parameters) { completionHandler(files); return }
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        // <input webkitdirectory> picks folders only.
        p.canChooseDirectories = parameters.allowsDirectories
        p.canChooseFiles = !parameters.allowsDirectories
        p.beginSheetModal(for: webView.window ?? window) { completionHandler($0 == .OK ? p.urls : nil) }
    }
}

private extension String {
    func trimmingSuffix(_ x: String) -> String { hasSuffix(x) ? String(dropLast(x.count)) : self }
}

extension WKWebView {
    /// Local files need loadFileURL so WebKit grants read access to the file's folder.
    func open(_ url: URL) {
        if url.isFileURL { loadFileURL(url, allowingReadAccessTo: Self.readAccessScope(for: url)) }
        else { load(URLRequest(url: url)) }
    }

    /// The file's folder, so relative images and styles load. A file sitting directly in "/", the
    /// home folder or a parent of it only gets itself: granting its folder would let the page's
    /// process read the whole disk or home folder.
    static func readAccessScope(for url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let file = url.standardizedFileURL
        let dir = file.deletingLastPathComponent().standardizedFileURL
        let comps = dir.pathComponents, homeComps = home.standardizedFileURL.pathComponents
        let tooBroad = comps.count <= 2 || (comps.count <= homeComps.count && Array(homeComps.prefix(comps.count)) == comps)
        return tooBroad ? file : dir
    }
}
