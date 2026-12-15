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

/// A clear must drain earlier writes and leave no recoverable nonempty backup.
private func clearStore(_ file: URL?) -> Bool {
    guard let file else { return true }
    return storeQueue.sync {
        do {
            let backup = SafeFile.backupURL(file)
            if FileManager.default.fileExists(atPath: backup.path) {
                try FileManager.default.removeItem(at: backup)
            }
            try Data("[]".utf8).write(to: file, options: .atomic)
            return true
        } catch {
            Log.write("Cannot clear \(file.path): \(error)")
            return false
        }
    }
}

@discardableResult
private func write<T: Codable>(_ value: T, to file: URL, what: String, sync: Bool) -> Bool {
    let job = {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        do {
            let data = try enc.encode(value)
            SafeFile.rotateBackup(file, now: Date(), every: 3600) { u in
                let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
                return (try? Data(contentsOf: u)).flatMap { try? dec.decode(T.self, from: $0) } != nil
            }
            try data.write(to: file, options: .atomic)
            return true
        } catch { Log.write("\(what): cannot save \(file.path): \(error)"); return false }
    }
    if sync { return storeQueue.sync(execute: job) }
    storeQueue.async { _ = job() }
    return true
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
    /// New visits are recorded (the history option). Off keeps what is already saved.
    var recording = true
    /// history.json could not be read or set aside: never save over it this run.
    private(set) var saveBlocked = false
    private var saveWork: DispatchWorkItem?

    init(file: URL?, maxEntries: Int = 10_000) {
        self.file = file
        self.maxEntries = maxEntries
        if let file {
            let r = SafeFile.loadJSON([HistoryEntry].self, from: file, what: "history")
            entries = r.value ?? []
            saveBlocked = r.blocked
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
        guard recording, maxEntries > 0, let s = url.scheme?.lowercased(), ["http", "https", "file"].contains(s) else { return }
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

    /// Merge the latest visit per URL and Space. Re-importing never adds visit counts twice.
    func mergeImported(_ rows: [HistoryEntry]) -> Int {
        guard recording, !saveBlocked, maxEntries > 0, !rows.isEmpty else { return 0 }
        let old = Set(index.keys)
        for row in rows {
            let key = Self.key(row.url, row.space)
            if let i = index[key] {
                if row.lastVisit > entries[i].lastVisit { entries[i] = row }
            } else {
                index[key] = entries.count
                entries.append(row)
            }
        }
        prune()
        scheduleSave()
        return Set(index.keys).subtracting(old).count
    }

    /// A page title often arrives after the load finished.
    func updateTitle(url: URL, space: String, title: String) {
        guard recording, !title.isEmpty, let i = index[Self.key(url.absoluteString, space)], entries[i].title != title else { return }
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

    @discardableResult
    func clear() -> Bool {
        guard !saveBlocked, clearStore(file) else { return false }
        saveWork?.cancel()
        entries = []
        index = [:]
        return true
    }

    /// A Space was renamed: its pages follow it.
    func renameSpace(from old: String, to new: String) {
        guard entries.contains(where: { $0.space == old }) else { return }
        for i in entries.indices where entries[i].space == old { entries[i].space = new }
        // Merge pages the new name already had.
        var seen: [String: Int] = [:], out: [HistoryEntry] = []
        for e in entries {
            let k = Self.key(e.url, e.space)
            if let j = seen[k] {
                out[j].visits += e.visits
                if e.lastVisit > out[j].lastVisit { out[j].lastVisit = e.lastVisit; out[j].title = e.title }
            } else { seen[k] = out.count; out.append(e) }
        }
        entries = out
        reindex()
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
        guard let file, !saveBlocked else { return }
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
    /// archive.json could not be read or set aside: never save over it this run.
    private(set) var saveBlocked = false

    init(file: URL?, maxEntries: Int = 2_000, keep: TimeInterval = 30 * 86_400) {
        self.file = file
        self.maxEntries = maxEntries
        self.keep = keep
        if let file {
            let r = SafeFile.loadJSON([ArchivedTab].self, from: file, what: "archive")
            tabs = r.value ?? []
            saveBlocked = r.blocked
        }
    }

    /// Whether a page can be archived (callers must not drop a tab the archive would not keep).
    func accepts(_ url: URL) -> Bool {
        guard maxEntries > 0, let s = url.scheme?.lowercased() else { return false }
        return ["http", "https", "file"].contains(s)
    }

    /// Returns false if the page was not archived (archive off, or not a web page or file).
    @discardableResult
    func add(url: URL, title: String, space: String, auto: Bool, at date: Date = Date()) -> Bool {
        guard !saveBlocked, accepts(url) else { return false }
        let previous = auto ? tabs : []
        // The same page closed again replaces the older entry.
        tabs.removeAll { $0.url == url.absoluteString && $0.space == space }
        tabs.append(ArchivedTab(url: url.absoluteString, title: title, space: space, closedAt: date, auto: auto))
        prune(now: date)
        // The lifecycle controller destroys a tab only after its archive record is on disk.
        if auto, let file {
            guard write(tabs, to: file, what: "archive", sync: true) else {
                tabs = previous
                return false
            }
        } else {
            save()
        }
        return true
    }

    /// A Space was renamed: its archived tabs follow it.
    func renameSpace(from old: String, to new: String) {
        guard tabs.contains(where: { $0.space == old }) else { return }
        for i in tabs.indices where tabs[i].space == old { tabs[i].space = new }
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

    @discardableResult
    func clear() -> Bool {
        guard !saveBlocked, clearStore(file) else { return false }
        tabs = []
        return true
    }

    func save(sync: Bool = false) {
        guard let file, !saveBlocked else { return }
        write(tabs, to: file, what: "archive", sync: sync)
    }
}
