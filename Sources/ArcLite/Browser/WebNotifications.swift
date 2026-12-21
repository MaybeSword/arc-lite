import AppKit
import UserNotifications
import WebKit

/// Web notifications (`new Notification(...)`, as Gmail, Calendar, Slack and Discord use) shown as
/// macOS notifications. WKWebView has no public way to display them, so a small script replaces
/// `window.Notification` in each page's main frame and posts to native code, which checks the
/// origin's permission and hands the notification to Notification Center. Clicking one brings its
/// tab forward and fires the page's click handler. Service worker notifications
/// (`registration.showNotification`, Web Push) are not covered.
final class WebNotifications: NSObject, WKScriptMessageHandlerWithReply, UNUserNotificationCenterDelegate {
    static let handlerName = "arcliteNotify"
    private static let marker = "/*arclite-notifications*/"
    private let views = NSHashTable<WKWebView>.weakObjects()
    private let controllers = NSMapTable<WKUserContentController, WKWebsiteDataStore>.weakToWeakObjects()

    /// Asks whether the page may notify; the reply is "granted", "denied" or "default".
    var askPermission: ((_ originKey: String, _ host: String, _ webView: WKWebView, _ reply: @escaping (Bool) -> Void) -> Void)?
    /// The saved answer for an origin (nil = never asked).
    var permission: ((_ originKey: String, _ view: WKWebView) -> Bool?)?
    /// Brings the tab or Peek showing `webView` forward.
    var focus: ((WKWebView) -> Void)?

    private struct Registration {
        weak var webView: WKWebView?
        let origin: String
        let pageID: String
        let tag: String
    }
    // The system id is generated locally. Page-supplied ids are scoped to one document.
    private var shown: [String: Registration] = [:]

    func didCommit(_ webView: WKWebView) {
        views.add(webView)
        shown = shown.filter { $0.value.webView != nil && $0.value.webView !== webView }
    }

