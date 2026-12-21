import AppKit
import WebKit

/// Page Watch: "Watch This Page" checks a page's text (a CSS selector or the whole page)
/// every few minutes in the background and posts a macOS notification when it changes.
/// The pure diff, normalization and scheduling rules live in `PageWatch` so they are unit tested;
/// the store persists watches as JSON and `PageWatchService` runs the checks.
enum PageWatch {
    static let defaultInterval: TimeInterval = 300
    static let minInterval: TimeInterval = 60
    static let maxInterval: TimeInterval = 7 * 24 * 60 * 60
    /// Bounds what one watch stores and diffs on very large pages.
    static let maxTextLength = 200_000
    private static let maxDiffCells = 1_000_000

    struct Watch: Codable, Equatable, Identifiable {
        var id: UUID
        var url: String
        var title: String
        /// Trimmed CSS selector; empty watches the whole page text.
        var selector: String
        /// Seconds between checks.
        var interval: TimeInterval
        var space: String?
        var storeID: UUID?
        /// Last normalized text seen.
        var text: String
        var createdAt: Date
        var lastChecked: Date?
        var lastChanged: Date?
        var lastError: String?

        init(id: UUID = UUID(), url: String, title: String = "", selector: String = "",
             interval: TimeInterval = PageWatch.defaultInterval, space: String? = nil, storeID: UUID? = nil,
             text: String = "", createdAt: Date = Date(), lastChecked: Date? = nil,
             lastChanged: Date? = nil, lastError: String? = nil) {
            self.id = id
            self.url = url
            self.title = title
            self.selector = selector
            self.interval = interval
            self.space = space
            self.storeID = storeID
            self.text = text
            self.createdAt = createdAt
            self.lastChecked = lastChecked
            self.lastChanged = lastChanged
            self.lastError = lastError
        }

        private enum CodingKeys: String, CodingKey {
            case id, url, title, selector, interval, space, storeID, text, createdAt, lastChecked, lastChanged, lastError
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
            selector = try c.decodeIfPresent(String.self, forKey: .selector) ?? ""
            interval = try c.decodeIfPresent(TimeInterval.self, forKey: .interval) ?? PageWatch.defaultInterval
            space = try c.decodeIfPresent(String.self, forKey: .space)
            storeID = try c.decodeIfPresent(UUID.self, forKey: .storeID)
            text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
            createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
            lastChecked = try c.decodeIfPresent(Date.self, forKey: .lastChecked)
            lastChanged = try c.decodeIfPresent(Date.self, forKey: .lastChanged)
            lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        }
    }

    struct Change: Equatable {
        var added: [String]
        var removed: [String]

        var summary: String {
            switch (added.isEmpty, removed.isEmpty) {
            case (false, true):
                return "\(added.count) line\(added.count == 1 ? "" : "s") added"
            case (true, false):
                return "\(removed.count) line\(removed.count == 1 ? "" : "s") removed"
            default:
                return "\(added.count) added, \(removed.count) removed"
            }
        }

