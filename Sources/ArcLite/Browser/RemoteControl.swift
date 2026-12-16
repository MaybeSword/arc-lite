import AppKit
import Network
import WebKit

// Lets scripts and coding agents (Claude Code, Codex) drive ArcLite, like Playwright drives its own
// browsers. Off unless `remote-control = true`.
//
// Safety:
// - It listens on 127.0.0.1 only, so nothing else on the network can reach it.
// - Every request needs a random token. The token changes at each start and is written, with the
//   port, to remote-control.json next to the config, readable only by this Mac user.
// - Requests that carry an Origin header (any web page) or a Host other than 127.0.0.1/localhost
//   are refused, so a page in any browser can't reach it, even by DNS rebinding.
// - It opens only http, https and about: pages, never local files.
//
// Anything holding the token can act as you on every site you're signed in to. Only turn it on
// when you use it.

/// One JSON request, `{"method": "...", "params": {...}}`, POSTed to /rpc.
struct RemoteRequest: Decodable {
    let method: String
    let params: [String: JSONValue]?
}

/// Minimal JSON value for request parameters.
enum JSONValue: Decodable, Equatable {
    case string(String), number(Double), bool(Bool), null, array([JSONValue]), object([String: JSONValue])

    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
        default: return nil
        }
    }
    var number: Double? { if case .number(let n) = self { return n }; return string.flatMap(Double.init) }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
}

struct RemoteError: Error { let message: String; init(_ m: String) { message = m } }

/// The parts of the HTTP layer that are pure, so they are unit tested.
enum RemoteHTTP {
    struct Request { var method: String; var path: String; var headers: [String: String]; var body: Data }

    /// Parses one HTTP/1.1 request. nil means more bytes are needed; throws if it can never be valid.
    static func parse(_ data: Data, maxBody: Int = 1 << 20) throws -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 16 << 10 { throw RemoteError("headers too large") }
            return nil
        }
        guard let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { throw RemoteError("bad headers") }
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ")
        guard start.count == 3 else { throw RemoteError("bad request line") }
        var headers: [String: String] = [:]
        for l in lines {
            guard let i = l.firstIndex(of: ":") else { continue }
            headers[l[..<i].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? -1
        guard length >= 0, length <= maxBody else { throw RemoteError("body too large") }
        let bodyStart = end.upperBound
        guard data.count - bodyStart >= length else { return nil }
        return Request(method: String(start[0]), path: String(start[1]), headers: headers,
                       body: data.subdata(in: bodyStart..<(bodyStart + length)))
    }

    /// Why a request is refused, or nil to accept it.
    static func refusal(_ r: Request, token: String, port: UInt16) -> (Int, String)? {
        if r.headers["origin"] != nil { return (403, "requests from web pages are refused") }
        let hosts = ["127.0.0.1:\(port)", "localhost:\(port)"]
        guard let host = r.headers["host"]?.lowercased(), hosts.contains(host) else { return (403, "bad Host header") }
        guard r.method == "POST", r.path == "/rpc" else { return (404, "POST /rpc") }
        let given = Array((r.headers["authorization"] ?? "").utf8), want = Array("Bearer \(token)".utf8)
        var diff = given.count == want.count ? 0 : 1
        for (a, b) in zip(given, want) { diff |= Int(a ^ b) }
        return diff == 0 ? nil : (401, "wrong or missing token")
    }

    static func response(_ status: Int, _ json: Any) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: json, options: [.fragmentsAllowed])) ?? Data("null".utf8)
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found"][status] ?? "Error"
        var d = Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        d.append(body)
        return d
    }

    /// http, https and about: only; a bare host gets https.
    static func pageURL(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let withScheme = t.contains("://") || t.hasPrefix("about:") ? t : "https://" + t
        guard let u = URL(string: withScheme), let s = u.scheme?.lowercased(), ["http", "https", "about"].contains(s) else { return nil }
        if s != "about" && (u.host ?? "").isEmpty { return nil }
        return u
    }
}

