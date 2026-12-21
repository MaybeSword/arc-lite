import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var browser: BrowserController?
    private var welcome: WelcomeWindow?
    /// URLs and files AppKit hands over before applicationDidFinishLaunching (launch by clicking a link).
    private var pendingURLs: [URL] = []

    func applicationWillTerminate(_ notification: Notification) {
        // The token is only good while this copy runs.
        RemoteControlFile.remove()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let cm = ConfigManager.shared
        cm.ensureDefaultFile()
        let diags = cm.reload()
        Log.write("launch: config \(ConfigManager.configFile.path), \(diags.count) problem(s)")
        buildMenu()
        let browser = BrowserController()
        self.browser = browser
        browser.showWindow()
        if CLI.newPrivateWindow { browser.newPrivateWindow() }
        if let delay = CLI.privateWindowCloseDelay {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.browser?.closeAllPrivateWindows() }
        }
        for u in CLI.urlsToOpen() + pendingURLs { browser.openTab(url: u) }
        pendingURLs = []
        browser.importPinnedFromSync()
        installMeasurementSignals()
        if let u = CLI.externalURL {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.application(NSApp, open: [u]) }
        }
        if let text = CLI.commandBarText {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { browser.current.commandBar.debugType(text) }
        }
        if WelcomeWindow.shouldShow {
            let welcome = WelcomeWindow(browser: browser)
            self.welcome = welcome
            // Released once closed (Done, Import or the close button).
            if let w = welcome.window {
                NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                    self?.welcome = nil
                }
            }
            welcome.show(over: NSApp.mainWindow ?? NSApp.windows.first)
        }
        // Notices from the first load were sent before the window existed.
        if let first = diags.first {
            browser.showNotice(diags.count == 1 ? first.description : "\(first.description) (+\(diags.count - 1) more, see log)")
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// With --open-urls-file (measurement runs only): SIGUSR1 re-reads the URL file and selects each URL's
    /// tab, opening one if none shows that URL (so discarded tabs reload);
    /// SIGUSR2 closes every unpinned tab. Lets a shell script cycle tabs without UI scripting.
    private var signalSources: [DispatchSourceSignal] = []
    private func installMeasurementSignals() {
        guard CLI.openURLsFile != nil else { return }
        for (sig, act) in [(SIGUSR1, { [weak self] in for u in CLI.urlsToOpen() { self?.browser?.selectOrOpen(url: u) } }),
                           (SIGUSR2, { [weak self] in self?.browser?.closeAllUnpinnedTabs() })] as [(Int32, () -> Void)] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { act(); Log.write("measurement signal \(sig) handled") }
            src.resume()
            signalSources.append(src)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { browser?.importPinnedFromSync() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Settings or the welcome window being open must not stop the Dock icon from showing a browser window.
        if browser?.isWindowVisible == false { browser?.showWindow() }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let browser else { pendingURLs += urls; return }
        // Links from other apps open in a Little Arc window (external-links = little).
        if browser.config.string("external-links") == "little" {
            let web = urls.filter { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
            for u in web { browser.openLittle(u) }
            let rest = urls.filter { u in !web.contains(u) }
            if rest.isEmpty { return }
            for u in rest { browser.openTab(url: u) }
        } else {
            for u in urls { browser.openTab(url: u) }
        }
        // A link clicked in another app after the window was closed must not open into a hidden window,
        // and the window that got the tab comes to the front (the tab opens in the last-used window).
        if !browser.isWindowVisible { browser.showWindow() } else { browser.window.makeKeyAndOrderFront(nil) }
    }

    func buildMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            item.submenu = m
            main.addItem(item)
        }
        // A browser action: its shortcut comes from the keybind table (see menuNeedsUpdate).
        func act(_ t: String, _ action: String) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: #selector(performAction(_:)), keyEquivalent: "")
            i.representedObject = action
            i.target = self
            return i
        }
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            return i
        }
        let settings = item("Settings…", #selector(openSettings), ",")
        settings.target = self
        let openConfig = item("Open Config File", #selector(openConfig))
        openConfig.target = self
        let reloadConfig = item("Reload Config", #selector(reloadConfig))
        reloadConfig.target = self
        let makeDefault = item("Make ArcLite the Default Browser…", #selector(makeDefaultBrowser))
        makeDefault.target = self
        sub("ArcLite", [
            { let i = item("About ArcLite", #selector(showAbout)); i.target = self; return i }(),
            .separator(), settings, openConfig, reloadConfig, makeDefault, .separator(),
            { let i = NSMenuItem(title: "Services", action: nil, keyEquivalent: ""); i.submenu = NSMenu(); NSApp.servicesMenu = i.submenu; return i }(),
            .separator(),
            item("Hide ArcLite", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit ArcLite", #selector(NSApplication.terminate(_:)), "q"),
        ])
        let closeWindow = item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift])
        sub("File", [
            act("New Tab", "new-tab"), act("New Window", "new-window"), act("New Private Window", "new-private-window"), act("Open Location…", "focus-address"), .separator(),
            act("Close Tab", "close-tab"), closeWindow, act("Reopen Closed Tab", "reopen-closed-tab"), act("Reopen Closed Window", "reopen-closed-window"), .separator(), act("Full-Page Screenshot", "full-page-screenshot"), act("Print…", "print"), act("Downloads", "downloads"),
        ])
        sub("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]),
            item("Delete", #selector(NSText.delete(_:))), item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(), act("Find…", "find"), act("Copy URL", "copy-url"), act("Copy Link as Markdown", "copy-markdown"),
        ])
        sub("Passwords", [
            { let i = item("Passwords for This Site…", #selector(sitePasswords)); i.target = self; return i }(),
            { let i = item("Import Passwords from CSV…", #selector(importPasswords)); i.target = self; return i }(),
            .separator(),
            act("Fill Address", "fill-address"),
        ])
        sub("View", [
            act("Toggle Sidebar", "toggle-sidebar"), act("Command Bar", "command-bar"), .separator(),
            act("Reload Page", "reload"), act("Reload Ignoring Cache", "hard-reload"), .separator(),
            act("Zoom In", "zoom-in"), act("Zoom Out", "zoom-out"), act("Actual Size", "zoom-reset"), .separator(),
            act("Volume Up", "volume-up"), act("Volume Down", "volume-down"), act("Reset Volume", "volume-reset"), .separator(),
            act("Split View", "split-view"), act("Reader Mode", "reader-mode"), act("Picture in Picture", "picture-in-picture"),
            act("Mute Tab", "mute-tab"), act("Translate Page", "translate-page"), .separator(),
            act("Stop Remote Control", "stop-remote-control"),
        ])
        sub("History", [
            act("Back", "back"), act("Forward", "forward"), .separator(),
            { let i = item("Search History", #selector(searchHistory)); i.target = self; return i }(),
            { let i = item("Search Archive", #selector(searchArchive)); i.target = self; return i }(),
        ])
        sub("Tabs", [
            act("Next Tab", "next-tab"), act("Previous Tab", "previous-tab"), act("Last Tab", "last-tab"), .separator(),
            act("Pin or Unpin Tab", "pin-tab"), act("New Folder", "new-folder"), .separator(),
            act("Duplicate Tab", "duplicate-tab"), act("Close Other Tabs", "close-other-tabs"), act("Clear Today", "clear-today"), .separator(),
            act("Next Space", "next-space"), act("Previous Space", "previous-space"),
        ])
        sub("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            item("Toggle Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
            .separator(),
            item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])
        NSApp.windowsMenu = main.items.last?.submenu
        sub("Help", [
            { let i = item("Keyboard Shortcuts…", #selector(showShortcuts), "/"); i.target = self; return i }(),
            { let i = item("Open Config File", #selector(AppDelegate.openConfig)); i.target = self; return i }(),
            { let i = item("Show Log", #selector(showLog)); i.target = self; return i }(),
        ])
        NSApp.helpMenu = main.items.last?.submenu
        for m in main.items.compactMap(\.submenu) { m.delegate = self; menuNeedsUpdate(m) }
        NSApp.mainMenu = main
    }

    @objc private func showAbout() {
        let credits = NSAttributedString(
            string: "A small browser for macOS with Spaces, a sidebar and one config file. Built on WebKit. MIT License.",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .applicationName: "ArcLite"])
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Shows each browser action's current shortcut, so keybinds from the config appear in the menus.
    /// AppKit also calls this before matching key equivalents. In a browser window the key monitor
    /// sees the key first, so these only fire from other windows (Settings) or when chosen with the mouse.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let table = Keybinds.table(from: ConfigManager.shared.config)
        var byAction: [String: KeyCombo] = [:]
        // Several combos can share an action; pick a stable one.
        for (combo, action) in table where byAction[action].map({ combo.sortKey < $0.sortKey }) ?? true { byAction[action] = combo }
        for i in menu.items {
            guard let action = i.representedObject as? String, i.action == #selector(performAction(_:)) else { continue }
            let eq = byAction[action]?.menuEquivalent
            i.keyEquivalent = eq?.key ?? ""
            i.keyEquivalentModifierMask = eq?.modifiers ?? []
        }
    }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? String, let browser else { return }
        let key = NSApp.keyWindow
        if let key, !browser.owns(key) {
            // Cmd-W in Settings or the welcome window closes that window.
            if action == "close-tab" { key.performClose(nil); return }
            if !browser.isWindowVisible { browser.showWindow() }
        }
        browser.perform(action)
    }

    @MainActor @objc private func sitePasswords() { browser?.managePasswords(importCSV: false) }
    @MainActor @objc private func importPasswords() { browser?.managePasswords(importCSV: true) }
    @objc private func searchHistory() { browser?.commandBar.show(newTab: true, text: "history: ", selectAll: false) }
    @objc private func searchArchive() { browser?.commandBar.show(newTab: true, text: "archive: ", selectAll: false) }
    @MainActor @objc private func showShortcuts() { ShortcutPanel.shared.showShortcuts() }
    @objc private func showLog() { NSWorkspace.shared.open(Log.url) }
    @objc private func openConfig() { ConfigManager.shared.openInEditor() }
    @objc private func openSettings() { browser?.showSettings() }
    @objc private func newWindow() { browser?.newWindow() }
    @objc private func reopenClosedWindow() { browser?.reopenClosedWindow() }
    @objc private func reloadConfig() { ConfigManager.shared.reload(manual: true) }
    @objc private func makeDefaultBrowser() { DefaultBrowser.userRequestedMakeDefault() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(makeDefaultBrowser) { return DefaultBrowser.canSet && !DefaultBrowser.isDefault }
        return true
    }
}
