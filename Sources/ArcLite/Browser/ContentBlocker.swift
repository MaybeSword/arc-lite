import CryptoKit
import WebKit

/// Turns the configured filter lists into compiled WebKit content rule lists. Lists named by URL are
/// downloaded (only while content-blocking is on) and cached; compiled lists are cached by WebKit,
/// so a launch with unchanged lists costs a lookup, not a compile.
final class ContentBlocker {
    /// The compiled lists to add to every web view. Empty when blocking is off.
    private(set) var lists: [WKContentRuleList] = []
    /// Called on the main thread when `lists` changes.
    var onChange: (() -> Void)?
    /// Called with a one-line notice for the user.
    var notify: ((String) -> Void)?

    private let dir: URL
    private let store: WKContentRuleListStore?
    private var configKey = ""
    private var generation = 0
    private var refreshTimer: Timer?
    private var lastConfig: Config?
    /// Identifiers of the lists in `lists`, saved so the next launch can install them before any page loads.
    private var activeIDs: [String] = []
    /// true once the saved lists from the last launch were looked up (or there were none).
    private(set) var isReady = false
    private var readyWaiters: [() -> Void] = []
    /// A compile of this launch finished; the startup lists must not replace its result.
    private var compiledThisLaunch = false
    private var activeFile: URL { dir.appendingPathComponent("active.json") }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    init(directory: URL) {
        dir = directory.appendingPathComponent("filters")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = WKContentRuleListStore(url: dir.appendingPathComponent("compiled"))
        loadSavedLists()
    }

