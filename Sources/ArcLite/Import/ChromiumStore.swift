import CommonCrypto
import CryptoKit
import Foundation
import Security
import SQLite3

// Reading data saved by Chromium browsers on macOS (Arc, Chrome, Brave, Edge): the Safe Storage key,
// the v10 value encryption, and read-only SQLite access to a copy of the profile's databases.
// Used by the password import; the cookie import can use the same three pieces.

/// The "<Browser> Safe Storage" secret in the login keychain and the AES key derived from it.
enum ChromiumSafeStorage {
    enum Failure: Error, LocalizedError {
        case notFound(String)
        case denied(String)
        case keychain(String, OSStatus)

        var errorDescription: String? {
            switch self {
            case .notFound(let s): return "No \"\(s)\" item in the keychain"
            case .denied(let s): return "Access to \"\(s)\" was not allowed"
            case .keychain(let s, let st): return "Could not read \"\(s)\" from the keychain (\(st))"
            }
        }
    }

    /// Reads the Safe Storage password and derives the AES-128 key. macOS shows its "wants to use your
    /// confidential information" prompt here, so call this only after the user asked for an import.
    static func key(service: String) throws -> Data {
        deriveKey(password: try password(service: service))
    }

    /// The raw keychain secret (never log it).
    static func password(service: String) throws -> Data {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        switch st {
        case errSecSuccess:
            guard let d = out as? Data else { throw Failure.keychain(service, st) }
            return d
        case errSecItemNotFound: throw Failure.notFound(service)
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed: throw Failure.denied(service)
        default: throw Failure.keychain(service, st)
        }
    }

    /// PBKDF2-HMAC-SHA1(password, "saltysalt", 1003 rounds, 16 bytes), Chromium's macOS key.
    static func deriveKey(password: Data) -> Data {
        let salt = Array("saltysalt".utf8)
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let st = password.withUnsafeBytes { pw in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                 pw.baseAddress?.assumingMemoryBound(to: Int8.self), pw.count,
                                 salt, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                                 &key, key.count)
        }
        precondition(st == kCCSuccess, "PBKDF2 failed")
        return Data(key)
    }
}

/// Chromium's macOS value encryption: "v10" + AES-128-CBC(PKCS7, IV = 16 spaces).
enum ChromiumCrypto {
    static let prefix = Data("v10".utf8)
    static let iv = Data(repeating: 0x20, count: kCCBlockSizeAES128)

    /// Decrypts a password_value or encrypted_value blob. Values without the v10 prefix are returned as
    /// they are (very old profiles kept them in plain text). Some Chromium versions put SHA256(host)
    /// in front of the plaintext: pass the row's host (cookies: host_key; passwords: signon_realm's
    /// host) to strip it exactly, otherwise it is stripped when the rest is text and the hash is not.
    /// Returns nil when the key is wrong or the data is damaged.
    static func decrypt(_ data: Data, key: Data, host: String? = nil) -> Data? {
        guard data.starts(with: prefix) else { return data }
        let body = data.dropFirst(prefix.count)
        guard let plain = aes(Data(body), key: key, encrypt: false) else { return nil }
        return stripHostHash(plain, host: host)
    }

    /// decrypt() as UTF-8 text.
    static func decryptString(_ data: Data, key: Data, host: String? = nil) -> String? {
        decrypt(data, key: key, host: host).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// The reverse, for tests and fixtures: "v10" + ciphertext, optionally with the host hash in front.
    static func encrypt(_ plain: Data, key: Data, hostHash host: String? = nil) -> Data? {
        var p = Data()
        if let host { p.append(Data(SHA256.hash(data: Data(host.utf8)))) }
        p.append(plain)
        return aes(p, key: key, encrypt: true).map { prefix + $0 }
    }

    static func stripHostHash(_ plain: Data, host: String?) -> Data {
        guard plain.count >= 32 else { return plain }
        let head = plain.prefix(32), rest = plain.dropFirst(32)
        if let host {
            let hashes = Set([host, host.hasPrefix(".") ? String(host.dropFirst()) : "." + host]
                .map { Data(SHA256.hash(data: Data($0.utf8))) })
            return hashes.contains(Data(head)) ? Data(rest) : plain
        }
        // No host to compare: a 32-byte binary head followed by valid text is almost surely the hash.
        let headIsText = String(data: Data(head), encoding: .utf8).map { !$0.contains { $0.isASCII && $0.asciiValue! < 0x20 } } ?? false
        if !headIsText, String(data: Data(rest), encoding: .utf8) != nil { return Data(rest) }
        return plain
    }

    private static func aes(_ input: Data, key: Data, encrypt: Bool) -> Data? {
        guard key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES256 else { return nil }
        var out = Data(count: input.count + kCCBlockSizeAES128)
        let outCap = out.count
        var moved = 0
        let st = out.withUnsafeMutableBytes { o in
            input.withUnsafeBytes { i in
                key.withUnsafeBytes { k in
                    iv.withUnsafeBytes { v in
                        CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionPKCS7Padding),
                                k.baseAddress, key.count, v.baseAddress,
                                i.baseAddress, input.count, o.baseAddress, outCap, &moved)
                    }
                }
            }
        }
        guard st == kCCSuccess else { return nil }
        return out.prefix(moved)
    }
}

