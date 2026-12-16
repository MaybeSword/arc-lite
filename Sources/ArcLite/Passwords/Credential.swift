import Foundation

/// A saved login without its password. The password stays in the keychain and is read only when
/// it is filled, copied or shown.
struct Credential: Hashable {
    /// "https" or "http".
    var scheme: String
    /// The exact host the login was saved on (e.g. accounts.google.com).
    var host: String
    /// 0 for the scheme's default port.
    var port: Int
    var username: String
    var created: Date? = nil
    var modified: Date? = nil

    /// The registrable domain, which is what autofill matches on (mail.google.com and
    /// accounts.google.com share google.com).
    var site: String { PasswordRules.site(host) }

    var origin: String {
        "\(scheme)://\(host)" + (port == 0 ? "" : ":\(port)")
    }

    /// Identity in the store (dates don't count).
    var key: String { "\(origin)|\(username)" }

    static func == (a: Credential, b: Credential) -> Bool { a.key == b.key }
    func hash(into h: inout Hasher) { h.combine(key) }

    /// The scheme, host and port of a page or a CSV url column. Nil for anything but http(s).
    static func origin(of url: URL) -> (scheme: String, host: String, port: Int)? {
        guard let s = url.scheme?.lowercased(), s == "https" || s == "http",
              let h = url.host?.lowercased(), !h.isEmpty else { return nil }
        var port = url.port ?? 0
        if (s == "https" && port == 443) || (s == "http" && port == 80) { port = 0 }
        return (s, h, port)
    }

    init(scheme: String, host: String, port: Int = 0, username: String, created: Date? = nil, modified: Date? = nil) {
        self.scheme = scheme.lowercased(); self.host = host.lowercased(); self.port = port
        self.username = username; self.created = created; self.modified = modified
    }

    init?(url: URL, username: String) {
        guard let o = Credential.origin(of: url) else { return nil }
        self.init(scheme: o.scheme, host: o.host, port: o.port, username: username)
    }
}

/// What happens after a login is seen on a page.
enum SaveDecision: Equatable {
    case nothing
    case save
    case update(Credential)
}

/// The rules for matching, saving and updating. Pure, so they are unit tested.
enum PasswordRules {
    static func site(_ host: String) -> String { NavigationPolicy.site(host) }

    /// Saved logins that may be offered on `page`: same registrable domain, never from https to http,
    /// exact host first, then most recently changed.
    static func matches(_ all: [Credential], for page: URL) -> [Credential] {
        guard let o = Credential.origin(of: page) else { return [] }
        let site = site(o.host)
        return all.filter { c in
            c.site == site && !(c.scheme == "https" && o.scheme == "http")
        }.sorted { a, b in
            let ae = a.host == o.host && a.port == o.port, be = b.host == o.host && b.port == o.port
            if ae != be { return ae }
            let ad = a.modified ?? a.created ?? .distantPast, bd = b.modified ?? b.created ?? .distantPast
            if ad != bd { return ad > bd }
            return a.username.localizedCaseInsensitiveCompare(b.username) == .orderedAscending
        }
    }

    /// Decides between saving, updating and doing nothing for a login seen on `page`.
    /// `password(of:)` reads a saved password (the caller may read the keychain lazily).
    static func decide(username: String, password: String, page: URL, saved: [Credential],
                       password stored: (Credential) -> String?) -> SaveDecision {
        guard !password.isEmpty, let o = Credential.origin(of: page) else { return .nothing }
        let here = saved.filter { $0.host == o.host && $0.port == o.port && $0.scheme == o.scheme }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if let same = here.first(where: { $0.username == user }) ?? (user.isEmpty && here.count == 1 ? here.first : nil) {
            return stored(same) == password ? .nothing : .update(same)
        }
        // The same login saved on another host of the site (e.g. imported from login.example.com):
        // a matching password means it is already known.
        let siteWide = matches(saved, for: page).filter { $0.username == user }
        if siteWide.contains(where: { stored($0) == password }) { return .nothing }
        return .save
    }
}

/// Sites the user chose "Never" for. Registrable domains, kept in a JSON file (no secrets in it).
final class NeverSaveList {
    let file: URL
    private(set) var sites: Set<String> = []

    init(file: URL) {
        self.file = file
        if let d = try? Data(contentsOf: file), let a = try? JSONDecoder().decode([String].self, from: d) { sites = Set(a) }
    }

    func contains(host: String) -> Bool { sites.contains(PasswordRules.site(host)) }

    func add(host: String) { sites.insert(PasswordRules.site(host)); save() }

    func remove(site: String) { sites.remove(site); save() }

    private func save() {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(sites.sorted()) else { return }
        do { try d.write(to: file, options: .atomic) } catch { Log.write("passwords: could not save \(file.lastPathComponent): \(error.localizedDescription)") }
    }
}

/// A row of a passwords CSV (Chrome, Arc, Edge and Brave export name,url,username,password,note;
/// Safari exports Title,URL,Username,Password,Notes,OTPAuth; Firefox url,username,password,...).
struct ImportedLogin: Equatable {
    var url: String
    var username: String
    var password: String
}

enum PasswordCSV {
    enum Failure: Error, LocalizedError {
        case noHeader
        var errorDescription: String? { "The file has no url and password columns (expected a Chrome, Arc or Safari passwords export)" }
    }

    static func parse(_ text: String) throws -> [ImportedLogin] {
        let rows = records(text)
        guard let header = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }),
              let u = header.firstIndex(where: { $0 == "url" || $0 == "origin" || $0 == "website" }),
              let p = header.firstIndex(of: "password") else { throw Failure.noHeader }
        let n = header.firstIndex { $0 == "username" || $0 == "login" || $0 == "user" }
        return rows.dropFirst().compactMap { r in
            guard r.count > max(u, p), !r[p].isEmpty else { return nil }
            return ImportedLogin(url: r[u].trimmingCharacters(in: .whitespaces),
                                 username: n.flatMap { $0 < r.count ? r[$0] : nil } ?? "",
                                 password: r[p])
        }
    }

    /// RFC 4180 records: quoted fields may hold commas, quotes ("") and newlines.
    static func records(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, atFieldStart = true
        var it = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = nil
        func next() -> Unicode.Scalar? { if let p = pending { pending = nil; return p }; return it.next() }
        func endField() { row.append(field); field = ""; atFieldStart = true }
        func endRow() { endField(); if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }; row = [] }
        while let c = next() {
            if quoted {
                if c == "\"" {
                    if let d = next() {
                        if d == "\"" { field.unicodeScalars.append("\"") } else { quoted = false; pending = d }
                    } else { quoted = false }
                } else { field.unicodeScalars.append(c) }
                continue
            }
            switch c {
            case "\"" where atFieldStart: quoted = true; atFieldStart = false
            case ",": endField()
            case "\r": if let d = next(), d != "\n" { pending = d }; endRow()
            case "\n": endRow()
            case "\u{FEFF}" where rows.isEmpty && row.isEmpty && field.isEmpty: break
            default: field.unicodeScalars.append(c); atFieldStart = false
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }
}