    /// UNUserNotificationCenter needs an app bundle; a bare `swift run` binary crashes on it.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil || Bundle.main.bundleURL.pathExtension != "app" ? nil : .current()
    }

    func install(on cfg: WKWebViewConfiguration, permissions: SitePermissions) {
        let ucc = cfg.userContentController
        controllers.setObject(cfg.websiteDataStore, forKey: ucc)
        replaceScript(on: ucc, permissions: permissions)
        ucc.removeScriptMessageHandler(forName: Self.handlerName, contentWorld: .page)
        ucc.addScriptMessageHandler(WeakReplyHandler(self), contentWorld: .page, name: Self.handlerName)
    }

    /// Replace only our script so future navigations and existing documents agree.
    func updatePermissions(_ permissions: SitePermissions, privateStore: WKWebsiteDataStore? = nil) {
        func matches(_ store: WKWebsiteDataStore) -> Bool {
            privateStore.map { $0 === store } ?? store.isPersistent
        }
        for case let controller as WKUserContentController in controllers.keyEnumerator() {
            guard let store = controllers.object(forKey: controller), matches(store) else { continue }
            replaceScript(on: controller, permissions: permissions)
        }
        for view in views.allObjects where matches(view.configuration.websiteDataStore) {
            guard let key = view.url.flatMap(SitePermissions.origin(of:)) else { continue }
            let state = permissions.decision(for: key, [.notifications]).map { $0 ? "granted" : "denied" } ?? "default"
            view.refreshNotificationPermission(origin: key, state: state)
        }
    }

    private func replaceScript(on ucc: WKUserContentController, permissions: SitePermissions) {
        var granted: [String: String] = [:]
        for (origin, a) in permissions.answers { if let v = a[.notifications] { granted[origin] = v ? "granted" : "denied" } }
        let keep = ucc.userScripts.filter { !$0.source.hasPrefix(Self.marker) }
        if keep.count != ucc.userScripts.count {
            ucc.removeAllUserScripts()
            for script in keep { ucc.addUserScript(script) }
        }
        ucc.addUserScript(WKUserScript(source: Self.script(granted: granted), injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    /// The replacement Notification class. `granted` maps origins to their saved answer.
    static func script(granted: [String: String]) -> String {
        let json = (try? String(data: JSONSerialization.data(withJSONObject: granted, options: [.sortedKeys]), encoding: .utf8)) ?? "{}"
        return """
        \(marker)
        (() => {
          const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName);
          if (!h) return;
          let perm = (\(json))[location.origin] || 'default';
          const live = new Map();
          const fire = (n, type) => { const e = new Event(type, {cancelable: true}); n.dispatchEvent(e);
            const f = n['on' + type]; if (typeof f === 'function') { try { f.call(n, e); } catch (x) { setTimeout(() => { throw x; }); } } };
          class Notification extends EventTarget {
            constructor(title, options = {}) {
              super();
              if (arguments.length === 0) throw new TypeError("Failed to construct 'Notification': 1 argument required");
              Object.assign(this, { title: String(title), body: String(options.body || ''), tag: String(options.tag || ''),
                icon: String(options.icon || ''), data: options.data === undefined ? null : options.data,
                silent: !!options.silent, requireInteraction: !!options.requireInteraction, dir: 'auto', lang: '',
                onclick: null, onshow: null, onclose: null, onerror: null });
              this._id = Math.random().toString(36).slice(2);
              if (perm !== 'granted') { setTimeout(() => fire(this, 'error')); return; }
              if (live.size >= 200) live.delete(live.keys().next().value);
              live.set(this._id, this);
              h.postMessage({ type: 'show', id: this._id, title: this.title, body: this.body, tag: this.tag, silent: this.silent })
                .catch(() => false).then(ok => { if (!ok) live.delete(this._id); fire(this, ok ? 'show' : 'error'); });
            }
            close() { if (live.delete(this._id)) { h.postMessage({ type: 'close', id: this._id }).catch(() => {}); fire(this, 'close'); } }
            static get permission() { return perm; }
            static get maxActions() { return 0; }
            static requestPermission(cb) {
              const p = h.postMessage({ type: 'request' }).then(r => (perm = r), () => perm);
              return p.then(r => { if (typeof cb === 'function') cb(r); return r; });
            }
          }
          Object.defineProperty(window, 'Notification', { value: Notification, writable: true, configurable: true });
          Object.defineProperty(window, '__arclitePermissionChanged', { value: state => { perm = state; } });
          Object.defineProperty(window, '__arcliteNotificationClicked', { value: id => {
            const n = live.get(id); if (n) { live.delete(id); fire(n, 'click'); } }, configurable: false });
          if (navigator.permissions && navigator.permissions.query) {
            const q = navigator.permissions.query.bind(navigator.permissions);
            navigator.permissions.query = d => (d && d.name === 'notifications')
              ? Promise.resolve({ state: perm === 'default' ? 'prompt' : perm, name: 'notifications', onchange: null,
                                  addEventListener() {}, removeEventListener() {} })
              : q(d);
          }
        })();
        """
    }

    /// Asks macOS for permission to post notifications (once; later calls are no-ops).
    func requestSystemAuthorization() {
        guard let center else { return }
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { ok, err in
            if !ok { Log.write("notifications: macOS permission not given \(err?.localizedDescription ?? "")") }
        }
    }

    /// Posts a local notification not tied to a page (Page Watch). No-op without an app bundle.
    func postLocalNotification(title: String, body: String) {
        guard let center else { return }
        center.delegate = self
        requestSystemAuthorization()
        let content = UNMutableNotificationContent()
        content.title = String(title.prefix(200))
        content.body = String(body.prefix(1000))
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { err in
            if let err { Log.write("notifications: could not post local notification: \(err.localizedDescription)") }
        }
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = m.body as? [String: Any], let wv = m.webView else {
            replyHandler(nil, "bad message"); return
        }
        let o = m.frameInfo.securityOrigin
        handle(body, in: wv, mainFrame: m.frameInfo.isMainFrame, scheme: o.protocol, host: o.host,
               port: o.port, replyHandler: replyHandler)
    }

    func handle(_ body: [String: Any], in wv: WKWebView, mainFrame: Bool, scheme: String, host: String,
                port: Int, replyHandler: @escaping (Any?, String?) -> Void) {
        guard mainFrame, let type = body["type"] as? String,
              let key = SitePermissions.origin(scheme: scheme, host: host, port: port),
              wv.url.flatMap(SitePermissions.origin(of:)) == key else {
            replyHandler(nil, "invalid origin"); return
        }
        switch type {
        case "request":
            guard let askPermission else { replyHandler("denied", nil); return }
            askPermission(key, host, wv) { [weak self] allowed in
                if allowed { self?.requestSystemAuthorization() }
                replyHandler(allowed ? "granted" : "denied", nil)
            }
        case "show":
            guard permission?(key, wv) == true, let center, let id = body["id"] as? String else { replyHandler(false, nil); return }
            center.delegate = self
            let content = UNMutableNotificationContent()
            content.title = String((body["title"] as? String ?? "").prefix(200))
            content.body = String((body["body"] as? String ?? "").prefix(1000))
            content.subtitle = host
            if (body["silent"] as? Bool) != true { content.sound = .default }
            let tag = String((body["tag"] as? String ?? "").prefix(256))
            if !tag.isEmpty, let previous = shown.first(where: { $0.value.origin == key && $0.value.tag == tag })?.key {
                center.removeDeliveredNotifications(withIdentifiers: [previous])
                shown[previous] = nil
            }
            shown = shown.filter { $0.value.webView != nil }
            guard id.count <= 128 else { replyHandler(false, nil); return }
            if shown.count >= 200, let stale = shown.keys.first { shown[stale] = nil }
            let identifier = UUID().uuidString
            shown[identifier] = Registration(webView: wv, origin: key, pageID: id, tag: tag)
            center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { [weak self] err in
                DispatchQueue.main.async {
                    if err != nil { self?.shown[identifier] = nil }
                    replyHandler(err == nil, nil)
                }
            }
        case "close":
            if let id = body["id"] as? String, let identifier = shown.first(where: {
                $0.value.webView === wv && $0.value.origin == key && $0.value.pageID == id
            })?.key {
                center?.removeDeliveredNotifications(withIdentifiers: [identifier])
                shown[identifier] = nil
            }
            replyHandler(nil, nil)
        default:
            replyHandler(nil, "unknown message")
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let identifier = response.notification.request.identifier
        DispatchQueue.main.async { [weak self] in
            defer { completionHandler() }
            guard let self, let entry = self.shown.removeValue(forKey: identifier),
                  let wv = entry.webView, wv.url.flatMap(SitePermissions.origin(of:)) == entry.origin,
                  self.permission?(entry.origin, wv) == true else { return }
            let id = entry.pageID
            NSApp.activate(ignoringOtherApps: true)
            self.focus?(wv)
            let arg = (try? String(data: JSONSerialization.data(withJSONObject: [id]), encoding: .utf8)) ?? "[]"
            wv.evaluateJavaScript("window.__arcliteNotificationClicked && window.__arcliteNotificationClicked(...\(arg))", in: nil, in: .page)
        }
    }
}

/// WKUserContentController retains its handlers; this breaks the cycle.
final class WeakReplyHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var target: WKScriptMessageHandlerWithReply?
    init(_ t: WKScriptMessageHandlerWithReply) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let target else { replyHandler(nil, "gone"); return }
        target.userContentController(c, didReceive: m, replyHandler: replyHandler)
    }
}

extension WKWebView {
    @objc dynamic func refreshNotificationPermission(origin: String, state: String) {
        callAsyncJavaScript("if(location.origin === origin) window.__arclitePermissionChanged?.(state)",
                            arguments: ["origin": origin, "state": state], in: nil, in: .page, completionHandler: nil)
    }
}