        /// The first changed line, shortened for a notification body.
        var preview: String? {
            guard var line = added.first ?? removed.first else { return nil }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return nil }
            return line.count > 90 ? String(line.prefix(89)) + "…" : line
        }
    }

    enum ExtractionFailure: Error, Equatable, LocalizedError {
        case badSelector, selectorNotFound, malformed

        var errorDescription: String? {
            switch self {
            case .badSelector: return "that CSS selector isn’t valid"
            case .selectorNotFound: return "no element matches that selector"
            case .malformed: return "couldn’t read the page text"
            }
        }
    }

    // MARK: Text

    /// Collapses runs of whitespace and drops blank lines, so layout-only edits do not notify.
    /// Also bounds the stored text of very large pages.
    static func normalize(_ text: String) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = []
        for raw in unified.split(separator: "\n", omittingEmptySubsequences: false) {
            let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !collapsed.isEmpty { lines.append(collapsed) }
        }
        let joined = lines.joined(separator: "\n")
        guard joined.count > maxTextLength else { return joined }
        let end = joined.index(joined.startIndex, offsetBy: maxTextLength)
        let cut = joined[..<end]
        if let newline = cut.lastIndex(of: "\n") { return String(cut[..<newline]) }
        return String(cut)
    }

    /// Line-level difference between two texts, or nil when their normalized forms are equal.
    /// Trims the common prefix and suffix first, then does an LCS for ordinary change sizes and
    /// falls back to a multiset difference on enormous pages.
    static func change(from old: String, to new: String) -> Change? {
        let a = lines(normalize(old)), b = lines(normalize(new))
        guard a != b else { return nil }
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
              a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let oldMid = Array(a[prefix..<(a.count - suffix)])
        let newMid = Array(b[prefix..<(b.count - suffix)])
        if oldMid.isEmpty { return Change(added: newMid, removed: []) }
        if newMid.isEmpty { return Change(added: [], removed: oldMid) }
        let n = oldMid.count, m = newMid.count
        if n <= maxDiffCells / m {
            let width = m + 1
            var dp = [Int32](repeating: 0, count: (n + 1) * width)
            for i in 1...n {
                let line = oldMid[i - 1]
                for j in 1...m {
                    if line == newMid[j - 1] {
                        dp[i * width + j] = dp[(i - 1) * width + (j - 1)] + 1
                    } else {
                        dp[i * width + j] = max(dp[(i - 1) * width + j], dp[i * width + (j - 1)])
                    }
                }
            }
            var added: [String] = [], removed: [String] = []
            var i = n, j = m
            while i > 0 || j > 0 {
                if i > 0, j > 0, oldMid[i - 1] == newMid[j - 1] {
                    i -= 1; j -= 1
                } else if j > 0, i == 0 || dp[i * width + (j - 1)] >= dp[(i - 1) * width + j] {
                    added.append(newMid[j - 1]); j -= 1
                } else {
                    removed.append(oldMid[i - 1]); i -= 1
                }
            }
            return Change(added: Array(added.reversed()), removed: Array(removed.reversed()))
        }
        var remaining: [String: Int] = [:]
        for line in oldMid { remaining[line, default: 0] += 1 }
        var added: [String] = [], removed: [String] = []
        for line in newMid {
            if let c = remaining[line], c > 0 { remaining[line] = c - 1 } else { added.append(line) }
        }
        for line in oldMid {
            if let c = remaining[line], c > 0 { remaining[line] = c - 1; removed.append(line) }
        }
        return Change(added: added, removed: removed)
    }

    private static func lines(_ normalized: String) -> [String] {
        normalized.isEmpty ? [] : normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    // MARK: Extraction

    /// JavaScript for a page's main frame. Returns `{ text: "..." }`, `{ error: "badSelector" }`
    /// or `{ error: "selectorNotFound" }`.
    static func extractionScript(selector: String) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: [selector], options: []))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return """
        (() => {
          const selector = (\(json))[0];
          if (selector) {
            let nodes;
            try { nodes = document.querySelectorAll(selector); }
            catch (e) { return { error: "badSelector" }; }
            if (!nodes.length) return { error: "selectorNotFound" };
            const parts = [];
            for (const n of nodes) {
              const t = (n.innerText !== undefined ? n.innerText : n.textContent) || "";
              if (t.trim()) parts.push(t);
            }
            return { text: parts.join("\\n") };
          }
          const root = document.body || document.documentElement;
          return { text: root ? (root.innerText || root.textContent || "") : "" };
        })()
        """
    }

    static func parseExtraction(_ value: Any?) -> Result<String, ExtractionFailure> {
        var dict: [String: Any]?
        if let d = value as? [String: Any] {
            dict = d
        } else if let s = value as? String, let data = s.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) {
            dict = obj as? [String: Any]
        }
        guard let d = dict else { return .failure(.malformed) }
        if let error = d["error"] as? String {
            switch error {
            case "badSelector": return .failure(.badSelector)
            case "selectorNotFound": return .failure(.selectorNotFound)
            default: return .failure(.malformed)
            }
        }
        guard let text = d["text"] as? String else { return .failure(.malformed) }
        return .success(text)
    }

    // MARK: Schedule

    /// Parses minutes typed in the watch prompt. Accepts fractions (1.5), bounded to 1 minute
    /// through one week.
    static func interval(minutesText: String) -> TimeInterval? {
        guard let minutes = Double(minutesText.trimmingCharacters(in: .whitespacesAndNewlines)),
              minutes.isFinite, minutes * 60 >= minInterval, minutes * 60 <= maxInterval else { return nil }
        return minutes * 60
    }

    /// The configured default (or 5 minutes), kept within the allowed range.
    static func configuredInterval(_ configured: TimeInterval) -> TimeInterval {
        let value = configured > 0 ? configured : defaultInterval
        return min(maxInterval, max(minInterval, value))
    }

    static func minutesInput(_ interval: TimeInterval) -> String {
        String(format: "%g", interval / 60)
    }

    static func intervalLabel(_ interval: TimeInterval) -> String {
        let minutes = interval / 60
        return minutes == minutes.rounded() ? "\(Int(minutes)) min" : String(format: "%.1f min", minutes)
    }

    /// A watch can never check more often than once a minute, even if its file was edited.
    static func effectiveInterval(_ watch: Watch) -> TimeInterval {
        let value = watch.interval.isFinite ? watch.interval : defaultInterval
        return min(maxInterval, max(minInterval, value))
    }

    static func isDue(_ watch: Watch, now: Date) -> Bool {
        guard let last = watch.lastChecked else { return true }
        return now.timeIntervalSince(last) >= effectiveInterval(watch)
    }

    static func due(_ watches: [Watch], now: Date) -> [Watch] {
        watches.filter { isDue($0, now: now) }
    }

    static func nextCheck(_ watch: Watch) -> Date {
        (watch.lastChecked ?? .distantPast).addingTimeInterval(effectiveInterval(watch))
    }

    // MARK: Notification text

    static func notificationTitle(for watch: Watch) -> String {
        let host = URL(string: watch.url)?.host ?? watch.url
        let title = watch.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title.isEmpty ? host : title
        let shortened = name.count > 120 ? String(name.prefix(119)) + "…" : name
        return "Page changed: \(shortened)"
    }

    static func notificationBody(for change: Change) -> String {
        guard let preview = change.preview else { return change.summary }
        return "\(change.summary) — \(preview)"
    }
}