    /// Runs `body` once the lists of the last launch are installed, so restored pages never load
    /// unfiltered. Runs at once after startup. Gives up waiting after `timeout`.
    func whenReady(timeout: TimeInterval = 2, _ body: @escaping () -> Void) {
        if isReady { body(); return }
        readyWaiters.append(body)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.becomeReady() }
    }

    private func becomeReady() {
        guard !isReady else { return }
        isReady = true
        let w = readyWaiters
        readyWaiters = []
        w.forEach { $0() }
    }

    /// Looks up the compiled lists the last launch used (a lookup, not a compile: fast).
    private func loadSavedLists() {
        guard let store, let ids = (try? Data(contentsOf: activeFile)).flatMap({ try? JSONDecoder().decode([String].self, from: $0) }),
              !ids.isEmpty else { isReady = true; return }
        var found = [WKContentRuleList?](repeating: nil, count: ids.count)
        let group = DispatchGroup()
        for (i, id) in ids.enumerated() {
            group.enter()
            store.lookUpContentRuleList(forIdentifier: id) { list, _ in found[i] = list; group.leave() }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            // Only a complete set (each list carries its own exceptions, but a missing one blocks less),
            // and only if blocking is still on and no compile of this launch has finished yet.
            let lists = found.compactMap { $0 }
            if lists.count == ids.count, !self.compiledThisLaunch, self.configKey.isEmpty || self.configKey.hasPrefix("true|") {
                self.lists = lists
                self.activeIDs = ids
                self.onChange?()
                Log.write("content blocking: \(lists.count) saved list(s) installed at startup")
            }
            self.becomeReady()
        }
    }

    /// Applies the config. Does nothing when the blocking keys did not change (unless `force`).
    func configure(_ c: Config, force: Bool = false) {
        lastConfig = c
        let enabled = c.bool("content-blocking")
        let sources = c.all("content-blocker-list")
        let allow = c.all("content-blocker-allow")
        let interval = c.duration("content-blocker-update-interval")
        let key = "\(enabled)|\(sources)|\(allow)|\(interval)"
        guard force || key != configKey else { return }
        configKey = key
        generation += 1
        let gen = generation
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard enabled else {
            if !lists.isEmpty { lists = []; onChange?() }
            return
        }
        if interval > 0 {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: max(3600, interval), repeats: true) { [weak self] _ in
                guard let self, let c = self.lastConfig else { return }
                self.configure(c, force: true)
            }
            refreshTimer?.tolerance = 600
        }
        let base = ConfigManager.configDirectory
        fetch(sources, base: base, maxAge: interval) { [weak self] texts in
            DispatchQueue.global(qos: .userInitiated).async {
                let joined = texts.map(\.text).joined(separator: "\n")
                let converted = FilterList.convert(joined)
                let chunks: [[[String: Any]]]
                do { chunks = try FilterList.chunks(converted, allow: allow) } catch {
                    Log.write("content blocking: filter lists too large: \(error); keeping the current rules")
                    DispatchQueue.main.async {
                        guard let self, gen == self.generation else { return }
                        self.notify?("Content blocking: the filter lists are too large (\(error)). Keeping the current rules.")
                    }
                    return
                }
                let hash = SHA256.hash(data: Data("\(FilterList.converterVersion)|\(allow)|\(joined)".utf8))
                    .prefix(8).map { String(format: "%02x", $0) }.joined()
                Log.write("content blocking: \(texts.count) list(s), \(converted.rules.count) rule(s), \(converted.exceptions.count) exception(s) (\(converted.widenedExceptions) widened, \(converted.skippedExceptions) left out), \(converted.skipped) skipped, \(chunks.count) compiled list(s)")
                DispatchQueue.main.async {
                    guard let self, gen == self.generation else { return }
                    self.compile(chunks, hash: hash, gen: gen, sourceCount: texts.count, expected: sources.count, ruleCount: converted.rules.count)
                }
            }
        }
    }

    // MARK: Fetch

    private func cacheFile(for url: URL) -> URL {
        let h = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("\(h).txt")
    }

    /// Reads local lists and downloads URL lists older than `maxAge` (0 = download once, then keep).
    /// A failed download falls back to the cached copy. Calls back on the main thread.
    private func fetch(_ sources: [String], base: URL, maxAge: TimeInterval, done: @escaping ([(source: String, text: String)]) -> Void) {
        let group = DispatchGroup()
        var texts = [(source: String, text: String)?](repeating: nil, count: sources.count)
        for (i, src) in sources.enumerated() {
            if let u = URL(string: src), let s = u.scheme?.lowercased(), s == "https" || s == "http" {
                let cache = cacheFile(for: u)
                let age = (try? cache.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                    .map { Date().timeIntervalSince($0) }
                let cached = { try? String(contentsOf: cache, encoding: .utf8) }
                if let age, maxAge == 0 || age < maxAge, let t = cached() { texts[i] = (src, t); continue }
                group.enter()
                Self.session.dataTask(with: u) { data, resp, err in
                    defer { group.leave() }
                    let ok = (resp as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
                    if ok, let data, data.count < 30 << 20, let t = String(data: data, encoding: .utf8) {
                        try? data.write(to: cache, options: .atomic)
                        DispatchQueue.main.async { texts[i] = (src, t) }
                    } else {
                        Log.write("content blocking: cannot download \(src): \(err?.localizedDescription ?? "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)")")
                        let t = cached()
                        DispatchQueue.main.async { texts[i] = t.map { (src, $0) } }
                    }
                }.resume()
            } else {
                let file = ConfigValue.expandPath(src, relativeTo: base)
                if let t = try? String(contentsOf: file, encoding: .utf8) { texts[i] = (src, t) }
                else { Log.write("content blocking: cannot read \(file.path)") }
            }
        }
        // The data task callbacks hop to main before leaving the group, so `texts` is complete here.
        group.notify(queue: .main) {
            DispatchQueue.main.async { done(texts.compactMap { $0 }) }
        }
    }

    // MARK: Compile

    private func compile(_ chunks: [[[String: Any]]], hash: String, gen: Int, sourceCount: Int, expected: Int, ruleCount: Int) {
        guard let store else { return }
        let ids = chunks.indices.map { "arclite-\(hash)-\($0)" }
        var result = [WKContentRuleList?](repeating: nil, count: chunks.count)
        var failed = 0
        let group = DispatchGroup()
        for (i, chunk) in chunks.enumerated() {
            group.enter()
            store.lookUpContentRuleList(forIdentifier: ids[i]) { found, _ in
                if let found { result[i] = found; group.leave(); return }
                self.compileChunk(chunk, id: ids[i], store: store) { list in
                    if list == nil { failed += 1 }
                    result[i] = list
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self, gen == self.generation else { return }
            let new = result.compactMap { $0 }
            // A partial or empty result never replaces a working set: keep the last good generation
            // (and its compiled files) until an update compiles completely.
            let complete = Self.isComplete(failed: failed, sourceCount: sourceCount, compiled: new.count, expected: expected)
            if failed > 0 { self.notify?("Content blocking: \(failed) of \(chunks.count) rule list(s) failed to compile (see log)") }
            if sourceCount < expected { self.notify?("Content blocking could read only \(sourceCount) of \(expected) filter lists (see log)") }
            // A saved set may still be loading at startup. An incomplete refresh must not
            // invalidate its files or suppress its callback before it has a chance to install.
            if !complete && !self.isReady { return }
            if !Self.shouldReplace(complete: complete, haveActive: !self.lists.isEmpty) {
                Log.write("content blocking: update incomplete; keeping the \(self.lists.count) list(s) already active")
                self.compiledThisLaunch = true
                return
            }
            self.compiledThisLaunch = true
            self.lists = new
            self.activeIDs = complete ? ids : ids.enumerated().filter { result[$0.offset] != nil }.map(\.element)
            self.onChange?()
            if let d = try? JSONEncoder().encode(self.activeIDs) { try? d.write(to: self.activeFile, options: .atomic) }
            // Drop compiled lists from older list versions, keeping whatever is active now.
            let keep = Set(self.activeIDs)
            store.getAvailableContentRuleListIdentifiers { have in
                for old in (have ?? []) where !keep.contains(old) { store.removeContentRuleList(forIdentifier: old) { _ in } }
            }
            Log.write("content blocking: \(self.lists.count) compiled list(s) active, \(ruleCount) rule(s)")
        }
    }

    /// A compile result is complete when every list compiled from at least one readable source.
    static func isComplete(failed: Int, sourceCount: Int, compiled: Int, expected: Int? = nil) -> Bool {
        sourceCount == (expected ?? sourceCount) && failed == 0 && sourceCount > 0 && compiled > 0
    }

    /// An incomplete result replaces the active lists only when there are none (something beats nothing).
    static func shouldReplace(complete: Bool, haveActive: Bool) -> Bool { complete || !haveActive }

    /// Compiles one list. If WebKit rejects it (a selector it can't parse), retries without the
    /// element hiding rules, so network blocking still works.
    private func compileChunk(_ chunk: [[String: Any]], id: String, store: WKContentRuleListStore, done: @escaping (WKContentRuleList?) -> Void) {
        func encode(_ rules: [[String: Any]]) -> String? {
            (try? JSONSerialization.data(withJSONObject: rules)).flatMap { String(data: $0, encoding: .utf8) }
        }
        guard let json = encode(chunk) else { done(nil); return }
        store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json) { list, err in
            if let list { done(list); return }
            Log.write("content blocking: compile failed: \(err?.localizedDescription ?? "unknown"); retrying without element hiding")
            let network = chunk.filter { ($0["action"] as? [String: Any])?["type"] as? String != "css-display-none" }
            guard network.count < chunk.count, let json2 = encode(network) else { done(nil); return }
            store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json2) { list, err in
                if list == nil { Log.write("content blocking: compile failed again: \(err?.localizedDescription ?? "unknown")") }
                done(list)
            }
        }
    }
}
