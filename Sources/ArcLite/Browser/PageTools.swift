import AppKit
import WebKit

/// State for page tools: site permissions, per-host zoom, find, notifications.
/// BrowserController holds one; the behaviour lives in the extension below.
final class PageToolsState {
    final class SiteState {
        var permissions = SitePermissions()
        var zoom = ZoomMemory()
    }
    private let normal = SiteState()
    private let sessions = NSMapTable<WKWebsiteDataStore, SiteState>.weakToStrongObjects()

    func sites(_ store: WKWebsiteDataStore) -> SiteState {
        if store.isPersistent { return normal }
        if let state = sessions.object(forKey: store) { return state }
        let state = SiteState()
        sessions.setObject(state, forKey: store)
        return state
    }

    func resetPermissions() {
        normal.permissions.clear()
        savePermissions()
        for case let store as WKWebsiteDataStore in sessions.keyEnumerator() {
            sites(store).permissions.clear()
            notifications.updatePermissions(sites(store).permissions, privateStore: store)
        }
    }

    var lastFind = ""
    let notifications = WebNotifications()
    /// Permission prompts wait their turn: one sheet per window at a time.
    private var queue: [(@escaping () -> Void) -> Void] = []
    private var prompting = false
    private let permissionsFile: URL, zoomFile: URL

    init(directory: URL) {
        permissionsFile = directory.appendingPathComponent("site-permissions.json")
        zoomFile = directory.appendingPathComponent("zoom.json")
        normal.permissions = JSONFile.load(SitePermissions.self, from: permissionsFile) ?? SitePermissions()
        normal.zoom = JSONFile.load(ZoomMemory.self, from: zoomFile) ?? ZoomMemory()
    }

    func savePermissions() {
        JSONFile.save(normal.permissions.persistentPart, to: permissionsFile)
        notifications.updatePermissions(normal.permissions)
    }
    func saveZoom() { JSONFile.save(normal.zoom, to: zoomFile) }

    /// Runs `ask` when no other prompt is showing; it calls its argument when the user answered.
    func enqueue(_ ask: @escaping (@escaping () -> Void) -> Void) {
        queue.append(ask)
        next()
    }

    private func next() {
        guard !prompting, !queue.isEmpty else { return }
        prompting = true
        let ask = queue.removeFirst()
        ask { [weak self] in self?.prompting = false; self?.next() }
    }
}

extension BrowserController {
    /// Preferences every page web view gets (tabs and Peek; popups inherit their opener's).
    func configurePageTools(_ cfg: WKWebViewConfiguration) {
        cfg.preferences.isElementFullscreenEnabled = true
        // WKWebView turns Picture in Picture off by default; Safari has it on.
        Self.setPrivatePreference(cfg.preferences, "allowsPictureInPictureMediaPlayback", true)
        // Video may start on its own (YouTube autoplay, muted previews); WebKit's own rules still apply.
        cfg.mediaTypesRequiringUserActionForPlayback = []
        pageTools.notifications.install(on: cfg, permissions: pageTools.sites(cfg.websiteDataStore).permissions)
    }

    /// Sets a WKPreferences flag that has no public API, only when this WebKit has it.
    static func setPrivatePreference(_ p: WKPreferences, _ key: String, _ value: Bool) {
        let setter = "_set" + key.prefix(1).uppercased() + key.dropFirst() + ":"
        guard p.responds(to: NSSelectorFromString(setter)) else { return }
        p.setValue(value, forKey: key)
    }

    // MARK: Actions