/// Where the running app tells clients its port and token.
enum RemoteControlFile {
    static var url: URL { ConfigManager.configFile.deletingLastPathComponent().appendingPathComponent("remote-control.json") }

    static func write(port: UInt16, token: String) {
        let json = try? JSONSerialization.data(withJSONObject: ["port": Int(port), "token": token, "pid": Int(getpid())])
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: url.path, contents: json, attributes: [.posixPermissions: 0o600])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func remove() { try? FileManager.default.removeItem(at: url) }
}

@MainActor
final class RemoteControl {
    static let shared = RemoteControl()
    weak var browser: BrowserController?
    private var listener: NWListener?
    private var token = ""
    private var port: UInt16 = 0

    func update(enabled: Bool, port wanted: Int) {
        if !enabled { stop(); return }
        if listener != nil && Int(port) == wanted { return }
        stop()
        start(port: UInt16(clamping: max(1024, min(65535, wanted))))
    }

    private func start(port p: UInt16) {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return }
        token = bytes.map { String(format: "%02x", $0) }.joined()
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: p)!)
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params) else {
            Log.write("remote control: can't listen on 127.0.0.1:\(p)")
            browser?.showNotice("Remote control couldn’t start: port \(p) is in use. Set remote-control-port.")
            return
        }
        l.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
        l.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                if case .ready = state {
                    self.port = p
                    RemoteControlFile.write(port: p, token: self.token)
                    Log.write("remote control: on, 127.0.0.1:\(p)")
                } else if case .failed(let e) = state {
                    Log.write("remote control: stopped: \(e)")
                    self.browser?.showNotice("Remote control stopped: \(e.localizedDescription)")
                    self.stop()
                }
            }
        }
        listener = l
        l.start(queue: .main)
    }

    func stop() {
        guard let l = listener else { return }
        l.cancel()
        listener = nil
        token = ""
        RemoteControlFile.remove()
        Log.write("remote control: off")
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: .main)
        receive(c, Data())
        // A client that never finishes its request is dropped.
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { c.cancel() }
    }

    private func receive(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                var buf = buffer
                if let data { buf.append(data) }
                do {
                    if let req = try RemoteHTTP.parse(buf) { self.handle(req, on: c); return }
                } catch { self.send(c, 400, ["error": (error as? RemoteError)?.message ?? "bad request"]); return }
                if done || error != nil { c.cancel() } else { self.receive(c, buf) }
            }
        }
    }

    private func send(_ c: NWConnection, _ status: Int, _ json: Any) {
        c.send(content: RemoteHTTP.response(status, json), completion: .contentProcessed { _ in c.cancel() })
    }

    private func handle(_ r: RemoteHTTP.Request, on c: NWConnection) {
        if let (status, why) = RemoteHTTP.refusal(r, token: token, port: port) {
            Log.write("remote control: refused (\(why))")
            send(c, status, ["error": why]); return
        }
        guard let req = try? JSONDecoder().decode(RemoteRequest.self, from: r.body) else {
            send(c, 400, ["error": "body must be {\"method\": ..., \"params\": {...}}"]); return
        }
        guard let browser else { send(c, 400, ["error": "no browser window"]); return }
        Log.write("remote control: \(req.method)")
        Task { @MainActor in
            do { self.send(c, 200, ["result": try await browser.remote(req.method, req.params ?? [:])]) }
            catch { self.send(c, 200, ["error": (error as? RemoteError)?.message ?? error.localizedDescription]) }
        }
    }
}

// MARK: Commands

@MainActor
extension BrowserController {
    private func tabInfo(_ t: Tab, _ s: Space) -> [String: Any] {
        ["id": t.id.uuidString, "title": t.displayTitle, "url": t.url?.absoluteString ?? "", "space": s.spec.name,
         "pinned": t.pinned, "active": t === activeTab, "loaded": t.webView != nil]
    }

