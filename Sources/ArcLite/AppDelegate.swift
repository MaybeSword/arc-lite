import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var browser: BrowserController?
    private var welcome: WelcomeWindow?
    /// URLs and files AppKit hands over before applicationDidFinishLaunching (launch by clicking a link).
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let cm = ConfigManager.shared
        cm.ensureDefaultFile()
        let diags = cm.reload()
        Log.write("launch: config \(ConfigManager.configFile.path), \(diags.count) problem(s)")
        buildMenu()
        let browser = BrowserController()
        self.browser = browser
        browser.showWindow()
        for u in CLI.urlsToOpen() + pendingURLs { browser.openTab(url: u) }
        pendingURLs = []
        installMeasurementSignals()
        if WelcomeWindow.shouldShow {
            let welcome = WelcomeWindow(browser: browser)
            self.welcome = welcome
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

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { browser?.showWindow() }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let browser else { pendingURLs += urls; return }
        for u in urls { browser.openTab(url: u) }
        // A link clicked in another app after the window was closed must not open into a hidden window,
        // and the window that got the tab comes to the front (the tab opens in the last-used window).
        if !browser.isWindowVisible { browser.showWindow() } else { browser.window.makeKeyAndOrderFront(nil) }
    }

    private func buildMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            item.submenu = m
            main.addItem(item)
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
            item("Hide ArcLite", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit ArcLite", #selector(NSApplication.terminate(_:)), "q"),
        ])
        let newWindow = item("New Window", #selector(newWindow))
        newWindow.target = self
        let closeWindow = item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift])
        sub("File", [newWindow, .separator(), closeWindow])
        sub("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        sub("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            item("Toggle Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        NSApp.mainMenu = main
    }

    @objc private func showAbout() {
        let credits = NSAttributedString(
            string: "A small browser for macOS with Spaces, a sidebar and one config file. Built on WebKit. MIT License.",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .applicationName: "ArcLite"])
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openConfig() { ConfigManager.shared.openInEditor() }
    @objc private func openSettings() { browser?.showSettings() }
    @objc private func newWindow() { browser?.newWindow() }
    @objc private func reloadConfig() { ConfigManager.shared.reload(manual: true) }
    @objc private func makeDefaultBrowser() { DefaultBrowser.userRequestedMakeDefault() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(makeDefaultBrowser) { return DefaultBrowser.canSet && !DefaultBrowser.isDefault }
        return true
    }
}