    /// Page tool actions; false when `action` is not one of them.
    func performPageTool(_ action: String) -> Bool {
        let wv = current.peek?.webView ?? activeTab?.webView
        switch action {
        case "zoom-in", "zoom-out":
            guard let wv else { return true }
            let step = Double(config.cgFloat("zoom-step")) * (action == "zoom-in" ? 1 : -1)
            setZoom(ZoomMemory.step(Double(wv.pageZoom), by: step, min: Double(config.cgFloat("zoom-min")),
                                    max: Double(config.cgFloat("zoom-max"))), on: wv)
        case "zoom-reset": if let wv { setZoom(1, on: wv) }
        case "find-next", "find-previous":
            guard !pageTools.lastFind.isEmpty else { commandBar.show(newTab: false, find: true); return true }
            find(pageTools.lastFind, backwards: action == "find-previous")
        case "full-page-screenshot": if let wv { captureFullPage(wv) }
        case "print": if let wv { printPage(wv) }
        case "web-inspector": if let wv { showInspector(wv) }
        case "view-source": if let wv { viewSource(wv) }
        default: return false
        }
        return true
    }

    private func setZoom(_ level: Double, on wv: WKWebView) {
        wv.pageZoom = CGFloat(level)
        pageTools.sites(wv.configuration.websiteDataStore).zoom.set(level, for: wv.url)
        if PrivateBrowsing.savesZoom(isPrivate: !wv.configuration.websiteDataStore.isPersistent) { pageTools.saveZoom() }
        if let k = ZoomMemory.key(for: wv.url) { showNotice("\(k): \(Int((level * 100).rounded()))%") }
    }

    /// Restores the saved zoom of the page's host; called when a navigation commits.
    func applySavedZoom(_ wv: WKWebView) {
        let level = CGFloat(pageTools.sites(wv.configuration.websiteDataStore).zoom.level(for: wv.url))
        if abs(wv.pageZoom - level) > 0.001 { wv.pageZoom = level }
    }

    func find(_ q: String, backwards: Bool) {
        guard let wv = current.peek?.webView ?? activeTab?.webView, !q.isEmpty else { return }
        pageTools.lastFind = q
        let cfg = WKFindConfiguration()
        cfg.wraps = true
        cfg.backwards = backwards
        wv.find(q, configuration: cfg) { [weak self] r in
            if !r.matchFound { self?.showNotice("No matches for “\(q)”") }
        }
    }

