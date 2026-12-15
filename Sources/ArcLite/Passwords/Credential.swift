import Foundation

/// Passwords are scoped to one HTTPS origin, including any non-default port.
struct Credential: Hashable {
    let origin: String
    let username: String

    init?(url: URL, username: String) {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              let host = url.host(percentEncoded: true)?.lowercased(), !host.isEmpty,
              !host.contains("%"), (1...65535).contains(url.port ?? 443) else { return nil }
        let port = url.port ?? 443
        origin = "https://" + host + (port == 443 ? "" : ":\(port)")
        self.username = username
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
        case noHeader, malformed
        var errorDescription: String? {
            if self == .malformed { return "The CSV contains a malformed field. No passwords were imported." }
            return "The file has no url and password columns (expected a Chrome, Arc or Safari passwords export)"
        }
    }

    static func parse(_ text: String) throws -> [ImportedLogin] {
        let rows = try records(text)
        guard let header = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }),
              let u = header.firstIndex(where: { $0 == "url" || $0 == "origin" || $0 == "website" }),
              let p = header.firstIndex(of: "password") else { throw Failure.noHeader }
        let n = header.firstIndex { $0 == "username" || $0 == "login" || $0 == "user" }
        return try rows.dropFirst().map { r in
            guard r.count == header.count else { throw Failure.malformed }
            return ImportedLogin(url: r[u].trimmingCharacters(in: .whitespaces),
                                 username: n.flatMap { $0 < r.count ? r[$0] : nil } ?? "",
                                 password: r[p])
        }
    }

    /// RFC 4180 records: quoted fields may hold commas, quotes ("") and newlines.
    private static func records(_ text: String) throws -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, atFieldStart = true, closed = false
        var it = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = nil
        func next() -> Unicode.Scalar? { if let p = pending { pending = nil; return p }; return it.next() }
        func endField() { row.append(field); field = ""; atFieldStart = true; closed = false }
        func endRow() { endField(); if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }; row = [] }
        while let c = next() {
            if quoted {
                if c == "\"" {
                    if let d = next() {
                        if d == "\"" { field.unicodeScalars.append("\"") } else { quoted = false; closed = true; pending = d }
                    } else { quoted = false; closed = true }
                } else { field.unicodeScalars.append(c) }
                continue
            }
            switch c {
            case "\"" where atFieldStart: quoted = true; atFieldStart = false
            case ",": endField()
            case "\r": if let d = next(), d != "\n" { pending = d }; endRow()
            case "\n": endRow()
            case "\u{FEFF}" where rows.isEmpty && row.isEmpty && field.isEmpty: break
            default:
                guard !closed, c != "\"" else { throw Failure.malformed }
                field.unicodeScalars.append(c); atFieldStart = false
            }
        }
        guard !quoted else { throw Failure.malformed }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }
}
