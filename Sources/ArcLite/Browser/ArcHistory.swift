import Foundation
import SQLite3

struct ArcHistory {
    var profiles: [String: [HistoryEntry]] = [:]
    var failed = 0

    static func read(sidebar: URL, spaces: [ArcImport.ImportedSpace], limit: Int) -> Self {
        let root = sidebar.deletingLastPathComponent().appendingPathComponent("User Data")
        var result = Self()
        for profile in Set(spaces.map({ $0.profile ?? "default" })) {
            let name = profile == "default" ? "Default" : String(profile.dropFirst("custom:".count))
            guard profile == "default" || (profile.hasPrefix("custom:") && name.range(of: "^Profile [0-9]+$", options: .regularExpression) != nil) else {
                result.failed += 1
                continue
            }
            let source = root.appendingPathComponent(name).appendingPathComponent("History")
            guard source.resolvingSymlinksInPath() == source.standardizedFileURL,
                  let rows = try? rows(from: source, limit: limit) else {
                result.failed += 1
                continue
            }
            result.profiles[profile] = rows
        }
        return result
    }

    /// Chromium maintains last_visit_time and visit_count directly on urls. Work on a
    /// private snapshot so SQLite never creates journals or locks in the source profile.
    static func rows(from file: URL, limit: Int) throws -> [HistoryEntry] {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("History")
        try fm.copyItem(at: file, to: copy)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw CocoaError(.fileReadUnknown) }
        let sql = """
        SELECT url, title, visit_count, last_visit_time FROM urls
        WHERE last_visit_time > 0 AND (url LIKE 'https://%' OR url LIKE 'http://%')
        ORDER BY last_visit_time DESC LIMIT ?
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        sqlite3_bind_int64(stmt, 1, Int64(max(0, limit)))
        var result: [HistoryEntry] = []
        while true {
            let status = sqlite3_step(stmt)
            if status == SQLITE_DONE { return result }
            guard status == SQLITE_ROW else { throw CocoaError(.fileReadCorruptFile) }
            guard let raw = sqlite3_column_text(stmt, 0), let url = URL(string: String(cString: raw)),
                  url.host != nil, url.user == nil, url.password == nil else { continue }
            let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let time = sqlite3_column_double(stmt, 3) / 1_000_000 - 11_644_473_600
            guard time.isFinite, time >= 0, time <= Date().timeIntervalSince1970 else { continue }
            result.append(HistoryEntry(url: url.absoluteString, title: title, space: "",
                                       visits: max(1, Int(sqlite3_column_int(stmt, 2))),
                                       lastVisit: Date(timeIntervalSince1970: time)))
        }
    }
}
