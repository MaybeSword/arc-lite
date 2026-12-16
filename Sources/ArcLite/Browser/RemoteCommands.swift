import AppKit
import WebKit

// What remote control can do, and the limits on it. See RemoteControl.swift for the server.

/// A script was stopped by a dialog it opened.
struct RemoteDialogOpened: Error { let kind: String; let message: String }

/// Which Spaces and sites agents may touch. Pure, so it is unit tested.
struct RemotePolicy: Equatable {
    /// Lowercased Space names; empty means every Space.
    var spaces: [String] = []
    /// Lowercased domains, subdomains included.
    var blocked: [String] = []

    init(spaces: [String] = [], blocked: [String] = []) {
        self.spaces = spaces.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        self.blocked = blocked.map { Self.domain($0) }.filter { !$0.isEmpty }
    }

    init(config c: Config) { self.init(spaces: c.all("remote-control-space"), blocked: c.all("remote-control-block")) }

    /// "https://www.Bank.com/x" or "*.bank.com" -> "bank.com"; "www." is dropped so it covers the whole site.
    static func domain(_ s: String) -> String {
        var d = s.trimmingCharacters(in: .whitespaces).lowercased()
        if let u = URL(string: d), let h = u.host, d.contains("://") { d = h }
        for p in ["*.", "."] where d.hasPrefix(p) { d.removeFirst(p.count) }
        while d.hasSuffix(".") { d.removeLast() }
        if d.hasPrefix("www.") { d.removeFirst(4) }
        if let i = d.firstIndex(where: { $0 == "/" || $0 == ":" }) { d = String(d[..<i]) }
        return d
    }

    func allows(space name: String) -> Bool { spaces.isEmpty || spaces.contains(name.lowercased()) }

    func blocks(host: String?) -> Bool {
        // "example.org." is the same site as "example.org".
        var h = (host ?? "").lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        guard !h.isEmpty else { return false }
        return blocked.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    func blocks(_ url: URL?) -> Bool { blocks(host: url?.host) }
}

/// Files agents may upload: only from one folder, links resolved so they can't point outside it.
enum RemoteUploads {
    static func resolve(_ names: [String], in folder: URL) throws -> [URL] {
        guard !names.isEmpty else { throw RemoteError("files is required: names of files in \(folder.path)") }
        let root = folder.resolvingSymlinksInPath().standardizedFileURL.path
        return try names.map { name in
            let raw = name.hasPrefix("/") || name.hasPrefix("~") ? URL(fileURLWithPath: (name as NSString).expandingTildeInPath)
                : folder.appendingPathComponent(name)
            let real = raw.resolvingSymlinksInPath().standardizedFileURL
            if real.path == root { throw RemoteError("\(name) is the upload folder itself; give a file name inside it") }
            guard real.path.hasPrefix(root + "/") else {
                throw RemoteError("\(name) is outside the upload folder (\(folder.path)). Only files in that folder can be uploaded.")
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: real.path, isDirectory: &isDir), !isDir.boolValue else {
                throw RemoteError("\(name) is not a file in \(folder.path)")
            }
            return real
        }
    }
}

/// Keyboard input agents may send. Command shortcuts are refused (they could quit, close or paste),
/// except Command-A.
enum RemoteKeys {
    static let named: [String: (code: UInt16, chars: String)] = [
        "enter": (36, "\r"), "return": (36, "\r"), "tab": (48, "\t"), "escape": (53, "\u{1b}"), "esc": (53, "\u{1b}"),
        "backspace": (51, "\u{7f}"), "delete": (117, "\u{f728}"), "space": (49, " "), " ": (49, " "),
        "arrowleft": (123, "\u{f702}"), "arrowright": (124, "\u{f703}"), "arrowdown": (125, "\u{f701}"), "arrowup": (126, "\u{f700}"),
        "home": (115, "\u{f729}"), "end": (119, "\u{f72b}"), "pageup": (116, "\u{f72c}"), "pagedown": (121, "\u{f72d}"),
    ]
    static let letters: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
        "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27,
        "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41,
        "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50, " ": 49,
    ]
    static let shifted: [Character: Character] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "_": "-", "+": "=",
        "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
    ]

    struct Key: Equatable { var code: UInt16; var chars: String; var plain: String; var flags: NSEvent.ModifierFlags.RawValue }

    /// "Enter", "Shift+Tab", "Control+a", "Meta+a". Throws for anything not allowed.
    static func parse(_ text: String) throws -> Key {
        var parts = text.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        if text.hasSuffix("++") || text == "+" { parts = Array(parts.dropLast(2)) + ["+"] }
        guard let last = parts.popLast(), !last.isEmpty else { throw RemoteError("empty key") }
        var flags: NSEvent.ModifierFlags = []
        for m in parts.map({ $0.lowercased() }) {
            switch m {
            case "shift": flags.insert(.shift)
            case "alt", "option": flags.insert(.option)
            case "control", "ctrl": flags.insert(.control)
            case "meta", "cmd", "command": flags.insert(.command)
            default: throw RemoteError("unknown modifier \(m)")
            }
        }
        var key: Key
        if let n = named[last.lowercased()] { key = Key(code: n.code, chars: n.chars, plain: n.chars, flags: 0) }
        else if last.count == 1, let k = character(Character(last)) { key = k }
        else { throw RemoteError("unknown key \(last); use names like Enter, Tab, Escape, ArrowDown, or one character") }
        if flags.contains(.command) && !(key.plain.lowercased() == "a" && flags == .command) {
            throw RemoteError("Command shortcuts aren't allowed (they could close tabs, quit or paste), except Meta+a")
        }
        key.flags |= flags.rawValue
        return key
    }

    /// The key that types one character on a US layout; other characters are sent as text.
    static func character(_ ch: Character) -> Key? {
        let lower = Character(ch.lowercased())
        if let c = letters[lower] {
            let shift = ch.isUppercase
            return Key(code: c, chars: String(ch), plain: String(lower), flags: shift ? NSEvent.ModifierFlags.shift.rawValue : 0)
        }
        if let base = shifted[ch], let c = letters[base] {
            return Key(code: c, chars: String(ch), plain: String(base), flags: NSEvent.ModifierFlags.shift.rawValue)
        }
        if ch == "\n" { return Key(code: 36, chars: "\r", plain: "\r", flags: 0) }
        return Key(code: 0, chars: String(ch), plain: String(ch), flags: 0)
    }
}