    private func findTab(_ p: [String: JSONValue]) throws -> (Tab, Space) {
        if let id = p["tab"]?.string {
            for s in spaces { if let t = s.allTabs.first(where: { $0.id.uuidString.lowercased() == id.lowercased() }) { return (t, s) } }
            throw RemoteError("no tab with id \(id); call tabs to list them")
        }
        guard let t = activeTab, let s = spaces.first(where: { $0.allTabs.contains { $0 === t } }) else { throw RemoteError("no active tab") }
        return (t, s)
    }

    /// The tab's page, loading it (by bringing the tab to the front) if it was unloaded or frozen.
    private func page(_ p: [String: JSONValue]) async throws -> (Tab, WKWebView) {
        let (t, _) = try findTab(p)
        if t.webView == nil || t.frozen { select(t) }
        guard let w = t.webView else { throw RemoteError("the tab has no page") }
        return (t, w)
    }

    private func waitForLoad(_ w: WKWebView, timeout: Double = 15) async {
        let end = Date().addingTimeInterval(timeout)
        try? await Task.sleep(nanoseconds: 150_000_000)
        while w.isLoading && Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    private func run(_ w: WKWebView, _ body: String, _ args: [String: Any] = [:], page: Bool = false) async throws -> Any {
        do {
            let world: WKContentWorld = page ? .page : .world(name: "arclite-automation")
            return try await w.callAsyncJavaScript(body, arguments: args, in: nil, contentWorld: world) ?? NSNull()
        } catch {
            let info = (error as NSError).userInfo
            throw RemoteError("JavaScript error: \(info["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)")
        }
    }

    func remote(_ method: String, _ p: [String: JSONValue]) async throws -> Any {
        switch method {
        case "spaces":
            return spaces.enumerated().map { ["index": $0.offset, "name": $0.element.spec.name, "active": $0.element === activeSpace] }

        case "tabs":
            let only = p["space"]?.string?.lowercased()
            return spaces.filter { only == nil || $0.spec.name.lowercased() == only }.flatMap { s in s.allTabs.map { tabInfo($0, s) } }

        case "open":
            guard let u = p["url"]?.string.flatMap(RemoteHTTP.pageURL) else { throw RemoteError("url must be an http or https address") }
            var space: Space?
            if let name = p["space"]?.string {
                guard let s = spaces.first(where: { $0.spec.name.lowercased() == name.lowercased() }) else { throw RemoteError("no Space named \(name)") }
                space = s
            }
            let t = openTab(url: u, in: space, select: true)
            if let w = t.webView { await waitForLoad(w) }
            return tabInfo(t, spaces.first { $0.allTabs.contains { $0 === t } } ?? activeSpace)

        case "navigate":
            guard let u = p["url"]?.string.flatMap(RemoteHTTP.pageURL) else { throw RemoteError("url must be an http or https address") }
            let (t, w) = try await page(p)
            t.url = u
            w.open(u)
            await waitForLoad(w)
            return ["url": w.url?.absoluteString ?? "", "title": w.title ?? ""]

        case "back", "forward", "reload":
            let (_, w) = try await page(p)
            if method == "back" { w.goBack() } else if method == "forward" { w.goForward() } else { w.reload() }
            await waitForLoad(w)
            return ["url": w.url?.absoluteString ?? "", "title": w.title ?? ""]

        case "select":
            let (t, _) = try findTab(p)
            select(t)
            return true

        case "close":
            let (t, _) = try findTab(p)
            close(t)
            return true

        case "eval":
            guard var script = p["script"]?.string, !script.isEmpty else { throw RemoteError("script is required") }
            // A single expression gets a return; anything else is a function body.
            if !script.contains("return") && !script.contains(";") && !script.contains("\n") { script = "return (\(script))" }
            let (_, w) = try await page(p)
            let wrapped = "const __r = await (async () => { \(script) \n})(); return JSON.stringify(__r === undefined ? null : __r);"
            let out = try await run(w, wrapped, page: p["world"]?.string == "page")
            guard let s = out as? String, let d = s.data(using: .utf8) else { return NSNull() }
            return (try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])) ?? s

        case "snapshot":
            let (_, w) = try await page(p)
            return try await run(w, Automation.snapshot, ["limit": Int(p["limit"]?.number ?? 250)])

        case "text":
            let (_, w) = try await page(p)
            return try await run(w, "const t = document.body ? document.body.innerText : ''; return t.length > max ? t.slice(0, max) + '\\n…(cut)' : t;",
                                 ["max": Int(p["max"]?.number ?? 20000)])

        case "click", "fill", "hover":
            let (_, w) = try await page(p)
            var args: [String: Any] = ["action": method, "ref": p["ref"]?.string ?? "", "selector": p["selector"]?.string ?? "",
                                       "text": p["text"]?.string ?? "", "value": p["value"]?.string ?? "", "submit": p["submit"]?.bool ?? false]
            if method == "fill", p["value"] == nil, let t = p["text"]?.string { args["value"] = t; args["text"] = "" }
            let r = try await run(w, Automation.act, args)
            await waitForLoad(w, timeout: 5)
            return r

        case "press":
            guard let key = p["key"]?.string else { throw RemoteError("key is required, like Enter, Tab, Escape or ArrowDown") }
            let (_, w) = try await page(p)
            return try await run(w, Automation.press, ["key": key])

        case "wait":
            let (_, w) = try await page(p)
            let timeout = min(30, max(0.1, p["timeout"]?.number ?? 10))
            if p["selector"] == nil && p["text"] == nil { await waitForLoad(w, timeout: timeout); return ["loaded": !w.isLoading] }
            let end = Date().addingTimeInterval(timeout)
            while Date() < end {
                let found = try await run(w, "return sel ? !!document.querySelector(sel) : (document.body && document.body.innerText.includes(txt));",
                                          ["sel": p["selector"]?.string ?? "", "txt": p["text"]?.string ?? ""])
                if (found as? Bool) == true { return ["found": true] }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            return ["found": false]

        case "screenshot":
            let (_, w) = try await page(p)
            let cfg = WKSnapshotConfiguration()
            let width = min(1600, max(320, p["width"]?.number ?? 1280))
            cfg.snapshotWidth = NSNumber(value: width)
            let image = try await w.takeSnapshot(configuration: cfg)
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { throw RemoteError("couldn't take a screenshot") }
            return ["mimeType": "image/png", "data": png.base64EncodedString()]

        default:
            throw RemoteError("unknown method \(method)")
        }
    }
}

