import Foundation
import SQLite3
import WebKit

/// The saved reader copy of a page: plain text and cleaned reader HTML, so a dead link can still open.
struct SavedCopy: Equatable {
    var url: String
    var title: String
    var text: String
    var html: String
}

/// On-device full-text index of pages read, stored in SQLite FTS5 through the system libsqlite3.
/// All calls are synchronous and thread-safe. `maxMB == 0` turns the index off (nothing is stored
/// and searches return nothing); lowering the cap prunes the oldest pages to fit.
final class PageIndex {
    private var db: OpaquePointer?
    private let lock = NSLock()
    private var _maxMB: Int
    /// Running total of stored content bytes, kept in step with inserts/deletes/clear so callers
    /// never need `SELECT SUM(bytes)` over the whole table.
    private var totalBytesCache: Int = 0
    /// Incremented on each `clear()` so queued async writes from before the clear are skipped.
    private var _generation: UInt64 = 0
    /// Where the SQLite file lives (nil = in-memory, used by tests that do not need a file).
    let file: URL?

    /// Current clear generation, captured before dispatching async writes.
    var generation: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return _generation
    }

    /// Largest the index may grow, in MB. 0 = off.
    var maxMB: Int {
        get {
            lock.lock(); defer { lock.unlock() }
            return _maxMB
        }
        set {
            lock.lock(); defer { lock.unlock() }
            let value = max(0, newValue)
            let changed = value != _maxMB
            _maxMB = value
            if changed, value > 0, let db { _ = pruneLocked(db, maxBytes: value * 1024 * 1024) }
        }
    }

    init(file: URL?, maxMB: Int = 200) {
        self.file = file
        _maxMB = max(0, maxMB)
        let path: String
        if let file {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            path = file.path
        } else {
            path = ":memory:"
        }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            Log.write("page-index: cannot open \(path): \(message)")
            if let handle { sqlite3_close_v2(handle) }
            return
        }
        db = handle
        sqlite3_busy_timeout(handle, 2000)
        if !exec("""
            CREATE VIRTUAL TABLE IF NOT EXISTS pages USING fts5(
                url UNINDEXED,
                title,
                text,
                html UNINDEXED,
                indexed_at UNINDEXED,
                bytes UNINDEXED,
                tokenize = 'porter unicode61'
            );
            """) {
            sqlite3_close_v2(handle)
            db = nil
        } else if let db {
            totalBytesCache = totalBytesLocked(db)
            if _maxMB > 0 {
                _ = pruneLocked(db, maxBytes: _maxMB * 1024 * 1024)
            }
        }
    }

    deinit {
        if let db { sqlite3_close_v2(db) }
    }

    // MARK: Public API

    /// Stores (or replaces) the full-text entry and saved reader copy for `url`.
    /// Returns false when the index is off, the page is empty, it alone exceeds the cap, or SQLite fails.
    @discardableResult
    func index(url: String, title: String, text: String, html: String = "", at date: Date = Date(),
               expectedGeneration: UInt64? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let expectedGeneration, expectedGeneration != _generation { return false }
        guard _maxMB > 0, let db, !url.isEmpty, !text.isEmpty else { return false }
        let maxBytes = _maxMB * 1024 * 1024
        let bytes = text.utf8.count + html.utf8.count + title.utf8.count + url.utf8.count
        guard bytes <= maxBytes else { return false }
        let previousBytes = totalBytesCache
        guard exec("BEGIN IMMEDIATE") else { return false }
        var ok = delete(url: url, db: db)
        if ok { ok = insert(url: url, title: title, text: text, html: html, at: date, bytes: bytes, db: db) }
        if ok { ok = pruneLocked(db, maxBytes: maxBytes) }
        if ok { ok = exec("COMMIT") }
        if !ok {
            totalBytesCache = exec("ROLLBACK") ? previousBytes : totalBytesLocked(db)
        }
        return ok
    }

    /// Best matches first. Every word of the query must appear (prefixes match); title hits rank above body hits.
    func search(_ query: String, limit: Int = 20) -> [(url: String, title: String, snippet: String)] {
        lock.lock(); defer { lock.unlock() }
        guard _maxMB > 0, let db, limit > 0 else { return [] }
        let match = Self.matchExpression(query)
        guard !match.isEmpty else { return [] }
        let sql = """
            SELECT url, title, snippet(pages, 2, '', '', '…', 16)
            FROM pages
            WHERE pages MATCH ?
            ORDER BY bm25(pages, 0.0, 10.0, 1.0, 0.0, 0.0, 0.0)
            LIMIT ?;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            Log.write("page-index: search prepare failed: \(String(cString: sqlite3_errmsg(db)))")
            return []
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, match)
        sqlite3_bind_int(stmt, 2, Int32(clamping: limit))
        var results: [(url: String, title: String, snippet: String)] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { break }
            results.append((url: columnText(stmt, 0), title: columnText(stmt, 1), snippet: columnText(stmt, 2)))
        }
        return results
    }

    /// The saved reader copy (text and HTML) for `url`, if the page is indexed.
    func savedCopy(url: String) -> SavedCopy? {
        lock.lock(); defer { lock.unlock() }
        guard _maxMB > 0, let db else { return nil }
        let sql = """
            SELECT url, title, text, html FROM pages
            WHERE url = ?
            ORDER BY CAST(indexed_at AS REAL) DESC, rowid DESC
            LIMIT 1;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, url)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return SavedCopy(url: columnText(stmt, 0), title: columnText(stmt, 1),
                         text: columnText(stmt, 2), html: columnText(stmt, 3))
    }

    /// Deletes every indexed page and saved copy. Used by Clear History.
    @discardableResult
    func clear() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db else { return false }
        guard exec("DELETE FROM pages") else { return false }
        totalBytesCache = 0
        _generation &+= 1
        _ = exec("INSERT INTO pages(pages) VALUES('optimize')")
        _ = exec("VACUUM")
        return true
    }

    /// Number of indexed pages (for tests and diagnostics).
    var count: Int {
        lock.lock(); defer { lock.unlock() }
        guard let db else { return 0 }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM pages", -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    /// Bytes of stored page content counted against the cap (for tests and diagnostics).
    var storedBytes: Int {
        lock.lock(); defer { lock.unlock() }
        guard db != nil else { return 0 }
        return totalBytesCache
    }

    /// Turns a user query into an FTS5 MATCH expression: quoted terms with prefixes, all required.
    static func matchExpression(_ query: String) -> String {
        query.split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { $0.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) }
            .map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"*" }
            .joined(separator: " ")
    }

    /// Injected on page load; extracts the reader-mode article text and cleaned HTML as JSON, or "null".
    static let extractScript = #"""
    (() => {
      let best = null, bestScore = 0;
      for (const el of document.querySelectorAll("article, main, [role=main], div, section")) {
        let score = 0;
        for (const p of el.querySelectorAll(":scope > p, :scope > div > p, :scope > section > p")) score += (p.innerText || "").trim().length;
        if (el.tagName === "ARTICLE") score *= 1.3;
        if (score > bestScore) { bestScore = score; best = el; }
      }
      if (!best || bestScore < 400) return "null";
      const title = (document.querySelector("h1")?.innerText || document.title || "").trim();
      const body = best.cloneNode(true);
      body.querySelectorAll("script, style, noscript, iframe, form, button, input, select, textarea, nav, aside, footer, svg, canvas, video, audio, [aria-hidden=true], [hidden], [class*=share], [class*=social], [class*=related], [class*=newsletter], [class*=comment], [class*=promo], [class*=advert], [id*=ad-], [class*=ad-]").forEach(e => e.remove());
      body.querySelectorAll("*").forEach(e => {
        for (const a of [...e.attributes]) if (!["href", "src", "srcset", "alt", "title", "colspan", "rowspan"].includes(a.name)) e.removeAttribute(a.name);
        if (e.tagName === "IMG" && !e.getAttribute("src")) e.remove();
      });
      const h = body.querySelector("h1"); if (h && h.innerText.trim() === title) h.remove();
      const html = body.innerHTML;
      // Detached innerText is textContent, so adjacent blocks need explicit separators.
      body.querySelectorAll("p, div, section, li, br, h1, h2, h3, h4, h5, h6, td").forEach(e => e.after("\n"));
      const text = (body.innerText || body.textContent || "").trim();
      if (!text) return "null";
      return JSON.stringify({ title: title, text: text, html: html });
    })()
    """#

    // MARK: SQLite helpers (callers hold `lock` unless noted)

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, Self.transient)
    }

    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let raw = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: raw)
    }

    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
            if let error {
                Log.write("page-index: \(String(cString: error)) (\(sql.prefix(60)))")
                sqlite3_free(error)
            }
            return false
        }
        return true
    }

    private func delete(url: String, db: OpaquePointer) -> Bool {
        var sumStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(SUM(CAST(bytes AS INTEGER)), 0) FROM pages WHERE url = ?", -1, &sumStmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(sumStmt) }
        bindText(sumStmt, 1, url)
        guard sqlite3_step(sumStmt) == SQLITE_ROW else { return false }
        let freed = Int(sqlite3_column_int64(sumStmt, 0))
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM pages WHERE url = ?", -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, url)
        guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
        totalBytesCache -= freed
        return true
    }

    private func insert(url: String, title: String, text: String, html: String, at date: Date, bytes: Int, db: OpaquePointer) -> Bool {
        let sql = "INSERT INTO pages(url, title, text, html, indexed_at, bytes) VALUES(?, ?, ?, ?, ?, ?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, url)
        bindText(stmt, 2, title)
        bindText(stmt, 3, text)
        bindText(stmt, 4, html)
        sqlite3_bind_double(stmt, 5, date.timeIntervalSince1970)
        sqlite3_bind_int64(stmt, 6, Int64(bytes))
        guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
        totalBytesCache += bytes
        return true
    }

    private func totalBytesLocked(_ db: OpaquePointer) -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(SUM(CAST(bytes AS INTEGER)), 0) FROM pages", -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    /// Deletes the oldest pages until the stored content fits `maxBytes`.
    private func pruneLocked(_ db: OpaquePointer, maxBytes: Int) -> Bool {
        let total = totalBytesCache
        guard total > maxBytes else { return true }
        var victims: [(rowid: Int64, bytes: Int)] = []
        var freed = 0
        let sql = "SELECT rowid, CAST(bytes AS INTEGER) FROM pages ORDER BY CAST(indexed_at AS REAL) ASC, rowid ASC"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rowBytes = Int(sqlite3_column_int64(stmt, 1))
            victims.append((sqlite3_column_int64(stmt, 0), rowBytes))
            freed += rowBytes
            if total - freed <= maxBytes { break }
        }
        for victim in victims {
            var deleteStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM pages WHERE rowid = ?", -1, &deleteStmt, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(deleteStmt) }
            sqlite3_bind_int64(deleteStmt, 1, victim.rowid)
            guard sqlite3_step(deleteStmt) == SQLITE_DONE else { return false }
            totalBytesCache -= victim.bytes
        }
        return true
    }
}

/// Serial background queue for PageIndex writes, so FTS5 inserts and pruning never run on the main thread.
private let pageIndexQueue = DispatchQueue(label: "arc-lite.page-index", qos: .utility)

extension BrowserController {
    /// Extracts the page's reader-mode text and HTML on load and adds it to the on-device index.
    /// Private windows, non-web pages and an off index are skipped.
    func indexPageIfNeeded(_ webView: WKWebView, isPrivate: Bool) {
        guard config.bool("history"), config.int("history-max-entries") > 0,
              PrivateBrowsing.indexesPages(isPrivate: isPrivate), pageIndex.maxMB > 0,
              let url = webView.url, let scheme = url.scheme?.lowercased(),
              ["http", "https", "file"].contains(scheme) else { return }
        let generation = pageIndexGeneration
        webView.evaluateJavaScript(PageIndex.extractScript, in: nil, in: .defaultClient) { [weak self, weak webView] result in
            guard let self, self.pageIndexGeneration == generation,
                  self.config.bool("history"), self.config.int("history-max-entries") > 0,
                  let webView, webView.url == url,
                  case .success(let raw) = result, let json = raw as? String, json != "null",
                  let data = json.data(using: .utf8),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let text = object["text"] as? String, !text.isEmpty else { return }
            let title = webView.title?.isEmpty == false ? webView.title! : (object["title"] as? String ?? "")
            let html = object["html"] as? String ?? ""
            let pageIndex = self.pageIndex
            let indexGeneration = pageIndex.generation
            pageIndexQueue.async {
                pageIndex.index(url: url.absoluteString, title: title, text: text, html: html,
                                expectedGeneration: indexGeneration)
            }
        }
    }
}