    func printPage(_ wv: WKWebView) {
        let window = wv.window ?? self.window
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let op = wv.printOperation(with: info)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        // Without a frame the operation prints blank pages.
        op.view?.frame = wv.bounds
        op.jobTitle = wv.title ?? ""
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    /// Opens the Web Inspector for the page (needs developer-extras, which is on by default).
    func showInspector(_ wv: WKWebView) {
        guard config.bool("developer-extras") else {
            showNotice("Turn on developer-extras in the config to use the Web Inspector"); return
        }
        wv.isInspectable = true
        guard wv.responds(to: NSSelectorFromString("_inspector")),
              let inspector = wv.value(forKey: "_inspector") as? NSObject,
              inspector.responds(to: NSSelectorFromString("show")) else {
            showNotice("Right-click the page and choose Inspect Element"); return
        }
        inspector.perform(NSSelectorFromString("show"))
    }

    /// Shows the page's HTML as the server sent it (fetched again with the page's cookies) in a Peek card.
    func viewSource(_ wv: WKWebView) {
        guard let url = wv.url, ["http", "https"].contains(url.scheme ?? "") else {
            showNotice("No source to show for this page"); return
        }
        let js = "const r = await fetch(location.href, {credentials: 'include', cache: 'force-cache'}); return await r.text();"
        wv.callAsyncJavaScript(js, arguments: [:], in: nil, in: .defaultClient) { [weak self] result in
            guard let self else { return }
            let text: String
            switch result {
            case .success(let v as String): text = v
            default:
                // A blocked fetch (CSP connect-src) falls back to the live DOM.
                wv.evaluateJavaScript("document.documentElement.outerHTML", in: nil, in: .defaultClient) { [weak self] r in
                    if case .success(let v as String) = r { self?.showSource(v, of: url) }
                }
                return
            }
            self.showSource(text, of: url)
        }
    }

    private func showSource(_ text: String, of url: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ArcLite-source", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = (url.host ?? "page").replacingOccurrences(of: "/", with: "_")
        let file = dir.appendingPathComponent("view-source \(name).txt")
        do { try text.write(to: file, atomically: true, encoding: .utf8) } catch { showNotice("Couldn't show the source"); return }
        showPeek(nil, in: activeSpace, url: file)
    }

    // MARK: Permissions

    /// Asks the user (once per origin and kind per session) and reports the answer.
    func askPermission(_ kinds: [SitePermission], origin: WKSecurityOrigin, in webView: WKWebView,
                       decide: @escaping (Bool) -> Void) {
        guard let key = SitePermissions.origin(scheme: origin.protocol, host: origin.host, port: origin.port) else { decide(false); return }
        askPermission(kinds, originKey: key, host: origin.host, in: webView, decide: decide)
    }

    func askPermission(_ kinds: [SitePermission], originKey key: String, host: String, in webView: WKWebView,
                       decide: @escaping (Bool) -> Void) {
        guard webView.url.flatMap(SitePermissions.origin(of:)) == key else { decide(false); return }
        let store: WKWebsiteDataStore = webView.configuration.websiteDataStore
        let sites = pageTools.sites(store)
        if let d = sites.permissions.decision(for: key, kinds) { decide(d); return }
        pageTools.enqueue { [weak self, weak webView] done in
            guard let self, let webView, webView.url.flatMap(SitePermissions.origin(of:)) == key else { decide(false); done(); return }
            // Answered while this prompt waited (two frames asking at once).
            if let d = sites.permissions.decision(for: key, kinds) { decide(d); done(); return }
            let a = NSAlert()
            a.messageText = SitePermissions.prompt(host: host, kinds)
            a.informativeText = kinds.allSatisfy(SitePermissions.persistent.contains)
                ? "ArcLite remembers your answer. Reset it with “Reset Site Permissions” in the command bar."
                : "ArcLite remembers your answer until you quit."
            a.addButton(withTitle: "Allow")
            a.addButton(withTitle: "Don’t Allow")
            let finish: (NSApplication.ModalResponse) -> Void = { r in
                guard webView.url.flatMap(SitePermissions.origin(of:)) == key else { decide(false); done(); return }
                let allowed = r == .alertFirstButtonReturn
                sites.permissions.set(allowed, for: key, kinds)
                if kinds.contains(where: SitePermissions.persistent.contains),
                   PrivateBrowsing.savesPermissions(isPrivate: !webView.configuration.websiteDataStore.isPersistent) {
                    self.pageTools.savePermissions()
                } else if !store.isPersistent && kinds.contains(.notifications) {
                    self.pageTools.notifications.updatePermissions(sites.permissions, privateStore: store)
                }
                decide(allowed)
                done()
            }
            if let w = webView.window ?? self.windows.first?.window, w.attachedSheet == nil {
                a.beginSheetModal(for: w, completionHandler: finish)
            } else {
                finish(a.runModal())
            }
        }
    }

    func resetSitePermissions() {
        pageTools.resetPermissions()
        showNotice("Site permissions reset")
    }
}

// MARK: WKUIDelegate (public and WebKit's private hooks)

extension BrowserController {
    /// Camera and microphone: Meet, Zoom, Discord and the like. macOS also asks once per app.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard frame.isMainFrame else { decisionHandler(.deny); return }
        let kinds: [SitePermission]
        switch type {
        case .camera: kinds = [.camera]
        case .microphone: kinds = [.microphone]
        case .cameraAndMicrophone: kinds = [.camera, .microphone]
        @unknown default: kinds = [.camera, .microphone]
        }
        askPermission(kinds, origin: origin, in: webView) { decisionHandler($0 ? .grant : .deny) }
    }

