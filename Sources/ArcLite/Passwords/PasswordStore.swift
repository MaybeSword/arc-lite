import CryptoKit
import Foundation
import Security

/// Where passwords are kept. The app uses the keychain; tests use the in-memory one.
protocol CredentialBackend: AnyObject {
    func list() throws -> [Credential]
    func password(for c: Credential) throws -> String?
    /// Adds or replaces the item for c (same origin and username).
    func save(_ c: Credential, password: String) throws
    func delete(_ c: Credential) throws
}

enum PasswordStoreError: Error, LocalizedError {
    case keychain(String, OSStatus)
    var errorDescription: String? {
        switch self {
        case .keychain(let what, let st):
            let msg = SecCopyErrorMessageString(st, nil) as String? ?? "error \(st)"
            return "Keychain \(what) failed: \(msg)"
        }
    }
}

/// Internet password items in the login keychain (kSecClassInternetPassword: server, account,
/// protocol, port). ArcLite's items carry its own security domain and creator code, so it never
/// lists, changes or deletes items made by Safari or other apps. Nothing is written to disk by us.
final class KeychainBackend: CredentialBackend {
    /// Kept apart per profile: a --config test run gets its own domain, never the real passwords.
    let domain: String
    static let creator: FourCharCode = 0x414C_5057 // 'ALPW'

    init(domain: String) { self.domain = domain }