/// Page-side helpers, run in their own content world so the page can't see or tamper with them.
enum Automation {
    /// Numbers the visible interactive elements (data-arclite-ref) and lists them, Playwright-snapshot style.
    static let snapshot = #"""
    const visible = el => { const r = el.getBoundingClientRect(), s = getComputedStyle(el);
        return r.width > 0 && r.height > 0 && s.visibility !== "hidden" && s.display !== "none"; };
    const nameOf = el => (el.getAttribute("aria-label") || el.innerText || el.value || el.placeholder || el.title || el.alt ||
        (el.labels && el.labels[0] && el.labels[0].innerText) || el.name || "").trim().replace(/\s+/g, " ").slice(0, 100);
    const sel = 'a[href], button, input:not([type=hidden]), textarea, select, [role=button], [role=link], [role=tab], ' +
        '[role=menuitem], [role=checkbox], [role=option], [contenteditable=""], [contenteditable=true], summary';
    const out = []; let n = 0;
    document.querySelectorAll("[data-arclite-ref]").forEach(e => e.removeAttribute("data-arclite-ref"));
    for (const el of document.querySelectorAll(sel)) {
        if (!visible(el)) continue;
        if (++n > limit) break;
        el.setAttribute("data-arclite-ref", String(n));
        const tag = el.tagName.toLowerCase(), item = { ref: String(n), role: el.getAttribute("role") || (tag === "a" ? "link" : tag), name: nameOf(el) };
        if (tag === "input") { item.type = el.type; if (el.type !== "password") item.value = el.value; if (el.type === "checkbox" || el.type === "radio") item.checked = el.checked; }
        if (tag === "textarea" || tag === "select") item.value = el.value;
        if (tag === "a") item.href = el.href;
        if (el.disabled) item.disabled = true;
        out.push(item);
    }
    const headings = [...document.querySelectorAll("h1, h2, h3")].filter(visible).slice(0, 30).map(h => h.tagName + ": " + h.innerText.trim().slice(0, 100));
    return { url: location.href, title: document.title, headings, elements: out, more: n > limit };
    """#

    static let act = #"""
    let el = null;
    if (ref) el = document.querySelector('[data-arclite-ref="' + CSS.escape(ref) + '"]');
    else if (selector) el = document.querySelector(selector);
    else if (text) {
        const want = text.trim().toLowerCase();
        el = [...document.querySelectorAll('a, button, [role=button], [role=link], input[type=submit], label, summary')]
            .find(e => (e.innerText || e.value || e.getAttribute("aria-label") || "").trim().toLowerCase() === want)
          || [...document.querySelectorAll('a, button, [role=button], [role=link], label, summary')]
            .find(e => (e.innerText || e.getAttribute("aria-label") || "").toLowerCase().includes(want));
    }
    if (!el) throw new Error("element not found" + (ref ? " (ref " + ref + "; take a new snapshot, refs change)" : ""));
    el.scrollIntoView({ block: "center", inline: "center" });
    const r = el.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
    const mouse = (type, extra) => el.dispatchEvent(new (type.startsWith("pointer") ? PointerEvent : MouseEvent)(type,
        { bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y, view: window, ...extra }));
    if (action === "hover") { mouse("pointerover"); mouse("mouseover"); mouse("pointerenter"); mouse("mouseenter"); mouse("mousemove"); return "hovered"; }
    if (action === "click") {
        el.focus && el.focus();
        mouse("pointerdown"); mouse("mousedown"); mouse("pointerup"); mouse("mouseup");
        el.click();
        return "clicked " + (el.innerText || el.value || el.tagName).trim().slice(0, 60);
    }
    // fill
    el.focus();
    if (el.isContentEditable) {
        document.execCommand("selectAll", false, null);
        document.execCommand("insertText", false, value);
    } else if (el.tagName === "SELECT") {
        const opt = [...el.options].find(o => o.value === value || o.text.trim() === value);
        if (!opt) throw new Error("no option " + value);
        el.value = opt.value;
    } else if (el.type === "checkbox" || el.type === "radio") {
        const want = !["false", "0", "off", "no", ""].includes(value.toLowerCase());
        if (el.checked !== want) el.click();
    } else {
        const proto = el.tagName === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
        Object.getOwnPropertyDescriptor(proto, "value").set.call(el, value);
    }
    el.dispatchEvent(new Event("input", { bubbles: true }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
    if (submit) {
        if (el.form && el.form.requestSubmit) el.form.requestSubmit();
        else for (const t of ["keydown", "keypress", "keyup"]) el.dispatchEvent(new KeyboardEvent(t, { key: "Enter", code: "Enter", keyCode: 13, bubbles: true }));
    }
    return "filled";
    """#

    static let press = #"""
    const el = document.activeElement || document.body;
    const codes = { Enter: 13, Tab: 9, Escape: 27, Backspace: 8, ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, " ": 32 };
    const init = { key, code: key.length === 1 ? "Key" + key.toUpperCase() : key, keyCode: codes[key] || key.toUpperCase().charCodeAt(0), bubbles: true, cancelable: true };
    const go = el.dispatchEvent(new KeyboardEvent("keydown", init));
    el.dispatchEvent(new KeyboardEvent("keypress", init));
    el.dispatchEvent(new KeyboardEvent("keyup", init));
    if (go && key === "Enter" && el.form && el.tagName === "INPUT" && el.form.requestSubmit) el.form.requestSubmit();
    return "pressed " + key + " on " + el.tagName.toLowerCase();
    """#
}
