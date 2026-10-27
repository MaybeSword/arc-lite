import Foundation

/// A visited page, merged per Space and URL.
struct HistoryEntry: Codable, Equatable {
    var url: String
    var title: String
    var space: String
    var visits: Int
    var lastVisit: Date
}

/// A closed or auto-archived Today tab (Arc's archive).
struct ArchivedTab: Codable, Equatable {
    var url: String
    var title: String
    var space: String
    var closedAt: Date
    /// true = closed by tab-archive-timeout, false = closed by the user.
    var auto: Bool
}

/// History and archive files are written here, one at a time and in order.
private let storeQueue = DispatchQueue(label: "dev.arclite.history-io", qos: .utility)

private func write<T: Encodable>(_ value: T, to file: URL, what: String, sync: Bool) {
    let job = {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        do { try enc.encode(value).write(to: file, options: .atomic) } catch { Log.write("\(what): cannot save \(file.path): \(error)") }
    }
    if sync { storeQueue.sync(execute: job) } else { storeQueue.async(execute: job) }
}

/// Matching and ranking shared by history and archive search. Every word of the query must appear
/// in the title or the URL.
enum SearchRank {
    static func words(_ q: String) -> [String] {
        q.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matches(_ words: [String], title: String, url: String) -> Bool {
        let t = title.lowercased(), u = url.lowercased()
        return words.allSatisfy { t.contains($0) || u.contains($0) }
    }

    /// Bonus when the query starts the site name, so "git" ranks github.com above a page about git.
    static func hostBonus(_ words: [String], url: String) -> Double {
        guard let w = words.first, let host = URL(string: url)?.host?.lowercased() else { return 0 }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return bare.hasPrefix(w) ? 5 : 0
    }
}

/// Browsing history. Kept in memory, saved as JSON beside state.json, a few seconds after changes.
final class HistoryStore {
    private(set) var entries: [HistoryEntry] = []
    private var index: [String: Int] = [:]
    let file: URL?
    var maxEntries: Int
    private var saveWork: DispatchWorkItem?

    init(file: URL?, maxEntries: Int = 10_000) {
        self.file = file
        self.maxEntries = maxEntries
        if let file, let d = try? Data(contentsOf: file) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            entries = (try? dec.decode([HistoryEntry].self, from: d)) ?? []
            reindex()
        }
    }

    private static func key(_ url: String, _ space: String) -> String { "\(space)\u{0}\(url)" }

    private func reindex() {
        index = [:]
        for (i, e) in entries.enumerated() { index[Self.key(e.url, e.space)] = i }
    }

    /// Records a visit. Only web pages and local files count, not about: or data: pages.
    func record(url: URL, title: String, space: String, at date: Date = Date()) {
        guard maxEntries > 0, let s = url.scheme?.lowercased(), ["http", "https", "file"].contains(s) else { return }
        let u = url.absoluteString
        if let i = index[Self.key(u, space)] {
            entries[i].visits += 1
            entries[i].lastVisit = date
            if !title.isEmpty { entries[i].title = title }
        } else {
            index[Self.key(u, space)] = entries.count
            entries.append(HistoryEntry(url: u, title: title, space: space, visits: 1, lastVisit: date))
        }
        prune()
        scheduleSave()
    }

    /// A page title often arrives after the load finished.
    func updateTitle(url: URL, space: String, title: String) {
        guard !title.isEmpty, let i = index[Self.key(url.absoluteString, space)], entries[i].title != title else { return }
        entries[i].title = title
        scheduleSave()
    }

    /// Drops the least recently visited entries past maxEntries.
    func prune() {
        guard entries.count > maxEntries else { return }
        entries.sort { $0.lastVisit > $1.lastVisit }
        entries.removeLast(entries.count - maxEntries)
        reindex()
    }

    /// Best matches first: often and recently visited pages rank higher.
    func search(_ query: String, limit: Int, now: Date = Date()) -> [HistoryEntry] {
        let w = SearchRank.words(query)
        guard !w.isEmpty, limit > 0 else { return [] }
        let scored = entries.compactMap { e -> (HistoryEntry, Double)? in
            guard SearchRank.matches(w, title: e.title, url: e.url) else { return nil }
            let days = max(0, now.timeIntervalSince(e.lastVisit)) / 86_400
            return (e, Double(min(e.visits, 50)).squareRoot() / (1 + days / 7) + SearchRank.hostBonus(w, url: e.url))
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// The most recently visited pages (query "history" with nothing after it).
    func recent(limit: Int) -> [HistoryEntry] {
        Array(entries.sorted { $0.lastVisit > $1.lastVisit }.prefix(limit))
    }

    func clear() {
        entries = []
        index = [:]
        scheduleSave()
    }

    func scheduleSave() {
        guard file != nil else { return }
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    /// `sync` waits for the write (at quit).
    func saveNow(sync: Bool = false) {
        saveWork?.cancel()
        guard let file else { return }
        write(entries, to: file, what: "history", sync: sync)
    }
}

/// Closed and archived Today tabs, newest last. Saved beside state.json.
final class ArchiveStore {
    private(set) var tabs: [ArchivedTab] = []
    let file: URL?
    var maxEntries: Int
    /// Seconds an archived tab is kept. 0 = forever.
    var keep: TimeInterval

    init(file: URL?, maxEntries: Int = 2_000, keep: TimeInterval = 30 * 86_400) {
        self.file = file
        self.maxEntries = maxEntries
        self.keep = keep
        if let file, let d = try? Data(contentsOf: file) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            tabs = (try? dec.decode([ArchivedTab].self, from: d)) ?? []
        }
    }

    func add(url: URL, title: String, space: String, auto: Bool, at date: Date = Date()) {
        guard maxEntries > 0, let s = url.scheme?.lowercased(), ["http", "https", "file"].contains(s) else { return }
        // The same page closed again replaces the older entry.
        tabs.removeAll { $0.url == url.absoluteString && $0.space == space }
        tabs.append(ArchivedTab(url: url.absoluteString, title: title, space: space, closedAt: date, auto: auto))
        prune(now: date)
        save()
    }

    func prune(now: Date = Date()) {
        if keep > 0 { tabs.removeAll { now.timeIntervalSince($0.closedAt) > keep } }
        if tabs.count > maxEntries { tabs.removeFirst(tabs.count - maxEntries) }
    }

    /// Takes a tab out of the archive (it was reopened).
    func remove(_ t: ArchivedTab) {
        tabs.removeAll { $0 == t }
        save()
    }

    /// Newest first. An empty query lists the most recent.
    func search(_ query: String, limit: Int) -> [ArchivedTab] {
        let w = SearchRank.words(query)
        return Array(tabs.reversed().filter { w.isEmpty || SearchRank.matches(w, title: $0.title, url: $0.url) }.prefix(limit))
    }

    func clear() {
        tabs = []
        save()
    }

    func save(sync: Bool = false) {
        guard let file else { return }
        write(tabs, to: file, what: "archive", sync: sync)
    }
}