    /// Screen sharing (getDisplayMedia). WebKit asks this private hook; the answer picks the system
    /// picker for a screen (1) or a window (2), 0 denies. Asked every time, like Safari.
    @objc(_webView:requestDisplayCapturePermissionForOrigin:initiatedByFrame:withSystemAudio:decisionHandler:)
    func webView(_ webView: WKWebView, requestDisplayCaptureFor origin: WKSecurityOrigin, frame: WKFrameInfo,
                 withSystemAudio: Bool, decisionHandler: @escaping (Int) -> Void) {
        guard frame.isMainFrame, let key = SitePermissions.origin(scheme: origin.protocol, host: origin.host, port: origin.port)
        else { decisionHandler(0); return }
        pageTools.enqueue { [weak self, weak webView] done in
            guard let self, let webView, webView.url.flatMap(SitePermissions.origin(of:)) == key else { decisionHandler(0); done(); return }
            let a = NSAlert()
            a.messageText = "\(origin.host) wants to share your screen."
            a.informativeText = "Choose what to share next. macOS asks for Screen Recording access the first time."
            a.addButton(withTitle: "Share Screen…")
            a.addButton(withTitle: "Share Window…")
            a.addButton(withTitle: "Don’t Allow")
            let finish: (NSApplication.ModalResponse) -> Void = { r in
                guard webView.url.flatMap(SitePermissions.origin(of:)) == key else { decisionHandler(0); done(); return }
                decisionHandler(r == .alertFirstButtonReturn ? 1 : r == .alertSecondButtonReturn ? 2 : 0)
                done()
            }
            if let w = webView.window ?? self.windows.first?.window, w.attachedSheet == nil {
                a.beginSheetModal(for: w, completionHandler: finish)
            } else { finish(a.runModal()) }
        }
    }

    /// Geolocation. Without this private hook WebKit denies every request.
    @objc(_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func webView(_ webView: WKWebView, requestGeolocationFor origin: WKSecurityOrigin, frame: WKFrameInfo,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard frame.isMainFrame else { decisionHandler(.deny); return }
        askPermission([.geolocation], origin: origin, in: webView) { [weak self, weak webView] allowed in
            guard allowed, let self else { decisionHandler(.deny); return }
            // The site is allowed; macOS must also allow ArcLite, or the request fails without a word.
            self.locationAccess.ensure { ok in
                decisionHandler(ok ? .grant : .deny)
                if !ok { self.locationAccess.explain(in: webView?.window) }
            }
        }
    }

    /// WebKit's own Notification permission request (the shim in WebNotifications normally answers first).
    @objc(_webView:requestNotificationPermissionForSecurityOrigin:decisionHandler:)
    func webView(_ webView: WKWebView, requestNotificationPermissionFor origin: WKSecurityOrigin,
                 decisionHandler: @escaping (Bool) -> Void) {
        askPermission([.notifications], origin: origin, in: webView) { [weak self] allowed in
            if allowed { self?.pageTools.notifications.requestSystemAuthorization() }
            decisionHandler(allowed)
        }
    }

    /// window.print(). WebKit ignores it unless the delegate handles this.
    @objc(_webView:printFrame:)
    func webView(_ webView: WKWebView, printFrame: AnyObject?) {
        printPage(webView)
    }

    /// Per-host zoom follows navigations to other sites.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        pageTools.notifications.didCommit(webView)
        applySavedZoom(webView)
        tab(for: webView)?.0.scroll.didCommit()
    }
}

extension BrowserController {
    /// Connects web notifications to the permission store and the tabs.
    func wirePageTools() {
        let n = pageTools.notifications
        n.permission = { [weak self] key, view in self?.pageTools.sites(view.configuration.websiteDataStore).permissions.decision(for: key, [.notifications]) }
        n.askPermission = { [weak self] key, host, wv, reply in
            guard let self else { reply(false); return }
            self.askPermission([.notifications], originKey: key, host: host, in: wv, decide: reply)
        }
        n.focus = { [weak self] wv in
            guard let self else { return }
            if let t = self.allSpaces.lazy.flatMap(\.allTabs).first(where: { $0.webView === wv }) { self.select(t) }
            (wv.window ?? self.window).makeKeyAndOrderFront(nil)
        }
    }
}
