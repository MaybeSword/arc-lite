import WebKit
import JavaScriptCore
import XCTest
@testable import ArcLite

final class SitePermissionsTests: XCTestCase {
    func testOnlySecureOrLoopbackOriginsCanRequestPermissions() {
        XCTAssertNil(SitePermissions.origin(scheme: "file", host: "example.com", port: 0))
        XCTAssertNil(SitePermissions.origin(scheme: "https", host: "", port: 0))
        XCTAssertNil(SitePermissions.origin(scheme: "http", host: "localhost.example", port: 80))
        XCTAssertEqual(SitePermissions.origin(scheme: "http", host: "::1", port: 3000), "http://[::1]:3000")
    }

    func testOriginLeavesOutDefaultPorts() {
        XCTAssertEqual(SitePermissions.origin(scheme: "HTTPS", host: "Meet.Google.com", port: 0), "https://meet.google.com")
        XCTAssertEqual(SitePermissions.origin(scheme: "https", host: "a.com", port: 443), "https://a.com")
        XCTAssertEqual(SitePermissions.origin(scheme: "http", host: "localhost", port: 3000), "http://localhost:3000")
        XCTAssertEqual(SitePermissions.origin(of: URL(string: "https://app.zoom.us:8443/wc/join")!), "https://app.zoom.us:8443")
        XCTAssertNil(SitePermissions.origin(of: URL(string: "about:blank")!))
    }

    func testCameraAndMicrophoneNeedBoth() {
        var p = SitePermissions()
        let o = "https://meet.google.com"
        XCTAssertNil(p.decision(for: o, [.camera, .microphone]))
        p.set(true, for: o, [.microphone])
        XCTAssertEqual(p.decision(for: o, [.microphone]), true)
        XCTAssertNil(p.decision(for: o, [.camera, .microphone]), "camera was never asked")
        p.set(false, for: o, [.camera])
        XCTAssertEqual(p.decision(for: o, [.camera, .microphone]), false, "one denial denies the pair")
        p.set(true, for: o, [.camera, .microphone])
        XCTAssertEqual(p.decision(for: o, [.camera, .microphone]), true)
        XCTAssertNil(p.decision(for: "https://discord.com", [.camera]), "answers are per origin")
        XCTAssertNil(p.decision(for: o, []))
    }

    func testOnlyNotificationAnswersAreSaved() throws {
        var p = SitePermissions()
        p.set(true, for: "https://mail.google.com", [.notifications, .camera])
        p.set(false, for: "https://spam.example", [.notifications])
        p.set(true, for: "https://maps.example", [.geolocation])
        let saved = p.persistentPart
        XCTAssertEqual(saved.decision(for: "https://mail.google.com", [.notifications]), true)
        XCTAssertNil(saved.decision(for: "https://mail.google.com", [.camera]))
        XCTAssertEqual(saved.decision(for: "https://spam.example", [.notifications]), false)
        XCTAssertNil(saved.answers["https://maps.example"])

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("perm-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        JSONFile.save(saved, to: file)
        XCTAssertEqual(JSONFile.load(SitePermissions.self, from: file), saved)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("\"notifications\" : true"), "keys are readable names: \(text)")
    }

    func testPromptText() {
        XCTAssertEqual(SitePermissions.prompt(host: "meet.google.com", [.camera, .microphone]),
                       "meet.google.com wants to use your camera and microphone.")
        XCTAssertEqual(SitePermissions.prompt(host: "maps.apple.com", [.geolocation]), "maps.apple.com wants to use your location.")
        XCTAssertEqual(SitePermissions.prompt(host: "x.com", [.notifications]), "x.com wants to show notifications.")
    }
}

final class ZoomMemoryTests: XCTestCase {
    func testLevelsPerHostIgnoringWWW() {
        var z = ZoomMemory()
        z.set(1.25, for: URL(string: "https://www.youtube.com/watch?v=1"))
        XCTAssertEqual(z.level(for: URL(string: "https://youtube.com/")), 1.25)
        XCTAssertEqual(z.level(for: URL(string: "https://github.com/")), 1)
        XCTAssertEqual(z.level(for: nil), 1)
        z.set(1.0, for: URL(string: "https://youtube.com"))
        XCTAssertTrue(z.levels.isEmpty, "100% is the default and is not stored")
    }

