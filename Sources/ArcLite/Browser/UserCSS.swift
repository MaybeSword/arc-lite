import Foundation
import CoreServices
import WebKit

/// User CSS: one file for every page (`user-css`) plus per-site files (`site-css = domain,path`).
///
/// The pure parts (domain matching, path resolution, JS escaping, script building) live in `UserCSS`
/// so they can be unit tested. `UserCSSInjector` owns the WebKit and file-watching side.
///
/// Domain rules (decided here, documented in docs/user-css.md):
/// - Matching is case-insensitive and covers the domain itself plus every subdomain.
/// - A leading `www.` in the configured domain is ignored, so `www.example.com` behaves like `example.com`.
///   Page hosts are never stripped: `www.example.com` already matches `example.com` as a subdomain.
/// - A scheme, port, path, leading `*.` or `.`, and a trailing `.` in the configured domain are ignored.
enum UserCSS {
    static let styleElementID = "arclite-user-css"
    /// Our scripts run in their own content world: page scripts cannot see or redefine them. The DOM is shared, so the style still applies.
    static let worldName = "arclite-user-css"
    /// First line of our script, so live updates can find and replace it.
    static let marker = "/*arclite-user-css*/"

    struct Site: Equatable {
        let domain: String
        let file: URL
    }

    struct Payload: Equatable {
        var all: String = ""
        var sites: [(domain: String, css: String)] = []
        static func == (a: Payload, b: Payload) -> Bool {
            a.all == b.all && a.sites.map(\.domain) == b.sites.map(\.domain) && a.sites.map(\.css) == b.sites.map(\.css)
        }
        var isEmpty: Bool { all.isEmpty && sites.allSatisfy { $0.css.isEmpty } }
    }

    // MARK: Domains

    static func normalizeDomain(_ raw: String) -> String {
        var d = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = d.range(of: "://") { d = String(d[r.upperBound...]) }
        if let i = d.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { d = String(d[..<i]) }
        if let i = d.firstIndex(of: ":") { d = String(d[..<i]) }
        if d.hasPrefix("*.") { d.removeFirst(2) }
        while d.hasPrefix(".") { d.removeFirst() }
        while d.hasSuffix(".") { d.removeLast() }
        if d.hasPrefix("www.") && d.count > 4 { d.removeFirst(4) }
        return d
    }

    static func normalizeHost(_ raw: String) -> String {
        var h = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        return h
    }

    /// True when `host` is `domain` or one of its subdomains.
    static func matches(host: String, domain: String) -> Bool {
        let h = normalizeHost(host), d = normalizeDomain(domain)
        guard !h.isEmpty, !d.isEmpty else { return false }
        return h == d || h.hasSuffix("." + d)
    }

    /// The CSS a page on `host` gets: the global CSS, then each matching site's CSS in config order.
    static func css(for host: String, in p: Payload) -> String {
        var css = p.all
        for s in p.sites where !s.css.isEmpty && matches(host: host, domain: s.domain) {
            css += (css.isEmpty ? "" : "\n") + s.css
        }
        return css
    }

    // MARK: Paths