/// Watches saved to page-watches.json beside state.json. (`file: nil` is an in-memory store.)
final class PageWatchStore {
    private(set) var watches: [PageWatch.Watch] = []
    private let file: URL?

    init(file: URL?) {
        self.file = file
        load()
    }

    private func load() {
        guard let file, let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let saved = try? decoder.decode([PageWatch.Watch].self, from: data) else {
            Log.write("page-watch: cannot read \(file.path); starting with no watches")
            return
        }
        watches = saved.filter { watch in
            guard let scheme = URL(string: watch.url)?.scheme?.lowercased() else { return false }
            return scheme == "http" || scheme == "https"
        }
    }

    func save() {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try encoder.encode(watches)
            try data.write(to: file, options: .atomic)
        } catch {
            Log.write("page-watch: cannot save \(file.path): \(error)")
        }
    }

    /// Adds a watch or replaces the one for the same URL and selector. Returns true when added.
    @discardableResult
    func upsert(_ watch: PageWatch.Watch) -> Bool {
        if let i = watches.firstIndex(where: { $0.id == watch.id || ($0.url == watch.url && $0.selector == watch.selector && $0.storeID == watch.storeID) }) {
            watches[i] = watch
            save()
            return false
        }
        watches.append(watch)
        save()
        return true
    }

    /// Edits a watch in place and saves. Nil if it was removed meanwhile.
    @discardableResult
    func update(id: UUID, _ edit: (inout PageWatch.Watch) -> Void) -> PageWatch.Watch? {
        guard let i = watches.firstIndex(where: { $0.id == id }) else { return nil }
        edit(&watches[i])
        save()
        return watches[i]
    }

    @discardableResult
    func remove(url: String, storeID: UUID) -> Int {
        let before = watches.count
        watches.removeAll { $0.url == url && $0.storeID == storeID }
        let removed = before - watches.count
        if removed > 0 { save() }
        return removed
    }
}