    static func defaultDomain() -> String {
        guard let o = ConfigManager.overridePath else { return "ArcLite" }
        let h = SHA256.hash(data: Data(o.standardizedFileURL.path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return "ArcLite-test-\(h)"
    }

    private func base() -> [String: Any] {
        [kSecClass as String: kSecClassInternetPassword,
         kSecAttrSecurityDomain as String: domain,
         kSecAttrCreator as String: Self.creator]
    }

    private func query(for c: Credential) -> [String: Any] {
        var q = base()
        q[kSecAttrServer as String] = c.host
        q[kSecAttrAccount as String] = c.username
        q[kSecAttrProtocol as String] = c.scheme == "http" ? kSecAttrProtocolHTTP : kSecAttrProtocolHTTPS
        q[kSecAttrPort as String] = c.port
        return q
    }

    func list() throws -> [Credential] {
        var q = base()
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecItemNotFound { return [] }
        guard st == errSecSuccess else { throw PasswordStoreError.keychain("list", st) }
        let items = out as? [[String: Any]] ?? []
        return items.compactMap { a in
            guard let host = a[kSecAttrServer as String] as? String else { return nil }
            let proto = a[kSecAttrProtocol as String] as? String
            let http = proto == (kSecAttrProtocolHTTP as String)
            return Credential(scheme: http ? "http" : "https", host: host,
                              port: (a[kSecAttrPort as String] as? Int) ?? 0,
                              username: a[kSecAttrAccount as String] as? String ?? "",
                              created: a[kSecAttrCreationDate as String] as? Date,
                              modified: a[kSecAttrModificationDate as String] as? Date)
        }
    }

    func password(for c: Credential) throws -> String? {
        var q = query(for: c)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecItemNotFound { return nil }
        guard st == errSecSuccess, let d = out as? Data else { throw PasswordStoreError.keychain("read", st) }
        return String(data: d, encoding: .utf8)
    }

    func save(_ c: Credential, password: String) throws {
        let data = Data(password.utf8)
        let st = SecItemUpdate(query(for: c) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if st == errSecSuccess { return }
        guard st == errSecItemNotFound else { throw PasswordStoreError.keychain("update", st) }
        var add = query(for: c)
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = c.host
        add[kSecAttrComment as String] = "Saved by ArcLite"
        let st2 = SecItemAdd(add as CFDictionary, nil)
        guard st2 == errSecSuccess else { throw PasswordStoreError.keychain("save", st2) }
    }

    func delete(_ c: Credential) throws {
        let st = SecItemDelete(query(for: c) as CFDictionary)
        guard st == errSecSuccess || st == errSecItemNotFound else { throw PasswordStoreError.keychain("delete", st) }
    }

    /// Removes every item of this domain (tests and throwaway profiles only).
    func deleteAll() {
        SecItemDelete(base() as CFDictionary)
    }
}

/// For tests: the same contract, nothing leaves memory.
final class MemoryBackend: CredentialBackend {
    private var items: [String: (Credential, String)] = [:]
    func list() throws -> [Credential] { items.values.map(\.0) }
    func password(for c: Credential) throws -> String? { items[c.key]?.1 }
    func save(_ c: Credential, password: String) throws {
        var c = c
        let now = Date()
        c.created = items[c.key]?.0.created ?? now
        c.modified = now
        items[c.key] = (c, password)
    }
    func delete(_ c: Credential) throws { items[c.key] = nil }
}

/// The app's view of saved passwords: a cached list (no secrets) over a backend, plus the
/// never-save list. Passwords themselves are fetched one at a time and never cached.
final class PasswordStore {
    let backend: CredentialBackend
    let never: NeverSaveList
    private(set) var all: [Credential] = []
    private var loaded = false
    var onChange: (() -> Void)?

    init(backend: CredentialBackend, never: NeverSaveList) {
        self.backend = backend
        self.never = never
    }

    @discardableResult
    func reload() -> Error? {
        do { all = try backend.list(); loaded = true; return nil }
        catch { Log.write("passwords: \(error.localizedDescription)"); return error }
    }

    var credentials: [Credential] {
        if !loaded { reload() }
        return all
    }

    func matches(for page: URL) -> [Credential] { PasswordRules.matches(credentials, for: page) }

    func password(for c: Credential) -> String? {
        do { return try backend.password(for: c) }
        catch { Log.write("passwords: \(error.localizedDescription)"); return nil }
    }

    func save(_ c: Credential, password: String) throws {
        try backend.save(c, password: password)
        reload(); onChange?()
    }

    /// Changes the username or password; the old item goes when the identity changed.
    func update(_ old: Credential, to new: Credential, password: String) throws {
        try backend.save(new, password: password)
        if old.key != new.key { try backend.delete(old) }
        reload(); onChange?()
    }

    func delete(_ c: Credential) throws {
        try backend.delete(c)
        reload(); onChange?()
    }

    func decide(username: String, password: String, page: URL) -> SaveDecision {
        PasswordRules.decide(username: username, password: password, page: page, saved: credentials) { [weak self] in
            self?.password(for: $0)
        }
    }

    struct ImportSummary: Equatable {
        var added = 0, unchanged = 0, kept = 0, skipped = 0, failed = 0, neverSites = 0
        var text: String {
            var parts = ["\(added) added"]
            if unchanged > 0 { parts.append("\(unchanged) already saved") }
            if kept > 0 { parts.append("\(kept) kept (ArcLite already has a different password)") }
            if skipped > 0 { parts.append("\(skipped) skipped (not a web login)") }
            if failed > 0 { parts.append("\(failed) could not be read") }
            if neverSites > 0 { parts.append("\(neverSites) never-save site(s)") }
            return parts.joined(separator: ", ")
        }
    }

    /// Adds imported logins. An existing login with a different password is kept, not replaced.
    func importLogins(_ logins: [ImportedLogin]) -> ImportSummary {
        var s = ImportSummary()
        var known = Dictionary(credentials.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for l in logins {
            guard let u = URL(string: l.url), let c = Credential(url: u, username: l.username), !l.password.isEmpty else { s.skipped += 1; continue }
            if let existing = known[c.key] {
                if password(for: existing) == l.password { s.unchanged += 1 } else { s.kept += 1 }
                continue
            }
            do { try backend.save(c, password: l.password); known[c.key] = c; s.added += 1 }
            catch { Log.write("passwords: import: \(error.localizedDescription)"); s.failed += 1 }
        }
        reload(); onChange?()
        return s
    }
}