    func testStepRoundsAndClamps() {
        XCTAssertEqual(ZoomMemory.step(1, by: 0.1, min: 0.3, max: 3), 1.1)
        // 0.1 + 0.2 floating point noise must not accumulate.
        var z = 1.0
        for _ in 0..<3 { z = ZoomMemory.step(z, by: 0.1, min: 0.3, max: 3) }
        XCTAssertEqual(z, 1.3)
        XCTAssertEqual(ZoomMemory.step(2.95, by: 0.1, min: 0.3, max: 3), 3)
        XCTAssertEqual(ZoomMemory.step(0.35, by: -0.1, min: 0.3, max: 3), 0.3)
    }
}

final class PageToolsDelegateTests: XCTestCase {
    /// WebKit finds these through respondsToSelector:, so they must be visible to Objective-C.
    func testDelegateHooksAreExposed() {
        for sel in [
            "webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:",
            "_webView:requestDisplayCapturePermissionForOrigin:initiatedByFrame:withSystemAudio:decisionHandler:",
            "_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:",
            "_webView:requestNotificationPermissionForSecurityOrigin:decisionHandler:",
            "_webView:printFrame:",
            "webView:didCommitNavigation:",
        ] {
            XCTAssertTrue(BrowserController.instancesRespond(to: NSSelectorFromString(sel)), sel)
        }
    }

    func testPictureInPicturePreferenceIsSet() {
        let cfg = WKWebViewConfiguration()
        BrowserController.setPrivatePreference(cfg.preferences, "allowsPictureInPictureMediaPlayback", true)
        XCTAssertEqual(cfg.preferences.value(forKey: "allowsPictureInPictureMediaPlayback") as? Bool, true)
        // An unknown key is ignored instead of crashing.
        BrowserController.setPrivatePreference(cfg.preferences, "noSuchPreferenceForArcLite", true)
    }
}