enum PageWatchCheckError: LocalizedError {
    case timeout, contentProcess

    var errorDescription: String? {
        switch self {
        case .timeout: return "timed out"
        case .contentProcess: return "page process ended"
        }
    }
}

/// Loads a watched URL in an offscreen WKWebView (with its Space's cookies) and extracts its text.
private final class PageWatchLoader: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private let url: URL
    private let selector: String
    private var completion: ((Result<String, Error>) -> Void)?
    private var timeout: Timer?

    init(browser: BrowserController, space: Space, url: URL, selector: String) {
        self.url = url
        self.selector = selector
        let cfg = browser.makeConfiguration(for: space)
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 900), configuration: cfg)
        let ua = browser.config.string("user-agent")
        if !ua.isEmpty { webView.customUserAgent = ua }
        super.init()
    }

    func load(timeout seconds: TimeInterval = 30, completion: @escaping (Result<String, Error>) -> Void) {
        self.completion = completion
        webView.navigationDelegate = self
        let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            self?.finish(.failure(PageWatchCheckError.timeout))
        }
        RunLoop.main.add(t, forMode: .common)
        timeout = t
        // Always fetch fresh text; a cached copy would hide changes.
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        webView.load(request)
    }

    func cancel() {
        timeout?.invalidate()
        timeout = nil
        completion = nil
        webView.navigationDelegate = nil
        webView.stopLoading()
        MediaTracker.uninstall(from: webView.configuration.userContentController)
    }

    private func finish(_ result: Result<String, Error>) {
        guard let completion else { return }
        self.completion = nil
        timeout?.invalidate()
        timeout = nil
        webView.navigationDelegate = nil
        webView.stopLoading()
        MediaTracker.uninstall(from: webView.configuration.userContentController)
        completion(result)
    }

    private static func isCancellation(_ error: Error) -> Bool {
        let e = error as NSError
        return (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled)
            || (e.domain == "WebKitErrorDomain" && e.code == 102)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame, let response = navigationResponse.response as? HTTPURLResponse,
           response.statusCode >= 400 {
            decisionHandler(.cancel)
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard completion != nil else { return }
        webView.evaluateJavaScript(PageWatch.extractionScript(selector: selector)) { [weak self] value, error in
            guard let self, self.completion != nil else { return }
            if let error { self.finish(.failure(error)); return }
            switch PageWatch.parseExtraction(value) {
            case .success(let text): self.finish(.success(text))
            case .failure(let failure): self.finish(.failure(failure))
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard !Self.isCancellation(error) else { return }
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard !Self.isCancellation(error) else { return }
        finish(.failure(error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(PageWatchCheckError.contentProcess))
    }
}

/// Owns the persisted watches, the background timer and the offscreen checks.
final class PageWatchService {
    let store: PageWatchStore
    weak var browser: BrowserController?
    private var timer: Timer?
    private var active: [UUID: PageWatchLoader] = [:]
    private var forceQueue = Set<UUID>()
    private let tickInterval: TimeInterval = 10
    private let maxConcurrent = 2

    init(directory: URL = SavedState.directory) {
        store = PageWatchStore(file: directory.appendingPathComponent("page-watches.json"))
    }

    deinit {
        timer?.invalidate()
        active.values.forEach { $0.cancel() }
    }

    func attach(_ browser: BrowserController) {
        self.browser = browser
        timer?.invalidate()
        let t = Timer(timeInterval: tickInterval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // Due watches from before launch are checked shortly after the session is restored.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.tick() }
    }

    /// Starts any due watches, or every watch when `force` is true (the command bar action).
    func tick(force: Bool = false) {
        guard let browser else { return }
        if force { forceQueue.formUnion(store.watches.map(\.id)) }
        let ids = Set(store.watches.map(\.id))
        forceQueue.formIntersection(ids)
        let due = Set(PageWatch.due(store.watches, now: Date()).map(\.id))
        let slots = max(0, maxConcurrent - active.count)
        guard slots > 0 else { return }
        let candidates = store.watches.filter {
            (forceQueue.contains($0.id) || due.contains($0.id)) && active[$0.id] == nil
        }
        for watch in candidates {
            guard active.count < maxConcurrent else { break }
            forceQueue.remove(watch.id)
            start(watch, browser: browser)
        }
    }

    @discardableResult
    func remove(url: String, storeID: UUID) -> Int {
        let ids = Set(store.watches.filter { $0.url == url && $0.storeID == storeID }.map(\.id))
        let removed = store.remove(url: url, storeID: storeID)
        for id in ids {
            active.removeValue(forKey: id)?.cancel()
            forceQueue.remove(id)
        }
        return removed
    }

    func upsert(_ watch: PageWatch.Watch) -> Bool {
        // An older check must not replace the new baseline.
        active.removeValue(forKey: watch.id)?.cancel()
        forceQueue.remove(watch.id)
        return store.upsert(watch)
    }

    private func start(_ watch: PageWatch.Watch, browser: BrowserController) {
        guard let url = URL(string: watch.url), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            Log.write("page-watch: invalid URL \(watch.url)")
            return
        }
        guard let space = browser.spaces.first(where: { $0.storeID == watch.storeID && !$0.isPrivate }) else { return }
        let loader = PageWatchLoader(browser: browser, space: space, url: url, selector: watch.selector)
        active[watch.id] = loader
        loader.load { [weak self, weak loader] result in
            guard let self, let loader, self.active[watch.id] === loader else { return }
            self.active[watch.id] = nil
            var change: PageWatch.Change?
            var failure: String?
            let updated = self.store.update(id: watch.id) { current in
                current.lastChecked = Date()
                switch result {
                case .success(let raw):
                    let normalized = PageWatch.normalize(raw)
                    if let c = PageWatch.change(from: current.text, to: normalized) {
                        change = c
                        current.text = normalized
                        current.lastChanged = Date()
                    }
                    current.lastError = nil
                case .failure(let error):
                    failure = error.localizedDescription
                    current.lastError = failure
                }
            }
            if let updated, let change {
                Log.write("page-watch: \(updated.url) changed (\(change.summary))")
                browser.pageTools.notifications.postLocalNotification(
                    title: PageWatch.notificationTitle(for: updated),
                    body: PageWatch.notificationBody(for: change))
            } else if updated == nil {
                // Removed while the check was in flight.
            } else if let failure {
                Log.write("page-watch: \(watch.url) check failed: \(failure)")
            }
            self.tick()
        }
    }
}

// MARK: - Browser commands

extension BrowserController {
    /// Command bar entries for Page Watch.
    func pageWatchCommands() -> [CommandBar.Item] {
        guard !activeSpace.isPrivate else { return [] }
        let storeID = activeSpace.storeID
        let url = activeTab?.url?.absoluteString
        let here = url.map { u in pageWatch.store.watches.filter { $0.url == u && $0.storeID == storeID } } ?? []
        var out: [CommandBar.Item] = [
            .init(title: "Watch This Page", subtitle: "Check a CSS selector or the page text every few minutes and notify on change",
                  icon: "clock") { [weak self] in self?.promptWatchPage() },
        ]
        if !here.isEmpty {
            out.append(.init(title: "Stop Watching This Page", subtitle: "\(here.count) watch\(here.count == 1 ? "" : "es") for this page",
                             icon: "close") { [weak self] in
                guard let self, let url else { return }
                let n = self.pageWatch.remove(url: url, storeID: storeID)
                self.showNotice(n > 0 ? "Stopped watching this page" : "This page isn’t being watched")
            })
        }
        let total = pageWatch.store.watches.count
        if total > 0 {
            out.append(.init(title: "Check Watched Pages Now", subtitle: "\(total) watch\(total == 1 ? "" : "es")",
                             icon: "reload") { [weak self] in
                guard let self else { return }
                self.pageWatch.tick(force: true)
                self.showNotice(total == 1 ? "Checking 1 watched page…" : "Checking \(total) watched pages…")
            })
        }
        return out
    }

    func performPageWatch(_ action: String) -> Bool {
        switch action {
        case "watch-page":
            promptWatchPage()
        default:
            return false
        }
        return true
    }

    func promptWatchPage() {
        guard let tab = activeTab, let url = tab.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            showNotice("Open a web page to watch")
            return
        }
        let space = spaceOf(tab) ?? activeSpace
        guard !space.isPrivate else {
            showNotice("Page Watch isn’t available in a Private window")
            return
        }
        let defaultInterval = PageWatch.configuredInterval(config.duration("page-watch-interval"))
        let alert = NSAlert()
        alert.messageText = "Watch This Page"
        alert.informativeText = "Checks “\(tab.displayTitle)” every few minutes and notifies you when its text changes. Leave the selector empty to watch the whole page."
        alert.addButton(withTitle: "Start Watching")
        alert.addButton(withTitle: "Cancel")
        let selectorField = NSTextField(frame: NSRect(x: 0, y: 40, width: 360, height: 24))
        selectorField.placeholderString = "CSS selector (empty = whole page text)"
        let minutesField = NSTextField(frame: NSRect(x: 0, y: 6, width: 72, height: 24))
        minutesField.stringValue = PageWatch.minutesInput(defaultInterval)
        minutesField.placeholderString = "Minutes"
        let every = NSTextField(labelWithString: "Check every (minutes):")
        every.frame = NSRect(x: 0, y: 10, width: 150, height: 17)
        minutesField.frame.origin.x = 152
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 70))
        box.addSubview(selectorField)
        box.addSubview(every)
        box.addSubview(minutesField)
        alert.accessoryView = box
        alert.window.initialFirstResponder = selectorField
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self, weak tab] response in
            guard response == .alertFirstButtonReturn, let self, let tab else { return }
            let selector = selectorField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let minutes = minutesField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            self.beginWatch(tab: tab, url: url, selector: selector, minutesText: minutes)
        }
        if window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }

    private func beginWatch(tab: Tab, url: URL, selector: String, minutesText: String) {
        guard let interval = PageWatch.interval(minutesText: minutesText) else {
            showNotice("Enter a check interval from 1 to 10080 minutes")
            return
        }
        guard let webView = tab.webView, !webView.isLoading, webView.url == url else {
            showNotice("The page hasn’t finished loading yet")
            return
        }
        webView.evaluateJavaScript(PageWatch.extractionScript(selector: selector)) { [weak self, weak tab] value, error in
            guard let self else { return }
            guard let tab, tab.url == url, tab.webView === webView, webView.url == url else {
                self.showNotice("The page changed before the watch started")
                return
            }
            switch PageWatch.parseExtraction(value) {
            case .success(let text):
                let space = self.spaceOf(tab) ?? self.activeSpace
                guard !space.isPrivate else {
                    self.showNotice("Page Watch isn’t available in a Private window")
                    return
                }
                let existing = self.pageWatch.store.watches.first { $0.url == url.absoluteString && $0.selector == selector && $0.storeID == space.storeID }
                let now = Date()
                let watch = PageWatch.Watch(
                    id: existing?.id ?? UUID(), url: url.absoluteString, title: tab.displayTitle,
                    selector: selector, interval: interval, space: space.spec.name, storeID: space.storeID,
                    text: PageWatch.normalize(text), createdAt: existing?.createdAt ?? now,
                    lastChecked: now, lastChanged: existing?.lastChanged, lastError: nil)
                let added = self.pageWatch.upsert(watch)
                self.pageTools.notifications.requestSystemAuthorization()
                if added {
                    self.showNotice("Watching this page every \(PageWatch.intervalLabel(interval)) — you’ll be notified when it changes")
                } else {
                    self.showNotice("Watch updated: every \(PageWatch.intervalLabel(interval))")
                }
            case .failure(let failure):
                let message: String
                switch failure {
                case .badSelector: message = "That CSS selector isn’t valid"
                case .selectorNotFound: message = "No element on this page matches that selector"
                case .malformed:
                    message = error.map { "Couldn’t read the page: \($0.localizedDescription)" } ?? "Couldn’t read the page"
                }
                self.showNotice(message)
            }
        }
    }
}