/// Open page dialogs, pending uploads and known frames, per web view.
@MainActor
final class RemoteState: NSObject, WKScriptMessageHandler {
    static let shared = RemoteState()
    static let world = WKContentWorld.world(name: "arclite-automation")

    struct Dialog {
        let kind: String, message: String, defaultText: String?
        let alert: NSAlert
        let field: NSTextField?
    }
    struct Frame { let id: String; let info: WKFrameInfo; let url: String; var seq = 0 }
    private var nextSeq = 0

    var dialogs: [ObjectIdentifier: Dialog] = [:]
    var uploads: [ObjectIdentifier: (urls: [URL], expires: Date, used: Bool)] = [:]
    /// Files the picker actually took (a single-file input takes only the first).
    var uploaded: [ObjectIdentifier: [URL]] = [:]
    /// The last blocked site an agent's action tried to open, per page.
    var lastBlocked: [ObjectIdentifier: String] = [:]
    var frames: [ObjectIdentifier: [String: Frame]] = [:]
    /// Frame prefixes ("f1") from each page's last snapshot.
    var snapshotFrames: [ObjectIdentifier: [String: String]] = [:]
    /// Web views an agent acted on recently, for the indicator and to stop navigation to blocked sites.
    var driving: [ObjectIdentifier: Date] = [:]

    func isDriving(_ w: WKWebView) -> Bool { (driving[ObjectIdentifier(w)]).map { Date().timeIntervalSince($0) < 5 } ?? false }