final class WebNotificationsTests: XCTestCase {
    private final class Loader: NSObject, WKNavigationDelegate {
        var done: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?() }
    }

    private func page(origin: String, saved: SitePermissions, bridge: WebNotifications) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        bridge.install(on: cfg, permissions: saved)
        if ProcessInfo.processInfo.environment["ARCLITE_HEADLESS"] == "1" {
            let page = ScriptPage(frame: .zero, configuration: cfg)
            page.start(URL(string: origin)!, bridge: bridge)
            return page
        }
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: cfg)
        let loader = Loader()
        let loaded = expectation(description: "loaded")
        loader.done = { loaded.fulfill() }
        wv.navigationDelegate = loader
        wv.loadHTMLString("<p>hi</p>", baseURL: URL(string: origin))
        wait(for: [loaded], timeout: 10)
        wv.navigationDelegate = nil
        return wv
    }

    private func run(_ js: String, in wv: WKWebView) throws -> Any? {
        if let page = wv as? ScriptPage { return try page.run(js) }
        let e = expectation(description: js)
        var out: Result<Any, Error>?
        wv.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { out = $0; e.fulfill() }
        wait(for: [e], timeout: 10)
        return try out?.get()
    }

    func testPermissionStateAndRequest() throws {
        var saved = SitePermissions()
        saved.set(true, for: "https://mail.example", [.notifications])
        saved.set(false, for: "https://nag.example", [.notifications])
        let bridge = WebNotifications()
        var asked: [String] = []
        bridge.askPermission = { key, _, _, reply in asked.append(key); reply(true) }
        bridge.permission = { _, _ in nil }

        XCTAssertEqual(try run("return Notification.permission", in: page(origin: "https://mail.example/", saved: saved, bridge: bridge)) as? String, "granted")
        XCTAssertEqual(try run("return Notification.permission", in: page(origin: "https://nag.example/", saved: saved, bridge: bridge)) as? String, "denied")

        let fresh = page(origin: "https://chat.example/", saved: saved, bridge: bridge)
        XCTAssertEqual(try run("return Notification.permission", in: fresh) as? String, "default")
        XCTAssertEqual(try run("return (await navigator.permissions.query({name: 'notifications'})).state", in: fresh) as? String, "prompt")
        XCTAssertEqual(try run("return await Notification.requestPermission()", in: fresh) as? String, "granted")
        XCTAssertEqual(asked, ["https://chat.example"])
        XCTAssertEqual(try run("return Notification.permission", in: fresh) as? String, "granted")
    }

    func testResetChangesLiveNotificationPermission() throws {
        let bridge = WebNotifications()
        var saved = SitePermissions()
        saved.set(false, for: "https://mail.example", [.notifications])
        let view = page(origin: "https://mail.example/", saved: saved, bridge: bridge)
        bridge.didCommit(view)
        XCTAssertEqual(try run("return Notification.permission", in: view) as? String, "denied")
        bridge.updatePermissions(SitePermissions())
        XCTAssertEqual(try run("return Notification.permission", in: view) as? String, "denied")
        bridge.updatePermissions(SitePermissions(), privateStore: view.configuration.websiteDataStore)
        XCTAssertEqual(try run("return Notification.permission", in: view) as? String, "default")
        bridge.askPermission = { _, _, _, reply in reply(true) }
        XCTAssertEqual(try run("return await Notification.requestPermission()", in: view) as? String, "granted")
    }

    func testShowWithoutPermissionFiresError() throws {
        let bridge = WebNotifications()
        bridge.permission = { _, _ in false }
        var stale = SitePermissions()
        stale.set(true, for: "https://chat.example", [.notifications])
        let wv = page(origin: "https://chat.example/", saved: stale, bridge: bridge)
        // The page thinks it may (saved state is stale), but native code checks the origin again.
        let r = try run("""
            return await new Promise(r => { const n = new Notification('hi', {body: 'there'});
              n.onshow = () => r('show'); n.onerror = () => r('error'); });
            """, in: wv) as? String
        XCTAssertEqual(r, "error")
    }

    func testScriptCarriesSavedAnswersAsJSON() {
        let s = WebNotifications.script(granted: ["https://a.example": "granted"])
        XCTAssertTrue(s.contains(#"{"https:\/\/a.example":"granted"}"#) || s.contains(#"{"https://a.example":"granted"}"#), s)
    }
}

/// Exercise the installed script and native reply handler in process when
/// WebKit cannot start its content process. Desktop runs use WKWebView above.
private final class ScriptPage: WKWebView {
    private let context = JSContext()!
    private var address: URL?
    override var url: URL? { address }

    func start(_ url: URL, bridge: WebNotifications) {
        address = url
        let origin = SitePermissions.origin(of: url)!
        context.setObject(origin, forKeyedSubscript: "pageOrigin" as NSString)
        let send: @convention(block) (JSValue, JSValue, JSValue) -> Void = { [weak self] message, resolve, reject in
            guard let self, let body = message.toDictionary() as? [String: Any] else { return }
            bridge.handle(body, in: self, mainFrame: true, scheme: url.scheme!, host: url.host!, port: url.port ?? 0) { value, error in
                if let error { reject.call(withArguments: [error]) }
                else { resolve.call(withArguments: [value ?? NSNull()]) }
            }
        }
        context.setObject(send, forKeyedSubscript: "sendNative" as NSString)
        context.evaluateScript("""
            var window = globalThis, location = {origin: pageOrigin}, navigator = {permissions:{query(){}}};
            class Event { constructor(type) { this.type = type } }
            class EventTarget { dispatchEvent() {} }
            var setTimeout = f => Promise.resolve().then(f);
            var webkit = {messageHandlers:{arcliteNotify:{
                postMessage: body => new Promise((ok, fail) => sendNative(body, ok, fail))
            }}};
            """)
        for script in configuration.userContentController.userScripts {
            context.evaluateScript(script.source)
            XCTAssertNil(context.exception)
        }
    }

    override func refreshNotificationPermission(origin: String, state: String) {
        guard origin == address.flatMap(SitePermissions.origin(of:)) else { return }
        context.objectForKeyedSubscript("__arclitePermissionChanged")?.call(withArguments: [state])
    }

    func run(_ js: String) throws -> Any? {
        context.evaluateScript("globalThis.answer = undefined; (async () => { " + js + " })().then(v => answer = v, e => answer = String(e))")
        XCTAssertNil(context.exception)
        return try XCTUnwrap(context.objectForKeyedSubscript("answer")?.toObject())
    }
}