/// A read-only SQLite database opened from a private copy of a Chromium profile file, so a running
/// browser's lock never blocks us and nothing is ever written near its folder.
final class ChromiumDatabase {
    enum Failure: Error, LocalizedError {
        case copy(String), open(String), query(String)
        var errorDescription: String? {
            switch self {
            case .copy(let s): return "Could not copy the database: \(s)"
            case .open(let s): return "Could not open the database: \(s)"
            case .query(let s): return "Could not read the database: \(s)"
            }
        }
    }

    private var db: OpaquePointer?
    private let tempDir: URL

    /// Copies `file` (plus any -wal/-journal beside it) into a fresh temp folder and opens the copy.
    init(copying file: URL) throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-chromium-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let dest = tempDir.appendingPathComponent("db")
            try FileManager.default.copyItem(at: file, to: dest)
            for ext in ["-wal", "-journal"] {
                let side = URL(fileURLWithPath: file.path + ext)
                if FileManager.default.fileExists(atPath: side.path) {
                    try? FileManager.default.copyItem(at: side, to: URL(fileURLWithPath: dest.path + ext))
                }
            }
            // The copy is ours, so SQLite may replay a WAL into it; still opened read-only.
            guard sqlite3_open_v2(dest.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
                throw Failure.open(msg)
            }
        } catch let e as Failure {
            close(); throw e
        } catch {
            close(); throw Failure.copy(error.localizedDescription)
        }
    }

    deinit { close() }

    func close() {
        if let db { sqlite3_close_v2(db) }
        db = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    enum Value {
        case null, int(Int64), real(Double), text(String), blob(Data)
        var string: String? { if case .text(let s) = self { return s }; if case .blob(let d) = self { return String(data: d, encoding: .utf8) }; return nil }
        var data: Data? { if case .blob(let d) = self { return d }; if case .text(let s) = self { return Data(s.utf8) }; return nil }
        var int: Int64? { if case .int(let i) = self { return i }; return nil }
    }

    /// Column names of a table (empty if it doesn't exist).
    func columns(of table: String) throws -> [String] {
        try query("PRAGMA table_info(\(table))").compactMap { $0["name"]?.string }
    }

    /// Runs a query and returns every row as column name -> value.
    func query(_ sql: String) throws -> [[String: Value]] {
        guard let db else { throw Failure.query("closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Failure.query(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(stmt) }
        var rows: [[String: Value]] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw Failure.query(String(cString: sqlite3_errmsg(db))) }
            var row: [String: Value] = [:]
            for c in 0..<sqlite3_column_count(stmt) {
                let name = String(cString: sqlite3_column_name(stmt, c))
                switch sqlite3_column_type(stmt, c) {
                case SQLITE_INTEGER: row[name] = .int(sqlite3_column_int64(stmt, c))
                case SQLITE_FLOAT: row[name] = .real(sqlite3_column_double(stmt, c))
                case SQLITE_TEXT: row[name] = .text(String(cString: sqlite3_column_text(stmt, c)))
                case SQLITE_BLOB:
                    let n = Int(sqlite3_column_bytes(stmt, c))
                    row[name] = .blob(n == 0 ? Data() : Data(bytes: sqlite3_column_blob(stmt, c), count: n))
                default: row[name] = .null
                }
            }
            rows.append(row)
        }
        return rows
    }
}

/// Chromium profile folders ("Default", "Profile 1", ...) under a User Data folder.
enum ChromiumProfiles {
    static let arcUserData = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Arc/User Data")

    /// Profile folders that contain `file`, Default first.
    static func folders(in userData: URL, containing file: String) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: userData.path)) ?? []
        return names.filter { $0 == "Default" || $0.hasPrefix("Profile ") }
            .sorted { ($0 == "Default" ? "" : $0).localizedStandardCompare($1 == "Default" ? "" : $1) == .orderedAscending }
            .map { userData.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent(file).path) }
    }
}

/// One row of a Chromium "Login Data" logins table, decrypted.
struct ChromiumLogin: Equatable {
    var originURL: String
    var actionURL: String
    var signonRealm: String
    var username: String
    var password: String
    /// "Never save" entries Chromium keeps as rows with blacklisted_by_user = 1.
    var neverSave: Bool
}

enum ChromiumLoginData {
    struct Result {
        var logins: [ChromiumLogin] = []
        /// Rows whose password could not be decrypted (wrong key or a newer format).
        var failed = 0
    }

    /// Reads one "Login Data" file. The file is copied first; the original is only read.
    static func read(file: URL, key: Data) throws -> Result {
        let db = try ChromiumDatabase(copying: file)
        defer { db.close() }
        let cols = Set(try db.columns(of: "logins"))
        guard cols.contains("origin_url"), cols.contains("password_value") else {
            throw ChromiumDatabase.Failure.query("no logins table")
        }
        let never = cols.contains("blacklisted_by_user") ? "blacklisted_by_user" : "0"
        let rows = try db.query("SELECT origin_url, action_url, signon_realm, username_value, password_value, \(never) AS never FROM logins")
        var r = Result()
        for row in rows {
            let realm = row["signon_realm"]?.string ?? ""
            let neverSave = (row["never"]?.int ?? 0) != 0
            let blob = row["password_value"]?.data ?? Data()
            var pw = ""
            if !blob.isEmpty {
                guard let s = ChromiumCrypto.decryptString(blob, key: key, host: URL(string: realm)?.host) else { r.failed += 1; continue }
                pw = s
            }
            r.logins.append(ChromiumLogin(originURL: row["origin_url"]?.string ?? "", actionURL: row["action_url"]?.string ?? "",
                                          signonRealm: realm, username: row["username_value"]?.string ?? "",
                                          password: pw, neverSave: neverSave))
        }
        return r
    }
}