    /// `~` expands to home; relative paths are relative to the config directory.
    static func resolve(_ path: String, base: URL) -> URL? {
        let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return nil }
        return ConfigValue.expandPath(p, relativeTo: base).standardizedFileURL
    }

    /// Parses a `site-css` value (`domain,path`).
    static func site(_ value: String, base: URL) -> Site? {
        let parts = value.split(separator: ",", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let d = normalizeDomain(parts[0])
        guard !d.isEmpty, let file = resolve(parts[1], base: base) else { return nil }
        return Site(domain: d, file: file)
    }

    /// The files the config points at, resolved.
    static func sources(from c: Config, base: URL) -> (all: URL?, sites: [Site]) {
        (resolve(c.string("user-css"), base: base), c.all("site-css").compactMap { site($0, base: base) })
    }

    /// Reads every file. Unreadable files contribute nothing and are returned in `failures`.
    static func load(all: URL?, sites: [Site]) -> (Payload, failures: [URL]) {
        var failures: [URL] = []
        func read(_ u: URL) -> String {
            if let s = try? String(contentsOf: u, encoding: .utf8) { return s }
            failures.append(u)
            return ""
        }
        let p = Payload(all: all.map(read) ?? "", sites: sites.map { ($0.domain, read($0.file)) })
        return (p, failures)
    }

    // MARK: JavaScript

    /// A double-quoted JS string literal for any text. Escapes quotes, backslashes, all control
    /// characters (including NUL), U+2028/U+2029 and `<`/`>` (so `</script>` and `<!--` can't appear).
    static func jsString(_ s: String) -> String {
        var out = "\""
        out.reserveCapacity(s.utf8.count + 2)
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "<", ">", "\u{2028}", "\u{2029}":
                out += String(format: "\\u%04x", u.value)
            default:
                if u.value < 0x20 || (0x7F...0x9F).contains(u.value) {
                    out += String(format: "\\u%04x", u.value)
                } else {
                    out.unicodeScalars.append(u)
                }
            }
        }
        return out + "\""
    }

    /// A JS function expression `function(host){...}` returning the CSS for a host.
    /// Mirrors `css(for:in:)`; tests check the two agree.
    static func selectorJS(_ p: Payload) -> String {
        let sites = p.sites.filter { !$0.css.isEmpty }
            .map { "[\(jsString(normalizeDomain($0.domain))),\(jsString($0.css))]" }.joined(separator: ",")
        return """
        function(host){var h=String(host||'').toLowerCase().replace(/\\.+$/,''),css=\(jsString(p.all)),s=[\(sites)];\
        for(var i=0;i<s.length;i++){var d=s[i][0];if(h&&(h===d||h.slice(-(d.length+1))==='.'+d))css+=(css?'\\n':'')+s[i][1];}\
        return css;}
        """
    }

    /// The script injected at document start in every frame, and re-run on live updates.
    /// Empty CSS removes our style element, so turning CSS off also applies live.
    static func script(_ p: Payload) -> String {
        """
        \(marker)(function(){var css=(\(selectorJS(p)))(location.hostname),id=\(jsString(styleElementID));\
        function put(){var e=document.getElementById(id);if(!css){if(e)e.remove();return;}\
        if(!e){e=document.createElement('style');e.id=id;(document.head||document.documentElement).appendChild(e);}\
        if(e.textContent!==css)e.textContent=css;}\
        if(document.documentElement)put();else document.addEventListener('DOMContentLoaded',put);})();
        """
    }
}

/// Keeps every web view's user CSS in sync with the config and the CSS files.
/// Files are watched with FSEvents on their folders (survives editors that save by replacing the file).
/// Folders that don't exist yet can't be watched; those fall back to polling every `user-css-poll-interval`.
final class UserCSSInjector {
    /// Called on the main queue when the CSS changed; apply `update(_:)` to each live web view.
    var onChange: (() -> Void)?

    private let world = WKContentWorld.world(name: UserCSS.worldName)
    private(set) var source = UserCSS.script(UserCSS.Payload())
    private(set) var payload = UserCSS.Payload()
    private var files: (all: URL?, sites: [UserCSS.Site]) = (nil, [])
    private var latency: TimeInterval = 0.1
    private var pollInterval: TimeInterval = 0
    private var stream: FSEventStreamRef?
    private var watchedDirs: Set<String> = []
    private var pollTimer: Timer?
    private var debounce: DispatchWorkItem?
    /// Paths already reported as unreadable, so the user gets one notice per file, not one per save.
    private var reported: Set<String> = []

    deinit { stopStream(); pollTimer?.invalidate() }

    var userScript: WKUserScript {
        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
    }

    /// Adds the current script to a new web view's configuration.
    func install(into ucc: WKUserContentController) {
        ucc.addUserScript(userScript)
    }

    /// Swaps the script in a live web view and re-runs it in the main frame.
    /// Subframes get the new CSS on their next load (WebKit has no public API to run JS in every frame).
    func update(_ w: WKWebView) {
        let ucc = w.configuration.userContentController
        // WKUserContentController can only remove all scripts, so put back everyone else's.
        let others = ucc.userScripts.filter { !$0.source.hasPrefix(UserCSS.marker) }
        ucc.removeAllUserScripts()
        others.forEach(ucc.addUserScript)
        ucc.addUserScript(userScript)
        w.evaluateJavaScript(source, in: nil, in: world, completionHandler: nil)
    }

