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
    private var downloadNames: [ObjectIdentifier: String] = [:]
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
    private let contentBlocker = ContentBlocker(directory: SavedState.directory)

    /// Peek web views and the Space whose cookies they use.
    private var peekSpaces: [ObjectIdentifier: Space] = [:]

    var activeSpace: Space { current.activeSpace }
    var activeTab: Tab? { current.activeTab }

    override init() {
        theme = ThemeResolver.resolve(config: ConfigManager.shared.config, palette: nil, spaces: [], systemDark: false)
        separateCookies = ConfigManager.shared.config.bool("space-separate-cookies")
        (state, unreadableStateBackup) = SavedState.load(from: SavedState.url)
        super.init()

        // A --config run keeps its window frame in its own state.json, not the real profile's defaults.
        let first = BrowserWindow(browser: self, autosave: ConfigManager.overridePath == nil)
        first.window.delegate = self
        windows = [first]
        current = first

        wallpaper.window = window
        contentBlocker.notify = { [weak self] msg in self?.showNotice(msg) }
        contentBlocker.onChange = { [weak self] in self?.applyContentRules() }
        wallpaper.onPalette = { [weak self] _ in self?.applyTheme() }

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
        w.spaceIndex = from?.spaceIndex ?? 0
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

    /// Every window's sidebar (tabs, titles and selection can show in all of them).
    func rebuildSidebars() { for w in windows { w.sidebar.rebuild() } }

    /// Windows showing `space` reload their page area; the others redraw their sidebar.
    private func refreshWindows(showing space: Space? = nil) {
        for w in windows {
            if space == nil || w.activeSpace === space { w.showActiveTab() } else { w.sidebar.rebuild() }
        }
    }

    private func browserWindow(for nsWindow: NSWindow?) -> BrowserWindow? { windows.first { $0.window === nsWindow } }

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
        archive.maxEntries = c.int("archive-max-entries")
        archive.keep = c.duration("archive-keep")
        archive.prune()
        if changed.contains(where: { $0.hasPrefix("space") }) { syncSpaces() }
        wallpaper.configure(interval: c.duration("wallpaper-poll-interval"), colors: c.int("wallpaper-palette-colors"),
                            enabled: c.string("theme") == "wallpaper")
        for w in windows {
            Glass.setWindowBlur(w.window, radius: c.int("window-glass-blur"))
            if changed.contains("sidebar-auto-hide") { w.sidebarShown = !c.bool("sidebar-auto-hide") }
        }
        let transparent = c.bool("webview-transparent")
        for s in spaces { for t in s.allTabs { if let w = t.webView { setTransparent(w, transparent) } } }
        if changed.contains("user-agent") {
            for s in spaces { for t in s.allTabs { t.webView?.customUserAgent = c.string("user-agent").isEmpty ? nil : c.string("user-agent") } }
        }
        for s in spaces { for t in s.allTabs { t.webView?.isInspectable = c.bool("developer-extras") } }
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
        var activeNames = initial ? [state.activeSpace] : windows.map { Optional($0.activeSpace.spec.name) }
        var old = Dictionary(spaces.map { ($0.spec.name, $0) }, uniquingKeysWith: { a, _ in a })
        // A renamed Space keeps its tabs, history and website data (logins).
        let previous = initial ? (state.spaceOrder ?? []) : spaces.map(\.spec.name)
        if let (from, to) = SavedState.detectRename(old: previous, new: specs.map(\.name)) {
            Log.write("spaces: \(from) renamed to \(to)")
            state.renameSpace(from: from, to: to)
            history.renameSpace(from: from, to: to)
            archive.renameSpace(from: from, to: to)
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
        let wv = activeTab?.webView
        switch action {
        case "new-window": newWindow()
        case "new-folder": newFolder(in: activeSpace)
        case "new-tab":
            let u = config.string("new-tab-url")
            if u.isEmpty { commandBar.show(newTab: true) } else { navigate(u, newTab: true) }
        case "close-tab": if let t = activeTab { close(t) }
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
            let tabs = activeSpace.pinned + activeSpace.today.reversed()
            guard !tabs.isEmpty else { return }
            let i = tabs.firstIndex { $0.id == current.selectedID(in: activeSpace) } ?? 0
            select(tabs[(i + (action == "next-tab" ? 1 : -1) + tabs.count) % tabs.count])
        case "next-space": switchSpace(to: (activeSpaceIndex + 1) % spaces.count)
        case "previous-space": switchSpace(to: (activeSpaceIndex - 1 + spaces.count) % spaces.count)
        case "pin-tab": if let t = activeTab { togglePin(t) }
        case "reload-config": ConfigManager.shared.reload(manual: true)
        case "open-config": ConfigManager.shared.openInEditor()
        case "open-settings": showSettings()
        case "zoom-in": wv?.pageZoom = min((wv?.pageZoom ?? 1) + config.cgFloat("zoom-step"), config.cgFloat("zoom-max"))
        case "zoom-out": wv?.pageZoom = max((wv?.pageZoom ?? 1) - config.cgFloat("zoom-step"), config.cgFloat("zoom-min"))
        case "zoom-reset": wv?.pageZoom = 1
        case "copy-url":
            if let u = activeTab?.url {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(u.absoluteString, forType: .string)
                showNotice("Copied \(u.absoluteString)")
            }
        case "import-arc": importArc()
        case "find": commandBar.show(newTab: false, find: true)
        default:
            if action.hasPrefix("goto-space:"), let n = Int(action.dropFirst("goto-space:".count)), n >= 1, n <= spaces.count {
                switchSpace(to: n - 1)
            }
        }
    }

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
            .init(title: "Import from Arc", subtitle: "Spaces and pinned tabs", icon: "download") { [weak self] in self?.perform("import-arc") },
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
                self?.history.clear(); self?.showNotice("History cleared")
            },
            .init(title: "Clear Archive", subtitle: "\(archive.tabs.count) tab(s)", icon: "trash") { [weak self] in
                self?.archive.clear(); self?.showNotice("Archive cleared")
            },
            .init(title: config.bool("content-blocking") ? "Turn Content Blocking Off" : "Turn Content Blocking On",
                  subtitle: "Until the config is reloaded", icon: "shield") { [weak self] in
                guard let self else { return }
                let on = !self.config.bool("content-blocking")
                ConfigManager.shared.overrideForSession("content-blocking", on ? "true" : "false")
                self.showNotice(on ? "Content blocking on (reload pages to apply)" : "Content blocking off (reload pages to apply)")
            },
            .init(title: "New Folder", subtitle: "In the pinned section", icon: "folder-plus") { [weak self] in
                guard let self else { return }
                self.newFolder(in: self.activeSpace)
            },
        ]
        if let t = activeTab {
            out.append(.init(title: t.pinned ? "Unpin Tab" : "Pin Tab", subtitle: "", icon: "pin") { [weak self] in self?.togglePin(t) })
            out.append(.init(title: "Copy URL", subtitle: "", icon: "link") { [weak self] in self?.perform("copy-url") })
            out.append(.init(title: "Close Tab", subtitle: "", icon: "close") { [weak self] in self?.close(t) })
        }
        for (i, s) in spaces.enumerated() where i != activeSpaceIndex {
            out.append(.init(title: "Switch to \(s.spec.name)", subtitle: "", icon: SpaceIcon.isIcon(s.spec.icon) ? s.spec.icon : "spaces") { [weak self] in self?.switchSpace(to: i) })
        }
        return out
    }

    // MARK: Navigation

    /// Turns typed text into a URL, or a search URL. Returns (url, isSearch).
    func resolveInput(_ text: String) -> (URL?, Bool) {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let u = URL(string: t), let s = u.scheme?.lowercased(), ["http", "https", "file", "about", "data"].contains(s) { return (u, false) }
        if !t.contains(" ") {
            if t.lowercased().hasPrefix("localhost") || t.hasPrefix("[") || t.range(of: #"^\d{1,3}(\.\d{1,3}){3}(:\d+)?(/.*)?$"#, options: .regularExpression) != nil {
                return (URL(string: "http://" + t), false)
            }
            if t.range(of: #"^[^\s/]+\.[a-z]{2,}(:\d+)?(/.*)?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return (URL(string: "https://" + t), false)
            }
        }
        // Keyword engines: "gh swift".
        var engines: [String: String] = [:]
        var defaultEngine = "https://www.google.com/search?q={query}"
        var foundDefault = false
        for e in config.all("search-engine") {
            let p = e.split(separator: ",", maxSplits: 1).map(String.init)
            if p.count == 2 && !e.hasPrefix("http") { engines[p[0].lowercased()] = p[1] }
            else if !foundDefault { defaultEngine = e; foundDefault = true }
        }
        var tmpl = defaultEngine, q = t
        if let sp = t.firstIndex(of: " "), let e = engines[t[..<sp].lowercased()] {
            tmpl = e; q = String(t[t.index(after: sp)...])
        }
        let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#")))
        return (URL(string: tmpl.replacingOccurrences(of: "{query}", with: enc ?? q)), true)
    }

    func navigate(_ text: String, newTab: Bool) {
        guard let url = resolveInput(text).0 else { showNotice("Can't open \(text)"); return }
        if newTab || activeTab == nil { openTab(url: url) }
        else if let t = activeTab {
            t.url = url
            if let w = t.webView { w.open(url) } else { select(t) }
        }
    }

    func find(_ q: String) {
        guard let wv = activeTab?.webView, !q.isEmpty else { return }
        let cfg = WKFindConfiguration()
        cfg.wraps = true
        wv.find(q, configuration: cfg) { [weak self] r in
            if !r.matchFound { self?.showNotice("No matches for “\(q)”") }
        }
    }

    @discardableResult
    func openTab(url: URL?, in space: Space? = nil, webView: WKWebView? = nil, select sel: Bool = true) -> Tab {
        let sp = space ?? activeSpace
        if sel && commandBar.isOpen { commandBar.hide() }
        let tab = Tab(url: url)
        sp.today.append(tab)
        if let webView { attach(webView, to: tab) }
        if sel {
            if sp !== activeSpace, let i = spaces.firstIndex(where: { $0 === sp }) { switchSpace(to: i) }
            select(tab)
        } else { rebuildSidebars() }
        scheduleSave()
        return tab
    }

    /// Selects a tab in a window (the current one by default) and brings its page there.
    func select(_ tab: Tab, in w: BrowserWindow? = nil) {
        guard let sp = spaces.first(where: { $0.allTabs.contains { $0 === tab } }) else { return }
        let w = w ?? current!
        w.setSelected(tab.id, in: sp)
        sp.activeTabID = tab.id
        tab.lastActive = Date()
        ensureLoaded(tab, in: sp)
        if sp === w.activeSpace {
            closePeek(in: w)
            w.showActiveTab(steal: true)
        }
        rebuildSidebars()
        scheduleSave()
    }

    /// Every path that puts a tab on screen comes here: loads a discarded page and thaws a frozen one
    /// (a Space switch shows its selected tab without going through select).
    func ensureLoaded(_ tab: Tab, in space: Space) {
        if tab.webView == nil { load(tab, in: space) }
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

    /// `remember: false` keeps the tab out of reopen-closed-tab history (download-only tabs).
    func close(_ tab: Tab, remember: Bool = true) {
        guard let sp = spaces.first(where: { $0.allTabs.contains { $0 === tab } }) else { return }
        if tab.pinned {
            // Closing a pinned tab unloads it and sends it back to its pinned URL (Arc behavior).
            replaceSelection(of: tab, in: sp, with: sp.today.last?.id)
            unload(tab)
            tab.url = tab.pinnedURL ?? tab.url
        } else {
            let keep = config.int("closed-tab-history")
            if remember, let u = tab.url {
                let st = config.bool("tab-discard-keep-history") ? (tab.webView?.interactionState ?? tab.savedInteraction?.state) : nil
                if keep > 0 { closedTabs.append((u, sp.spec.name, tab.title, st)) }
                archive.add(url: u, title: tab.title, space: sp.spec.name, auto: false)
            }
            if closedTabs.count > keep { closedTabs.removeFirst(closedTabs.count - keep) }
            let order = sp.pinned + sp.today.reversed()
            let idx = order.firstIndex { $0 === tab } ?? 0
            sp.today.removeAll { $0 === tab }
            destroy(tab)
            let rest = sp.pinned + sp.today.reversed()
            replaceSelection(of: tab, in: sp, with: rest.isEmpty ? nil : rest[min(idx, rest.count - 1)].id)
        }
        refreshWindows(showing: sp)
        scheduleSave()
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
        for s in spaces { for t in s.today { close(t) } }
    }

    func togglePin(_ tab: Tab) {
        guard let sp = spaces.first(where: { $0.allTabs.contains { $0 === tab } }) else { return }
        sp.move(tab.id, to: tab.pinned ? .today(index: 0) : .pinned(folder: nil, index: sp.root.items.count))
        rebuildSidebars()
        scheduleSave()
    }

    // MARK: Sidebar editing (drag and drop, folders)

    /// Moves a tab or folder to a place in `space`. A tab from another Space changes Spaces first.
    func moveItem(_ id: UUID, to place: DropPlace, in space: Space) {
        if !space.allTabs.contains(where: { $0.id == id }) && space.root.folder(id) == nil {
            guard let tab = spaces.flatMap(\.allTabs).first(where: { $0.id == id }),
                  let i = spaces.firstIndex(where: { $0 === space }) else { return }
            move(tab, toSpace: i)
        }
        guard space.move(id, to: place) else { return }
        rebuildSidebars()
        scheduleSave()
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
        scheduleSave()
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

    func move(_ tab: Tab, toSpace i: Int) {
        guard spaces.indices.contains(i), let from = spaces.first(where: { $0.allTabs.contains { $0 === tab } }) else { return }
        from.detach(tab.id)
        replaceSelection(of: tab, in: from, with: (from.pinned + from.today).last?.id)
        // The page belongs to the old Space's cookie jar, so it reloads in the new one (without the
        // history saved at discard, which belongs to the old jar too).
        destroy(tab)
        tab.savedInteraction = nil
        spaces[i].insert(tab, at: tab.pinned ? .pinned(folder: nil, index: spaces[i].root.items.count) : .today(index: 0))
        refreshWindows()
        scheduleSave()
    }

    // MARK: Web views

    private var dataStores: [UUID: WKWebsiteDataStore] = [:]

    private func dataStore(for space: Space) -> WKWebsiteDataStore {
        guard let id = separateCookies ? space.storeID : SpaceSpec.sharedStoreID else { return .default() }
        // One instance per identifier, so tabs of a Space share one in-memory session.
        if let s = dataStores[id] { return s }
        let s = WKWebsiteDataStore(forIdentifier: id)
        dataStores[id] = s
        return s
    }

    /// The configuration of every page ArcLite makes (tabs and Peek), so a Peek kept as a tab has
    /// the same media and unsent-input tracking as any other tab.
    private func makeConfiguration(for space: Space) -> WKWebViewConfiguration {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = dataStore(for: space)
        cfg.preferences.isElementFullscreenEnabled = true
        // Pages may open windows only in response to a click, like Safari's popup blocking.
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
        userCSS.install(into: cfg.userContentController)
        for l in contentBlocker.lists { cfg.userContentController.add(l) }
        MediaTracker.install(on: cfg, handler: self)
        return cfg
    }

    private func load(_ tab: Tab, in space: Space) {
        let w = WKWebView(frame: current.content.bounds, configuration: makeConfiguration(for: space))
        attach(w, to: tab)
        if !restoreInteraction(tab, into: w), let u = tab.url { w.open(u) }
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
        tab.frozen = false
        tab.loadedAt = Date()
        tab.playingFrames = []
        tab.dirtyFrames = []
        tab.observations = [
            w.observe(\.title, options: [.new]) { [weak self, weak tab] w, _ in
                guard let tab, let t = w.title, !t.isEmpty else { return }
                tab.title = t
                if let self, let u = tab.url, let sp = self.spaces.first(where: { $0.allTabs.contains { $0 === tab } }) {
                    self.history.updateTitle(url: u, space: sp.spec.name, title: t)
                }
                self?.tabChanged(tab)
            },
            w.observe(\.url, options: [.new]) { [weak self, weak tab] w, _ in
                guard let tab, let u = w.url else { return }
                // A web view torn down or reset mid-load reports about:blank; keep the real address.
                if u.absoluteString == "about:blank", let old = tab.url, old.absoluteString != "about:blank" { return }
                tab.url = u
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
        rebuildSidebars()
        scheduleSave()
    }

    private func tab(for w: WKWebView) -> (Tab, Space)? {
        for s in spaces { if let t = s.allTabs.first(where: { $0.webView === w }) { return (t, s) } }
        return nil
    }

    private func destroy(_ tab: Tab) {
        tab.observations = []
        if let w = tab.webView { releaseContentController(of: w) }
        tab.webView?.stopLoading()
        tab.webView?.removeFromSuperview()
        LeakWatch.watch(tab.webView, what: "web view of closed tab \(tab.url?.host ?? "?")")
        tab.webView = nil
        tab.frozen = false
        tab.loadedAt = nil
        tab.playingFrames = []
        tab.dirtyFrames = []
    }

    /// A popup shares its opener's controller, so only the last web view using it detaches it.
    private func releaseContentController(of w: WKWebView) {
        let ucc = w.configuration.userContentController
        let others = spaces.flatMap(\.allTabs).compactMap(\.webView) + windows.compactMap { $0.peek?.webView }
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
                for t in self.spaces.flatMap(\.allTabs) {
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
        spaces.flatMap { s in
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
        let snap = lifecycleSnapshot()
        let byID = Dictionary(snap.map { ($0.0.id, ($0.1, $0.2)) }, uniquingKeysWith: { a, _ in a })
        var changed = false
        for (id, action) in TabLifecycle.decide(snap.map(\.0), now: Date(), policy: .init(config: config)) {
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
        if changed { rebuildSidebars(); scheduleSave() }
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

    private func thaw(_ t: Tab) {
        t.webView?.setAllMediaPlaybackSuspended(false)
        t.webView?.evaluateJavaScript("(window.__arclitePaused || []).forEach(a => a.play()); window.__arclitePaused = null; 0",
                                      in: nil, in: .defaultClient) { _ in }
        t.frozen = false
    }

    /// Drops the web view (and its WebContent process share) but keeps history and scroll position.
    private func unload(_ t: Tab) {
        if config.bool("tab-discard-keep-history"), let st = t.webView?.interactionState {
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
        guard mode != "off", a.navigationType == .linkActivated, let u = a.request.url,
              ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return false }
        if a.modifierFlags.contains(.shift) && !a.modifierFlags.contains(.command) { return true }
        guard mode == "pinned", tab.pinned, a.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        return Self.site(u.host) != Self.site((tab.pinnedURL ?? tab.url)?.host)
    }

    /// The last two labels of a host ("mail.google.com" -> "google.com"), close enough to tell sites apart.
    static func site(_ host: String?) -> String {
        let parts = (host ?? "").lowercased().split(separator: ".")
        return parts.suffix(2).joined(separator: ".")
    }

    /// Shows a Peek card in the current window, with a web view WebKit made (a popup) or a new one for `url`.
    private func showPeek(_ given: WKWebView?, in space: Space, url: URL?) {
        let w = given ?? WKWebView(frame: .zero, configuration: makeConfiguration(for: space))
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.isInspectable = config.bool("developer-extras")
        let ua = config.string("user-agent")
        if !ua.isEmpty { w.customUserAgent = ua }
        peekSpaces[ObjectIdentifier(w)] = space
        current.showPeek(w)
        if let url { w.open(url) }
    }

    /// Closes the Peek card of a window (the current one by default) and frees its page.
    func closePeek(in w: BrowserWindow? = nil) {
        guard let wv = (w ?? current).detachPeek() else { return }
        peekSpaces[ObjectIdentifier(wv)] = nil
        releaseContentController(of: wv)
        wv.stopLoading()
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
    }

    /// Keeps the Peek page as a new Today tab in its Space.
    func openPeekAsTab() {
        guard let wv = current.detachPeek() else { return }
        let sp = peekSpaces.removeValue(forKey: ObjectIdentifier(wv)) ?? activeSpace
        wv.removeFromSuperview()
        let t = openTab(url: wv.url, in: sp, webView: wv)
        if let title = wv.title, !title.isEmpty { t.title = title; rebuildSidebars() }
    }

    // MARK: Content blocking

    /// Puts the current compiled lists on every live web view (new ones get them in load).
    private func applyContentRules() {
        var done = Set<ObjectIdentifier>()
        let views = spaces.flatMap(\.allTabs).compactMap(\.webView) + windows.compactMap { $0.peek?.webView }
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
            for s in self.spaces { for t in s.allTabs { if let w = t.webView { self.userCSS.update(w) } } }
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
              let sp = spaces.first(where: { $0.allTabs.contains { $0 === tab } }) else { return }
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
        func make(_ st: SavedState.SavedTab, pinned: Bool) -> Tab? {
            guard let u = URL(string: st.url) else { return nil }
            let t = Tab(url: u, title: st.title, pinned: pinned, lastActive: st.lastActive ?? Date())
            if pinned { t.pinnedURL = st.pinnedURL.flatMap(URL.init(string:)) ?? u }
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
                             lastActive: t.lastActive, folder: path?.replacingOccurrences(of: " › ", with: " / "))
            }
            state.spaces[s.spec.name] = .init(pinned: s.pinned.map(st), today: s.today.map(st),
                                              activeIndex: s.allTabs.firstIndex { $0.id == s.activeTabID },
                                              pinnedTree: SavedState.savedTree(s.root, saveTab: st))
        }
        state.activeSpace = activeSpace.spec.name
        state.spaceOrder = spaces.map(\.spec.name)
        state.windows = windows.map(savedWindow)
        let ok = state.save()
        if !ok && !state.saveBlocked && !saveFailed { showNotice("Could not save the session; recent tab changes may be lost (see log)") }
        saveFailed = !ok && !state.saveBlocked
        return ok || state.saveBlocked
    }

    private func savedWindow(_ w: BrowserWindow) -> SavedState.SavedWindow {
        let s = w.activeSpace
        return .init(frame: NSStringFromRect(w.window.frame), space: s.spec.name,
                     selected: w.selectedID(in: s).flatMap { id in s.allTabs.firstIndex { $0.id == id } })
    }

    /// Puts a window back as saved: frame (if it is still on a screen), Space and selected tab.
    private func apply(_ saved: SavedState.SavedWindow, to w: BrowserWindow) {
        let f = NSRectFromString(saved.frame)
        if f.width >= 300, f.height >= 200, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(f) }) {
            w.window.setFrame(f, display: false)
        }
        if let i = spaces.firstIndex(where: { $0.spec.name == saved.space }) {
            w.spaceIndex = i
            if let n = saved.selected, spaces[i].allTabs.indices.contains(n) { w.setSelected(spaces[i].allTabs[n].id, in: spaces[i]) }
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

    private func importArc() {
        guard let path = config.path("arc-import-path") else { return }
        do {
            let imported = try ArcImport.read(path)
            let newSpaces = ArcImport.newSpaces(imported, existing: Set(spaces.map(\.spec.name)))
            if !newSpaces.isEmpty {
                state.extraSpaces.append(contentsOf: newSpaces)
                syncSpaces()
            }
            var added = 0
            for sp in imported {
                // A new Space may have come back with tabs from an earlier session (state.json or this
                // session's removed Spaces), so match against what the Space holds now.
                guard let target = spaces.first(where: { $0.spec.name == sp.spec.name }) else { continue }
                var have = Set(target.pinned.compactMap(\.pinnedURL))
                added += ArcImport.merge(sp.pinned, into: target.root, pinnedURLs: &have)
            }
            applyTheme()
            if saveNow() {
                showNotice("Imported \(added) pinned tab(s) in \(imported.count) Space(s) from Arc")
            } else {
                showNotice("Imported \(added) pinned tab(s) from Arc, but could not save them: they will be lost at quit (see log)")
            }
        } catch {
            showNotice("Arc import failed: \(error.localizedDescription)")
            Log.write("arc import: \(error)")
        }
    }

    // MARK: NSWindowDelegate

    func windowDidChangeScreen(_ notification: Notification) { wallpaper.check() }
    func windowDidMove(_ notification: Notification) { scheduleSave() }
    func windowDidEndLiveResize(_ notification: Notification) { scheduleSave() }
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
        guard windows.count > 1, let w = browserWindow(for: notification.object as? NSWindow) else { return }
        closePeek(in: w)
        closedWindows.append(savedWindow(w))
        if closedWindows.count > 10 { closedWindows.removeFirst() }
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
        guard m.name == MediaTracker.handlerName, let w = m.webView, let (t, _) = tab(for: w) else { return }
        if let (frame, playing) = MediaTracker.parse(m.body) {
            if playing { t.playingFrames.insert(frame) } else { t.playingFrames.remove(frame) }
        } else if let (frame, dirty) = MediaTracker.parseDirty(m.body) {
            if dirty { t.dirtyFrames.insert(frame) } else { t.dirtyFrames.remove(frame) }
        }
    }
}

extension BrowserController: WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // target=_blank and window.open: a new tab in the same Space (same configuration, same cookies).
        let w = WKWebView(frame: current.content.bounds, configuration: configuration)
        let source = tab(for: webView)
        if let (t, sp) = source, shouldPeek(navigationAction, from: t) {
            showPeek(w, in: sp, url: nil)
            return w
        }
        openTab(url: navigationAction.request.url, in: source?.1 ?? peekSpaces[ObjectIdentifier(webView)] ?? activeSpace, webView: w)
        return w
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let (t, _) = tab(for: webView) { close(t) }
        else if let w = windows.first(where: { $0.peek?.webView === webView }) { closePeek(in: w) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let sp = peekSpaces[ObjectIdentifier(webView)], config.bool("history"), let u = webView.url {
            history.record(url: u, title: webView.title ?? "", space: sp.spec.name)
        }
        guard let (t, s) = tab(for: webView) else { return }
        if config.bool("history"), let u = webView.url { history.record(url: u, title: webView.title ?? t.title, space: s.spec.name) }
        fetchFavicon(for: t)
        if t === activeTab { sidebar.updateAddress() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadFailed(webView, error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadFailed(webView, error) }

    private func loadFailed(_ webView: WKWebView, _ error: Error) {
        let e = error as NSError
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        if let t = tab(for: webView)?.0, windows.contains(where: { $0.activeTab === t }) { showNotice(e.localizedDescription) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let (t, _) = tab(for: webView) else { return }
        Log.write("page process ended: \(t.url?.host ?? "?")")
        // A background tab would otherwise show a blank page when selected: drop it so it reloads then.
        guard webView.window != nil else { destroy(t); rebuildSidebars(); return }
        if let last = t.lastCrashReload, Date().timeIntervalSince(last) < 30 {
            showNotice("This page keeps crashing. Reload it when you want to try again.")
            return
        }
        t.lastCrashReload = Date()
        webView.reload()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload { decisionHandler(.download); return }
        // Shift-click, or a link from a pinned tab to another site: Peek.
        if let (t, sp) = tab(for: webView), let u = navigationAction.request.url, navigationAction.targetFrame?.isMainFrame == true,
           shouldPeek(navigationAction, from: t) {
            decisionHandler(.cancel)
            showPeek(nil, in: sp, url: u)
            return
        }
        // Cmd-click or middle-click opens a background tab.
        if navigationAction.modifierFlags.contains(.command) || navigationAction.buttonNumber == 2,
           navigationAction.navigationType == .linkActivated,
           let u = navigationAction.request.url {
            openTab(url: u, in: tab(for: webView)?.1, select: false)
            decisionHandler(.cancel); return
        }
        if let u = navigationAction.request.url, let s = u.scheme?.lowercased(), !["http", "https", "file", "about", "data", "blob"].contains(s) {
            decisionHandler(.cancel)
            // A clicked link opens its app directly; anything else (redirects, scripts, iframes) asks first,
            // so a page cannot launch apps on its own.
            if navigationAction.navigationType == .linkActivated { NSWorkspace.shared.open(u) } else { confirmOpenExternal(u, from: webView) }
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
        let disposition = (navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let attachment = navigationResponse.isForMainFrame && disposition.lowercased().hasPrefix("attachment")
        decisionHandler(navigationResponse.canShowMIMEType && !attachment ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
        // A Today tab opened only to download a file would stay blank and download again on relaunch.
        if webView.backForwardList.currentItem == nil, let (t, _) = tab(for: webView), !t.pinned { close(t, remember: false) }
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let dir = config.path("downloads-folder") ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // The server picks the name: keep it a plain file name inside `dir` (no "/", "..", or hidden dotfile).
        var name = suggestedFilename.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "download" }
        var dest = dir.appendingPathComponent(name)
        var n = 1
        let base = dest.deletingPathExtension().lastPathComponent, ext = dest.pathExtension
        while FileManager.default.fileExists(atPath: dest.path) {
            n += 1
            dest = dir.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
        }
        showNotice("Downloading \(dest.lastPathComponent)…")
        downloadNames[ObjectIdentifier(download)] = dest.lastPathComponent
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        let name = downloadNames.removeValue(forKey: ObjectIdentifier(download)) ?? "file"
        showNotice("Downloaded \(name)")
        Log.write("download: finished \(name)")
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) { showNotice("Download failed: \(error.localizedDescription)") }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = message
        a.beginSheetModal(for: webView.window ?? window) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: webView.window ?? window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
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
