import CryptoKit
import Foundation
import Security

/// ArcLite owns a separate generic-password service per profile and origin.
/// Imports use insert-only semantics even if another process changes the Keychain.
struct PasswordStore {
    let profile: String

    init(config: URL?) {
        profile = config.map {
            SHA256.hash(data: Data($0.standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
        } ?? "default"
    }

    private func query(_ origin: String, username: String? = nil) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "ArcLite.Passwords.\(profile).\(origin)"
        ]
        if let username { q[kSecAttrAccount as String] = username }
        return q
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    func usernames(_ origin: String) throws -> [String] {
        var q = query(origin)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try check(status)
        return (result as? [[String: Any]] ?? []).compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }

    func password(_ c: Credential) throws -> String {
        var q = query(c.origin, username: c.username)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        try check(SecItemCopyMatching(q as CFDictionary, &result))
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return value
    }

    func insert(_ c: Credential, password: String) throws -> Bool {
        var q = query(c.origin, username: c.username)
        q[kSecValueData as String] = Data(password.utf8)
        q[kSecAttrLabel as String] = "ArcLite • \(c.origin)"
        let status = SecItemAdd(q as CFDictionary, nil)
        if status == errSecDuplicateItem { return false }
        try check(status)
        return true
    }

    func update(_ c: Credential, password: String) throws {
        let changes = [kSecValueData as String: Data(password.utf8)]
        try check(SecItemUpdate(query(c.origin, username: c.username) as CFDictionary, changes as CFDictionary))
    }

    func delete(_ c: Credential) throws {
        try check(SecItemDelete(query(c.origin, username: c.username) as CFDictionary))
    }
}