    /// Re-reads the config: which files, how to watch them.
    func configure(_ c: Config, base: URL) {
        files = UserCSS.sources(from: c, base: base)
        latency = max(0, c.duration("user-css-watch-latency"))
        // 0 disables; anything else is at least 0.5s so a typo like 1ms can't spin the CPU.
        let poll = c.duration("user-css-poll-interval")
        pollInterval = poll > 0 ? max(poll, 0.5) : 0
        let paths = Set(([files.all].compactMap { $0 } + files.sites.map(\.file)).map(\.path))
        reported = reported.intersection(paths)
        refresh()
        rewatch(force: true)
    }

    /// Reloads the files; calls `onChange` if the resulting script differs.
    func refresh() {
        let (p, failures) = UserCSS.load(all: files.all, sites: files.sites)
        for u in failures where !reported.contains(u.path) {
            reported.insert(u.path)
            Log.write("user-css: cannot read \(u.path)")
            ConfigManager.shared.notify?("Can't read CSS file \(u.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))")
        }
        let failed = Set(failures.map(\.path))
        reported = reported.filter { failed.contains($0) }
        let s = UserCSS.script(p)
        guard s != source else { return }
        payload = p
        source = s
        onChange?()
    }

    // MARK: Watching

    private var allFiles: [URL] { [files.all].compactMap { $0 } + files.sites.map(\.file) }

    private func rewatch(force: Bool = false) {
        let fm = FileManager.default
        let dirs = Set(allFiles.flatMap { [$0, $0.resolvingSymlinksInPath()] }.map { $0.deletingLastPathComponent().path })
        let existing = dirs.filter { var d: ObjCBool = false; return fm.fileExists(atPath: $0, isDirectory: &d) && d.boolValue }
        if force || existing != watchedDirs { startStream(Array(existing)) }
        let needPoll = existing.count < dirs.count || (stream == nil && !dirs.isEmpty)
        if needPoll && pollInterval > 0 {
            if pollTimer == nil || pollTimer?.timeInterval != pollInterval {
                pollTimer?.invalidate()
                Log.write("user-css: polling every \(pollInterval)s (folder missing or not watchable)")
                pollTimer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
                    self?.refresh(); self?.rewatch()
                }
            }
        } else {
            pollTimer?.invalidate(); pollTimer = nil
        }
    }

    private func stopStream() {
        if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
        stream = nil
        watchedDirs = []
    }

    private func startStream(_ dirs: [String]) {
        stopStream()
        guard !dirs.isEmpty else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let me = Unmanaged<UserCSSInjector>.fromOpaque(info).takeUnretainedValue()
            me.filesChanged((unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? [])
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, cb, &ctx, dirs as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else {
            Log.write("user-css: could not watch \(dirs.joined(separator: ", "))")
            return
        }
        FSEventStreamSetDispatchQueue(s, .main)
        // A stream that won't start must not count as watching, or the polling fallback never kicks in.
        guard FSEventStreamStart(s) else {
            Log.write("user-css: could not start watching \(dirs.joined(separator: ", "))")
            FSEventStreamInvalidate(s); FSEventStreamRelease(s)
            return
        }
        stream = s
        watchedDirs = Set(dirs)
    }

    /// Real path of the folder plus the file name, so `/tmp/x.css` and `/private/tmp/x.css` compare equal
    /// even after the file was deleted (symlink resolution needs the file to exist; the folder still does).
    static func watchKey(_ path: String) -> String {
        let u = URL(fileURLWithPath: path)
        let dir = u.deletingLastPathComponent().path
        let real = realpath(dir, nil).map { p -> String in defer { free(p) }; return String(cString: p) } ?? dir
        return real + "/" + u.lastPathComponent
    }

    private func filesChanged(_ paths: [String]) {
        var watched = Set(allFiles.map { Self.watchKey($0.path) })
        // Also catch edits to the target of a symlinked CSS file.
        for f in allFiles { watched.insert(Self.watchKey(f.resolvingSymlinksInPath().path)) }
        let hit = paths.contains { watched.contains(Self.watchKey($0)) }
        guard hit else { return }
        // FSEvents already coalesces by `latency`; this only merges the burst some editors write.
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        debounce = work
        DispatchQueue.main.async(execute: work)
    }
}