    nonisolated func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let w = message.webView, let body = message.body as? [String: Any], let id = body["id"] as? String else { return }
            let key = ObjectIdentifier(w)
            var known = frames[key] ?? [:]
            if message.frameInfo.isMainFrame { known = known.filter { !$0.value.info.isMainFrame } } // a new page replaces the old one
            nextSeq += 1
            known[id] = Frame(id: id, info: message.frameInfo, url: body["url"] as? String ?? "", seq: nextSeq)
            if known.count > 60 { known = Dictionary(uniqueKeysWithValues: known.sorted { $0.value.seq < $1.value.seq }.suffix(60).map { ($0.key, $0.value) }) }
            frames[key] = known
        }
    }

    /// Registers every frame of new pages, so tools can reach inside embedded frames.
    static let frameScript = #"""
    (() => {
    if (window.__arcliteFrame) return;
    const id = (crypto.randomUUID ? crypto.randomUUID() : String(Math.random()).slice(2));
    const kids = new Map();
    window.__arcliteFrame = { id, kids };
    addEventListener("message", e => {
        const d = e.data;
        if (!d || typeof d !== "object" || typeof d.__arcliteFrame !== "string") return;
        for (const f of document.querySelectorAll("iframe, frame")) if (f.contentWindow === e.source) { kids.set(d.__arcliteFrame, f); break; }
    }, true);
    const announce = () => { try { if (window.parent !== window) window.parent.postMessage({ __arcliteFrame: id }, "*"); } catch (e) {} };
    announce(); addEventListener("load", announce);
    try { webkit.messageHandlers.arcliteFrame.postMessage({ id, url: location.href }); } catch (e) {}
    })();
    """#
}

extension BrowserController {
    /// Frame tracking for remote control; only added while remote control is on.
    func installRemoteFrames(_ cfg: WKWebViewConfiguration) {
        guard config.bool("remote-control") else { return }
        let uc = cfg.userContentController
        uc.add(RemoteStateProxy.shared, contentWorld: RemoteState.world, name: "arcliteFrame")
        uc.addUserScript(WKUserScript(source: RemoteState.frameScript, injectionTime: .atDocumentStart,
                                      forMainFrameOnly: false, in: RemoteState.world))
    }

    /// Called from the JavaScript dialog handlers so agents can see and answer them.
    func trackDialog(_ w: WKWebView, kind: String, message: String, defaultText: String? = nil, alert: NSAlert, field: NSTextField? = nil) {
        MainActor.assumeIsolated {
            RemoteState.shared.dialogs[ObjectIdentifier(w)] = .init(kind: kind, message: message, defaultText: defaultText, alert: alert, field: field)
        }
    }
    func untrackDialog(_ w: WKWebView) { MainActor.assumeIsolated { _ = RemoteState.shared.dialogs.removeValue(forKey: ObjectIdentifier(w)) } }

    /// Files an agent asked to upload, if the file picker just opened for one. nil shows the normal picker.
    func takeRemoteUpload(_ w: WKWebView, _ p: WKOpenPanelParameters) -> [URL]? {
        MainActor.assumeIsolated {
            let key = ObjectIdentifier(w)
            guard let u = RemoteState.shared.uploads[key], !u.used, u.expires > Date(), !p.allowsDirectories else { return nil }
            RemoteState.shared.uploads[key]?.used = true
            let files = p.allowsMultipleSelection ? u.urls : Array(u.urls.prefix(1))
            RemoteState.shared.uploaded[key] = files
            return files
        }
    }

    /// A navigation an agent caused toward a blocked site is stopped.
    func remoteBlocksNavigation(_ w: WKWebView, to url: URL?) -> Bool {
        MainActor.assumeIsolated {
            guard config.bool("remote-control"), RemoteState.shared.isDriving(w), RemotePolicy(config: config).blocks(url) else { return false }
            showNotice("Stopped an agent from opening \(url?.host ?? "a blocked site") (remote-control-block).")
            RemoteState.shared.lastBlocked[ObjectIdentifier(w)] = url?.host ?? "a blocked site"
            return true
        }
    }
}

extension BrowserController {
    /// A tab or popup opened by a page an agent is driving is watched the same way, so a redirect inside it
    /// to a blocked site is stopped too.
    func remoteInheritDriving(from opener: WKWebView, to child: WKWebView) {
        MainActor.assumeIsolated {
            if RemoteState.shared.isDriving(opener) { RemoteState.shared.driving[ObjectIdentifier(child)] = Date() }
        }
    }
}

/// WKUserContentController keeps a strong reference to its handler; this indirection keeps RemoteState a singleton.
final class RemoteStateProxy: NSObject, WKScriptMessageHandler {
    static let shared = RemoteStateProxy()
    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { RemoteState.shared.userContentController(uc, didReceive: message) }
    }
}

// MARK: Commands

@MainActor
extension BrowserController {
    private var policy: RemotePolicy { RemotePolicy(config: config) }
    private var state: RemoteState { .shared }

    private func space(of t: Tab) -> Space? { spaces.first { $0.allTabs.contains { $0 === t } } }

    private func tabInfo(_ t: Tab, _ s: Space) -> [String: Any] {
        if policy.blocks(t.url) { return ["id": t.id.uuidString, "space": s.spec.name, "blocked": true] }
        return ["id": t.id.uuidString, "title": t.displayTitle, "url": t.url?.absoluteString ?? "", "space": s.spec.name,
                "pinned": t.pinned, "active": t === activeTab, "loaded": t.webView != nil]
    }

    private func findTab(_ p: [String: JSONValue]) throws -> (Tab, Space) {
        let found: (Tab, Space)
        if let id = p["tab"]?.string {
            guard let hit = spaces.lazy.compactMap({ s in s.allTabs.first { $0.id.uuidString.lowercased() == id.lowercased() }.map { ($0, s) } }).first
            else { throw RemoteError("no tab with id \(id); call tabs to list them") }
            found = hit
        } else {
            guard let t = activeTab, let s = space(of: t) else { throw RemoteError("no active tab") }
            found = (t, s)
        }
        guard policy.allows(space: found.1.spec.name) else {
            throw RemoteError("that tab is in the Space \(found.1.spec.name), which agents can't use (remote-control-space)")
        }
        if policy.blocks(found.0.url ?? found.0.webView?.url) { throw RemoteError("that tab shows a blocked site (remote-control-block)") }
        return found
    }

    /// The tab's page, loaded and (for real input) on screen.
    private func page(_ p: [String: JSONValue], front: Bool = false) throws -> (Tab, WKWebView) {
        let (t, _) = try findTab(p)
        if t.webView == nil || t.frozen || (front && windows.allSatisfy { $0.activeTab !== t }) { select(t) }
        guard let w = t.webView else { throw RemoteError("the tab has no page") }
        if policy.blocks(w.url) { throw RemoteError("that tab shows a blocked site (remote-control-block)") }
        if let d = state.dialogs[ObjectIdentifier(w)] {
            throw RemoteError("a \(d.kind) dialog is open: “\(d.message)”. Answer it with arclite_dialog first.")
        }
        markDriving(w)
        state.lastBlocked[ObjectIdentifier(w)] = nil
        return (t, w)
    }

    /// Orange outline on the window while an agent works, and a notice the first time.
    private func markDriving(_ w: WKWebView) {
        let key = ObjectIdentifier(w)
        let wasIdle = state.driving.values.allSatisfy { Date().timeIntervalSince($0) > 30 }
        state.driving[key] = Date()
        guard let bw = windows.first(where: { $0.window === w.window }) ?? current else { return }
        bw.content.wantsLayer = true
        bw.content.layer?.borderColor = NSColor.systemOrange.cgColor
        bw.content.layer?.borderWidth = 3
        if wasIdle { bw.showNotice("An agent is controlling ArcLite. Stop it any time: View ▸ Stop Remote Control.") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak bw, weak self] in
            guard let self, let bw else { return }
            // Keep the outline while any page in this window was driven in the last few seconds.
            let pages = Set(self.spaces.flatMap(\.allTabs).compactMap(\.webView).filter { $0.window === bw.window }.map(ObjectIdentifier.init))
            let recent = self.state.driving.contains { pages.contains($0.key) && Date().timeIntervalSince($0.value) < 5.5 }
            if !recent { bw.content.layer?.borderWidth = 0 }
        }
    }

    func clearRemoteIndicators() {
        state.driving.removeAll()
        for w in windows { w.content.layer?.borderWidth = 0 }
    }

    private func waitForLoad(_ w: WKWebView, timeout: Double = 15) async {
        let end = Date().addingTimeInterval(timeout)
        try? await Task.sleep(nanoseconds: 150_000_000)
        while w.isLoading && Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    /// Runs JavaScript in a frame, giving up after `timeout` (a dialog or a busy page could block it forever).
    private func run(_ w: WKWebView, _ body: String, _ args: [String: Any] = [:], frame: WKFrameInfo? = nil,
                     page pageWorld: Bool = false, timeout: Double = 20) async throws -> Any {
        if let d = state.dialogs[ObjectIdentifier(w)] { throw RemoteError("a \(d.kind) dialog is open: “\(d.message)”. Answer it with arclite_dialog.") }
        let world: WKContentWorld = pageWorld ? .page : RemoteState.world
        // A frame that has gone away never answers: check it's still there first.
        if let frame, !frame.isMainFrame, body != Self.ping {
            let alive = (try? await run(w, Self.ping, frame: frame, timeout: 2)) as? Bool
            if alive != true { throw RemoteError("that frame is gone (the page changed); take a new snapshot") }
        }
        return try await withCheckedThrowingContinuation { (k: CheckedContinuation<Any, Error>) in
            var done = false
            let finish: (Result<Any, Error>) -> Void = { r in if !done { done = true; k.resume(with: r) } }
            w.callAsyncJavaScript(body, arguments: args, in: frame, in: world) { r in
                switch r {
                case .success(let v): finish(.success(v))
                case .failure(let e):
                    let info = (e as NSError).userInfo
                    finish(.failure(RemoteError("JavaScript error: \(info["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription)")))
                }
            }
            // A dialog the script opened blocks it: report that at once instead of waiting.
            func watch(_ n: Int) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard !done, let self else { return }
                    if let d = self.state.dialogs[ObjectIdentifier(w)] {
                        finish(.failure(RemoteDialogOpened(kind: d.kind, message: d.message)))
                    } else if n > 0 { watch(n - 1) }
                }
            }
            watch(Int(timeout * 5))
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if let d = self?.state.dialogs[ObjectIdentifier(w)] {
                    finish(.failure(RemoteError("a \(d.kind) dialog opened: “\(d.message)”. Answer it with arclite_dialog.")))
                } else { finish(.failure(RemoteError("the page didn't answer within \(Int(timeout)) seconds"))) }
            }
        }
    }

    private static let ping = "return true"

    // MARK: Frames

    /// Frames of the page agents may use, main frame first. Frames from blocked sites are left out.
    private func liveFrames(_ w: WKWebView) async -> [RemoteState.Frame] {
        let key = ObjectIdentifier(w)
        var out: [RemoteState.Frame] = []
        // Main frame first, then in the order frames loaded, so f1, f2... stay the same between snapshots.
        for f in (state.frames[key] ?? [:]).values.sorted(by: { a, b in a.info.isMainFrame != b.info.isMainFrame ? a.info.isMainFrame : a.seq < b.seq }) {
            let ok = (try? await run(w, "return window.__arcliteFrame ? window.__arcliteFrame.id : null", frame: f.info, timeout: 3)) as? String
            if ok == f.id { out.append(f) } else { state.frames[key]?[f.id] = nil }
        }
        return out.filter { $0.info.isMainFrame || !policy.blocks(host: $0.info.securityOrigin.host) }
    }

    /// "f2:15" -> (frame f2, "15"); "15" -> (main frame, "15").
    private func target(_ w: WKWebView, ref: String) throws -> (WKFrameInfo?, String) {
        guard let i = ref.firstIndex(of: ":") else { return (nil, ref) }
        let prefix = String(ref[..<i]), rest = String(ref[ref.index(after: i)...])
        guard let fid = state.snapshotFrames[ObjectIdentifier(w)]?[prefix], let f = state.frames[ObjectIdentifier(w)]?[fid] else {
            throw RemoteError("frame \(prefix) is gone; take a new snapshot")
        }
        if policy.blocks(host: f.info.securityOrigin.host) { throw RemoteError("that frame is from a blocked site") }
        return (f.info, rest)
    }

    private func frameInfo(_ w: WKWebView, _ p: [String: JSONValue]) throws -> WKFrameInfo? {
        guard let f = p["frame"]?.string, !f.isEmpty, f != "main" else { return nil }
        return try target(w, ref: f + ":0").0
    }

    /// Top-left of a frame in main-page coordinates.
    private func offset(of frame: WKFrameInfo?, in w: WKWebView) async throws -> CGPoint {
        guard let frame, !frame.isMainFrame else { return .zero }
        guard let me = state.frames[ObjectIdentifier(w)]?.values.first(where: { $0.info == frame }) else { throw RemoteError("unknown frame") }
        var total = CGPoint.zero, id = me.id
        for _ in 0..<8 {
            var parent: RemoteState.Frame?
            for f in state.frames[ObjectIdentifier(w)]?.values ?? [:].values {
                let r = try? await run(w, """
                    const f = window.__arcliteFrame && window.__arcliteFrame.kids.get(kid); if (!f || !f.isConnected) return null;
                    const b = f.getBoundingClientRect(); return [b.left + f.clientLeft, b.top + f.clientTop];
                    """, ["kid": id], frame: f.info, timeout: 3)
                if let xy = r as? [Double], xy.count == 2 { total.x += xy[0]; total.y += xy[1]; parent = f; break }
            }
            guard let parent else { throw RemoteError("couldn't find where that frame sits on the page") }
            if parent.info.isMainFrame { return total }
            id = parent.id
        }
        throw RemoteError("frames nested too deeply")
    }

    // MARK: Real input

    private var eventNumber: Int { Int(Date().timeIntervalSince1970 * 1000) & 0x7fffffff }

    /// Window coordinates for a point in page (CSS) coordinates.
    private func windowPoint(_ w: WKWebView, _ p: CGPoint) throws -> NSPoint {
        let zoom = w.pageZoom * w.magnification
        var local = NSPoint(x: p.x * zoom, y: p.y * zoom)
        guard local.x >= 0, local.y >= 0, local.x <= w.bounds.width, local.y <= w.bounds.height else {
            throw RemoteError("the element is outside the visible page")
        }
        if !w.isFlipped { local.y = w.bounds.height - local.y }
        return w.convert(local, to: nil)
    }

    private func mouse(_ w: WKWebView, _ type: NSEvent.EventType, at pt: NSPoint, clicks: Int = 1) {
        guard let win = w.window, let e = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                              windowNumber: win.windowNumber, context: nil, eventNumber: eventNumber,
                                                              clickCount: clicks, pressure: type == .leftMouseUp || type == .mouseMoved ? 0 : 1) else { return }
        switch type {
        case .leftMouseDown: w.mouseDown(with: e)
        case .leftMouseUp: w.mouseUp(with: e)
        default: w.mouseMoved(with: e)
        }
    }

    private func key(_ w: WKWebView, _ k: RemoteKeys.Key) {
        guard let win = w.window else { return }
        if win.firstResponder !== w { win.makeFirstResponder(w) }
        let flags = NSEvent.ModifierFlags(rawValue: k.flags)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: win.windowNumber, context: nil, characters: k.chars,
                                           charactersIgnoringModifiers: k.plain, isARepeat: false, keyCode: k.code) else { continue }
            if type == .keyDown { w.keyDown(with: e) } else { w.keyUp(with: e) }
        }
    }

    /// Finds the element, scrolls it into view and returns its centre in page coordinates.
    private func locate(_ w: WKWebView, _ p: [String: JSONValue]) async throws -> (frame: WKFrameInfo?, point: CGPoint, label: String) {
        var frame = try frameInfo(w, p)
        var ref = p["ref"]?.string ?? ""
        if !ref.isEmpty { (frame, ref) = try target(w, ref: ref) }
        let r = try await run(w, Automation.locate, ["ref": ref, "selector": p["selector"]?.string ?? "", "text": p["text"]?.string ?? ""], frame: frame)
        guard let d = r as? [String: Any], let x = d["x"] as? Double, let y = d["y"] as? Double else { throw RemoteError("element not found") }
        if let covered = d["covered"] as? String {
            throw RemoteError("the element is covered by \(covered). Close what covers it, or pass real: false to click it anyway.")
        }
        let off = try await offset(of: frame, in: w)
        return (frame, CGPoint(x: x + off.x, y: y + off.y), d["label"] as? String ?? "")
    }

    private func realClick(_ w: WKWebView, _ p: [String: JSONValue]) async throws -> String {
        guard w.window?.isMiniaturized == false else { throw RemoteError("the ArcLite window is minimized") }
        let el = try await locate(w, p)
        let pt = try windowPoint(w, el.point)
        mouse(w, .mouseMoved, at: pt)
        mouse(w, .leftMouseDown, at: pt)
        mouse(w, .leftMouseUp, at: pt)
        return "clicked \(el.label)"
    }

    /// macOS text substitutions that would change what an agent types ("" to curly quotes, -- to a dash).
    private static let substitutions = ["automaticQuoteSubstitutionEnabled", "automaticDashSubstitutionEnabled",
                                        "automaticTextReplacementEnabled", "automaticSpellingCorrectionEnabled"]

    private func typeText(_ w: WKWebView, _ text: String) async {
        // Typed exactly as given: substitutions are off while typing and restored after.
        var saved: [String: Bool] = [:]
        for k in Self.substitutions {
            let getter = NSSelectorFromString("is" + k.prefix(1).uppercased() + k.dropFirst())
            let setter = NSSelectorFromString("set" + k.prefix(1).uppercased() + k.dropFirst() + ":")
            guard w.responds(to: getter), w.responds(to: setter), let v = w.value(forKey: k) as? Bool else { continue }
            saved[k] = v
            if v { w.setValue(false, forKey: k) }
        }
        for (i, ch) in text.enumerated() {
            if let k = RemoteKeys.character(ch) { key(w, k) }
            if i % 20 == 19 { try? await Task.sleep(nanoseconds: 10_000_000) }
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        for (k, v) in saved where v { w.setValue(true, forKey: k) }
    }

    /// What happened after an action: a dialog that opened, or a navigation.
    private func after(_ w: WKWebView, _ result: String) async -> Any {
        try? await Task.sleep(nanoseconds: 250_000_000)
        if let host = state.lastBlocked.removeValue(forKey: ObjectIdentifier(w)) {
            return ["result": result, "blocked": "the page tried to open \(host), which is blocked for agents; it stayed where it was"]
        }
        if let d = state.dialogs[ObjectIdentifier(w)] {
            return ["result": result, "dialog": ["kind": d.kind, "message": d.message]]
        }
        await waitForLoad(w, timeout: 5)
        return result
    }

    // MARK: Dispatch

    func remote(_ method: String, _ p: [String: JSONValue]) async throws -> Any {
        let real = p["real"]?.bool ?? true
        switch method {
        case "spaces":
            return spaces.enumerated().filter { policy.allows(space: $0.element.spec.name) }
                .map { ["index": $0.offset, "name": $0.element.spec.name, "active": $0.element === activeSpace] }

        case "tabs":
            let only = p["space"]?.string?.lowercased()
            return spaces.filter { policy.allows(space: $0.spec.name) && (only == nil || $0.spec.name.lowercased() == only) }
                .flatMap { s in s.allTabs.map { tabInfo($0, s) } }

        case "open":
            guard let u = p["url"]?.string.flatMap(RemoteHTTP.pageURL) else { throw RemoteError("url must be an http or https address") }
            if policy.blocks(u) { throw RemoteError("\(u.host ?? "that site") is blocked for agents (remote-control-block)") }
            var space: Space?
            if let name = p["space"]?.string {
                guard let s = spaces.first(where: { $0.spec.name.lowercased() == name.lowercased() }) else { throw RemoteError("no Space named \(name)") }
                space = s
            } else if !policy.allows(space: activeSpace.spec.name) {
                space = spaces.first { policy.allows(space: $0.spec.name) }
            }
            if let s = space ?? Optional(activeSpace), !policy.allows(space: s.spec.name) {
                throw RemoteError("agents can't use the Space \(s.spec.name) (remote-control-space)")
            }
            let t = openTab(url: u, in: space, select: true)
            if let w = t.webView { markDriving(w); await waitForLoad(w) }
            return tabInfo(t, self.space(of: t) ?? activeSpace)

        case "navigate":
            guard let u = p["url"]?.string.flatMap(RemoteHTTP.pageURL) else { throw RemoteError("url must be an http or https address") }
            if policy.blocks(u) { throw RemoteError("\(u.host ?? "that site") is blocked for agents (remote-control-block)") }
            let (t, w) = try page(p)
            t.url = u
            w.open(u)
            await waitForLoad(w)
            return ["url": w.url?.absoluteString ?? "", "title": w.title ?? ""]

        case "back", "forward", "reload":
            let (_, w) = try page(p)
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

        case "frames":
            let (_, w) = try page(p)
            return await liveFrames(w).map { ["main": $0.info.isMainFrame, "url": $0.url, "origin": $0.info.securityOrigin.host] }

        case "eval":
            guard var script = p["script"]?.string, !script.isEmpty else { throw RemoteError("script is required") }
            if !script.contains("return") && !script.contains(";") && !script.contains("\n") { script = "return (\(script))" }
            let (_, w) = try page(p)
            let frame = try frameInfo(w, p)
            // eval could read what's typed into password and card fields, which the other tools never return.
            for f in await liveFrames(w) {
                if (try? await run(w, Automation.hasSecretFields, frame: f.info, timeout: 3)) as? Bool == true {
                    throw RemoteError("eval is off on pages with password or card fields; use snapshot, fill and click there")
                }
            }
            if frame == nil, (try? await run(w, Automation.hasSecretFields, timeout: 3)) as? Bool == true {
                throw RemoteError("eval is off on pages with password or card fields; use snapshot, fill and click there")
            }
            let wrapped = "const __r = await (async () => { \(script) \n})(); return JSON.stringify(__r === undefined ? null : __r);"
            let out: Any
            do { out = try await run(w, wrapped, frame: frame, page: p["world"]?.string == "page") }
            catch let d as RemoteDialogOpened { return ["result": NSNull(), "dialog": ["kind": d.kind, "message": d.message]] }
            guard let s = out as? String, let d = s.data(using: .utf8) else { return NSNull() }
            return (try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])) ?? s

        case "snapshot":
            let (_, w) = try page(p)
            let limit = Int(p["limit"]?.number ?? 250)
            let frames = await liveFrames(w)
            var result = (try await run(w, Automation.snapshot, ["limit": limit, "prefix": ""])) as? [String: Any] ?? [:]
            var prefixes: [String: String] = [:], listed: [[String: Any]] = []
            var elements = result["elements"] as? [[String: Any]] ?? []
            for (i, f) in frames.filter({ !$0.info.isMainFrame }).enumerated() {
                let prefix = "f\(i + 1)"
                prefixes[prefix] = f.id
                guard let sub = (try? await run(w, Automation.snapshot, ["limit": limit, "prefix": prefix + ":"], frame: f.info, timeout: 5)) as? [String: Any]
                else { continue }
                let items = sub["elements"] as? [[String: Any]] ?? []
                listed.append(["frame": prefix, "url": f.url, "elements": items.count])
                elements += items
            }
            state.snapshotFrames[ObjectIdentifier(w)] = prefixes
            result["elements"] = elements
            if !listed.isEmpty { result["frames"] = listed }
            return result

        case "text":
            let (_, w) = try page(p)
            return try await run(w, "const t = document.body ? document.body.innerText : ''; return t.length > max ? t.slice(0, max) + '\\n…(cut)' : t;",
                                 ["max": Int(p["max"]?.number ?? 20000)], frame: try frameInfo(w, p))

        case "click":
            let (_, w) = try page(p, front: real)
            if real { return await after(w, try await realClick(w, p)) }
            return await after(w, try await synthetic(w, "click", p))

        case "hover":
            let (_, w) = try page(p, front: real)
            if real {
                let el = try await locate(w, p)
                mouse(w, .mouseMoved, at: try windowPoint(w, el.point))
                // WebKit ignores synthetic mouse moves for :hover, so also send the page's hover events
                // (menus opened by script work; menus that only use CSS :hover don't).
                _ = try? await synthetic(w, "hover", p)
                return await after(w, "hovered \(el.label)")
            }
            return try await synthetic(w, "hover", p)

        case "fill":
            let (_, w) = try page(p, front: real)
            let value = p["value"]?.string ?? p["text"]?.string ?? ""
            var frame = try frameInfo(w, p)
            var ref = p["ref"]?.string ?? ""
            if !ref.isEmpty { (frame, ref) = try target(w, ref: ref) }
            let kind = (try await run(w, Automation.prepareFill, ["ref": ref, "selector": p["selector"]?.string ?? ""], frame: frame)) as? String ?? ""
            if !real || ["select", "checkbox", "radio", "file", "range", "color", "date"].contains(kind) {
                return await after(w, try await synthetic(w, "fill", p.merging(["value": .string(value)]) { _, b in b }))
            }
            _ = try await realClick(w, p)
            // Let the click land (it places the caret) before selecting what's there.
            try? await Task.sleep(nanoseconds: 150_000_000)
            _ = try? await run(w, Automation.selectAll, ["ref": ref, "selector": p["selector"]?.string ?? ""], frame: frame)
            if value.isEmpty { key(w, try RemoteKeys.parse("Backspace")) } else { await typeText(w, value) }
            if p["submit"]?.bool == true { key(w, try RemoteKeys.parse("Enter")) }
            return await after(w, "typed \(value.count) character\(value.count == 1 ? "" : "s")")

        case "type":
            guard let text = p["text"]?.string else { throw RemoteError("text is required") }
            let (_, w) = try page(p, front: true)
            await typeText(w, text)
            return await after(w, "typed \(text.count) character\(text.count == 1 ? "" : "s")")

        case "press":
            guard let name = p["key"]?.string else { throw RemoteError("key is required, like Enter, Tab, Escape, ArrowDown or Shift+Tab") }
            let k = try RemoteKeys.parse(name)
            let (_, w) = try page(p, front: real)
            if real {
                // Command-A goes through the menu path, not keyDown: ask the page to select all directly.
                if k.flags & NSEvent.ModifierFlags.command.rawValue != 0 {
                    w.window?.makeFirstResponder(w)
                    NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: w, from: nil)
                } else { key(w, k) }
                return await after(w, "pressed \(name)")
            }
            return try await run(w, Automation.press, ["key": name])

        case "dialog":
            let (t, _) = try findTab(p)
            guard let w = t.webView, let d = state.dialogs[ObjectIdentifier(w)] else {
                if p["action"] == nil { return ["open": false] }
                throw RemoteError("no dialog is open in that tab")
            }
            guard let action = p["action"]?.string else {
                var info: [String: Any] = ["open": true, "kind": d.kind, "message": d.message]
                if let t = d.defaultText { info["defaultText"] = t }
                return info
            }
            guard ["accept", "dismiss"].contains(action) else { throw RemoteError("action is accept or dismiss") }
            if let text = p["text"]?.string { d.field?.stringValue = text }
            markDriving(w)
            let code: NSApplication.ModalResponse = action == "accept" || d.kind == "alert" ? .alertFirstButtonReturn : .alertSecondButtonReturn
            (d.alert.window.sheetParent ?? w.window)?.endSheet(d.alert.window, returnCode: code)
            state.dialogs[ObjectIdentifier(w)] = nil
            return await after(w, "\(action == "accept" ? "accepted" : "dismissed") the \(d.kind)")

        case "upload":
            guard let folder = config.path("remote-control-upload-folder") else { throw RemoteError("remote-control-upload-folder isn't set") }
            let names: [String]
            if case .array(let a)? = p["files"] { names = a.compactMap(\.string) } else { names = p["files"]?.string.map { [$0] } ?? [] }
            let urls = try RemoteUploads.resolve(names, in: folder)
            let (_, w) = try page(p, front: true)
            var frame = try frameInfo(w, p)
            var ref = p["ref"]?.string ?? ""
            if !ref.isEmpty { (frame, ref) = try target(w, ref: ref) }
            let key = ObjectIdentifier(w)
            state.uploads[key] = (urls, Date().addingTimeInterval(5), false)
            defer { state.uploads[key] = nil }
            let how = (try await run(w, Automation.openPicker, ["ref": ref, "selector": p["selector"]?.string ?? "", "text": p["text"]?.string ?? ""],
                                     frame: frame)) as? String ?? ""
            if how == "click" { _ = try await realClick(w, p) }
            let end = Date().addingTimeInterval(4)
            while state.uploads[key]?.used != true && Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard state.uploads[key]?.used == true else { throw RemoteError("no file picker opened; point ref or selector at the file input or its upload button") }
            let took = state.uploaded.removeValue(forKey: key) ?? urls
            var msg = "uploaded \(took.map(\.lastPathComponent).joined(separator: ", "))"
            if took.count < urls.count { msg += " (this input takes one file; the others weren't attached)" }
            return await after(w, msg)

        case "wait":
            let (_, w) = try page(p)
            let timeout = min(30, max(0.1, p["timeout"]?.number ?? 10))
            if p["selector"] == nil && p["text"] == nil { await waitForLoad(w, timeout: timeout); return ["loaded": !w.isLoading] }
            let frame = try frameInfo(w, p)
            let end = Date().addingTimeInterval(timeout)
            while Date() < end {
                let found = try await run(w, "return sel ? !!document.querySelector(sel) : (document.body && document.body.innerText.includes(txt));",
                                          ["sel": p["selector"]?.string ?? "", "txt": p["text"]?.string ?? ""], frame: frame, timeout: 5)
                if (found as? Bool) == true { return ["found": true] }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            return ["found": false]

        case "screenshot":
            let (_, w) = try page(p)
            let cfg = WKSnapshotConfiguration()
            cfg.snapshotWidth = NSNumber(value: min(1600, max(320, p["width"]?.number ?? 1280)))
            let image = try await w.takeSnapshot(configuration: cfg)
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { throw RemoteError("couldn't take a screenshot") }
            return ["mimeType": "image/png", "data": png.base64EncodedString()]

        default:
            throw RemoteError("unknown method \(method)")
        }
    }

    private func synthetic(_ w: WKWebView, _ action: String, _ p: [String: JSONValue]) async throws -> String {
        var frame = try frameInfo(w, p)
        var ref = p["ref"]?.string ?? ""
        if !ref.isEmpty { (frame, ref) = try target(w, ref: ref) }
        let args: [String: Any] = ["action": action, "ref": ref, "selector": p["selector"]?.string ?? "", "text": p["text"]?.string ?? "",
                                   "value": p["value"]?.string ?? "", "submit": p["submit"]?.bool ?? false]
        return (try await run(w, Automation.act, args, frame: frame)) as? String ?? "done"
    }
}

/// Page-side helpers, run in their own content world so the page can't see or tamper with them.
enum Automation {
    static let find = #"""
    const findEl = (ref, selector, text) => {
        if (ref) return document.querySelector('[data-arclite-ref="' + CSS.escape(ref) + '"]');
        if (selector) return document.querySelector(selector);
        if (text) {
            const want = text.trim().toLowerCase(), pool = 'a, button, [role=button], [role=link], [role=tab], [role=menuitem], input[type=submit], input[type=button], label, summary';
            return [...document.querySelectorAll(pool)].find(e => (e.innerText || e.value || e.getAttribute("aria-label") || "").trim().toLowerCase() === want)
                || [...document.querySelectorAll(pool)].find(e => (e.innerText || e.value || e.getAttribute("aria-label") || "").toLowerCase().includes(want));
        }
        return null;
    };
    const describe = el => (el.innerText || el.value || el.getAttribute("aria-label") || el.placeholder || el.tagName).trim().replace(/\s+/g, " ").slice(0, 60);
    """#

    static let locate = find + #"""
    const el = findEl(ref, selector, text);
    if (!el) throw new Error("element not found" + (ref ? " (ref " + ref + "; take a new snapshot, refs change)" : ""));
    el.scrollIntoView({ block: "center", inline: "center", behavior: "instant" });
    const r = el.getBoundingClientRect();
    if (r.width === 0 || r.height === 0) throw new Error("the element isn't visible");
    const x = r.left + Math.min(r.width / 2, Math.max(1, r.width - 1)), y = r.top + Math.min(r.height / 2, Math.max(1, r.height - 1));
    const top = document.elementFromPoint(x, y);
    const ok = top && (top === el || el.contains(top) || top.contains(el) || (el.labels && [...el.labels].some(l => l.contains(top))) ||
        (top.tagName === "LABEL" && top.control === el));
    return { x, y, label: describe(el), covered: ok ? undefined : (top ? top.tagName.toLowerCase() + (top.id ? "#" + top.id : "") + " “" + describe(top) + "”" : "nothing") };
    """#

    static let prepareFill = find + #"""
    const el = findEl(ref, selector, "");
    if (!el) throw new Error("element not found" + (ref ? " (ref " + ref + "; take a new snapshot, refs change)" : ""));
    if (el.tagName === "SELECT") return "select";
    if (el.tagName === "INPUT" && ["checkbox", "radio", "file", "range", "color", "date", "time", "datetime-local", "month", "week"].includes(el.type))
        return ["time", "datetime-local", "month", "week"].includes(el.type) ? "date" : el.type;
    return el.isContentEditable ? "editable" : "text";
    """#

    static let selectAll = find + #"""
    const el = findEl(ref, selector, "");
    if (!el) return false;
    el.focus();
    if (el.isContentEditable) { const s = getSelection(), r = document.createRange(); r.selectNodeContents(el); s.removeAllRanges(); s.addRange(r); }
    else if (el.select) el.select();
    return true;
    """#

    static let openPicker = find + #"""
    let el = findEl(ref, selector, text);
    if (!el) throw new Error("element not found");
    let input = el.matches('input[type=file]') ? el : (el.control && el.control.matches('input[type=file]') ? el.control : el.querySelector('input[type=file]'));
    if (input) { input.click(); return "input"; }
    return "click";
    """#

    static let hasSecretFields = #"""
    return [...document.querySelectorAll("input")].some(i => i.type === "password" || /^cc-/.test(i.autocomplete || "") ||
        /card.?num|cc-?num|cvc|cvv|csc|security.?code/i.test((i.name || "") + " " + (i.id || "") + " " + (i.getAttribute("aria-label") || "")));
    """#

    /// Numbers the visible interactive elements (data-arclite-ref) and lists them. Password and card values are never returned.
    static let snapshot = #"""
    const visible = el => { const r = el.getBoundingClientRect(), s = getComputedStyle(el);
        return r.width > 0 && r.height > 0 && s.visibility !== "hidden" && s.display !== "none"; };
    const secret = el => el.type === "password" || /^cc-/.test(el.autocomplete || "") ||
        /card.?num|cc-?num|cvc|cvv|csc|security.?code/i.test((el.name || "") + " " + (el.id || "") + " " + (el.getAttribute("aria-label") || ""));
    const nameOf = el => (el.getAttribute("aria-label") || (el.labels && el.labels[0] && el.labels[0].innerText) || el.innerText ||
        (secret(el) ? "" : el.value) || el.placeholder || el.title || el.alt || el.name || "").trim().replace(/\s+/g, " ").slice(0, 100);
    const sel = 'a[href], button, input:not([type=hidden]), textarea, select, [role=button], [role=link], [role=tab], ' +
        '[role=menuitem], [role=checkbox], [role=option], [role=switch], [role=combobox], [contenteditable=""], [contenteditable=true], summary, iframe';
    const out = []; let n = 0;
    document.querySelectorAll("[data-arclite-ref]").forEach(e => e.removeAttribute("data-arclite-ref"));
    for (const el of document.querySelectorAll(sel)) {
        if (!visible(el)) continue;
        if (++n > limit) break;
        el.setAttribute("data-arclite-ref", String(n));
        const tag = el.tagName.toLowerCase(), item = { ref: prefix + n, role: el.getAttribute("role") || (tag === "a" ? "link" : tag), name: nameOf(el) };
        if (tag === "iframe") { item.src = el.src; item.name = el.title || el.name || ""; }
        if (tag === "input") {
            item.type = el.type;
            if (el.type === "checkbox" || el.type === "radio") item.checked = el.checked;
            else if (el.type === "file") item.files = [...(el.files || [])].map(f => f.name);
            else item.value = secret(el) ? (el.value ? "(hidden)" : "") : el.value;
        }
        if (tag === "textarea" || tag === "select") item.value = el.value;
        if (tag === "a") item.href = el.href;
        if (el.disabled) item.disabled = true;
        out.push(item);
    }
    const headings = [...document.querySelectorAll("h1, h2, h3")].filter(visible).slice(0, 30).map(h => h.tagName + ": " + h.innerText.trim().slice(0, 100));
    return { url: location.href, title: document.title, headings, elements: out, more: n > limit };
    """#

    static let act = find + #"""
    const el = findEl(ref, selector, text);
    if (!el) throw new Error("element not found" + (ref ? " (ref " + ref + "; take a new snapshot, refs change)" : ""));
    el.scrollIntoView({ block: "center", inline: "center" });
    const r = el.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
    const mouse = (type) => el.dispatchEvent(new (type.startsWith("pointer") ? PointerEvent : MouseEvent)(type,
        { bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y, view: window }));
    if (action === "hover") { mouse("pointerover"); mouse("mouseover"); mouse("pointerenter"); mouse("mouseenter"); mouse("mousemove"); return "hovered " + describe(el); }
    if (action === "click") {
        el.focus && el.focus();
        mouse("pointerdown"); mouse("mousedown"); mouse("pointerup"); mouse("mouseup");
        el.click();
        return "clicked " + describe(el);
    }
    el.focus();
    if (el.isContentEditable) { document.execCommand("selectAll", false, null); document.execCommand("insertText", false, value); }
    else if (el.tagName === "SELECT") {
        const opt = [...el.options].find(o => o.value === value || o.text.trim() === value);
        if (!opt) throw new Error("no option " + value);
        el.value = opt.value;
    } else if (el.type === "checkbox" || el.type === "radio") {
        const want = !["false", "0", "off", "no", ""].includes(value.toLowerCase());
        if (el.checked !== want) el.click();
    } else if (el.type === "file") {
        throw new Error("use arclite_upload for file inputs");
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
