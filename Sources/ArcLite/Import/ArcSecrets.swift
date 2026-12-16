import Foundation

// The rest of "Import from Arc": the sign-in cookies, saved passwords and addresses of each Arc
// profile a Space uses. Everything is read from private copies of the profile's databases.

/// Which cookies are worth bringing over: first-party cookies of sites you actually used recently,
/// without ad and analytics cookies. Pure logic, unit tested.
enum CookieFilter {
    struct Stats: Equatable {
        var kept = 0, trackers = 0, unused = 0, expired = 0, partitioned = 0, unreadable = 0
        mutating func add(_ o: Stats) {
            kept += o.kept; trackers += o.trackers; unused += o.unused
            expired += o.expired; partitioned += o.partitioned; unreadable += o.unreadable
        }
    }

    /// How far back a visit makes a site count as used.
    static let recentDays = 180

    static let trackerPrefixes = [
        "_ga", "_gid", "_gat", "__utm", "_gcl", "_fbp", "_fbc", "_uet", "_clck", "_clsk", "_hj", "ajs_",
        "mp_", "amplitude", "_scid", "_tt_", "_ttp", "_pin_unauth", "__qca", "_rdt_", "__gads", "__gpi",
        "_cs_", "optimizely", "_mkto_trk", "hubspotutk", "__hssc", "__hstc", "__hssrc", "_parsely",
        "AMCV_", "AMCVS_", "s_cc", "s_sq", "s_vi", "_dc_gtm", "_lr_", "_derived_epik", "_pinterest_ct",
        "_sp_id", "_sp_ses", "_chartbeat", "_cb", "__adroll", "__ar_v4", "_vwo", "_ym_", "__kla_id",
    ]
    static let trackerNames: Set<String> = ["IDE", "DSID", "test_cookie", "MUID", "ANONCHK", "__cf_bm_ads", "uuid2", "anj"]
    static let trackerDomains = [
        "doubleclick.net", "google-analytics.com", "googleadservices.com", "googlesyndication.com",
        "googletagmanager.com", "adnxs.com", "criteo.com", "criteo.net", "taboola.com", "outbrain.com",
        "scorecardresearch.com", "quantserve.com", "amazon-adsystem.com", "adsrvr.org", "rubiconproject.com",
        "pubmatic.com", "casalemedia.com", "openx.net", "demdex.net", "everesttech.net", "agkn.com",
        "bluekai.com", "krxd.net", "mathtag.com", "rlcdn.com", "tapad.com", "hotjar.com", "mixpanel.com",
        "segment.io", "segment.com", "clarity.ms", "yieldmo.com", "sharethrough.com", "33across.com",
        "smartadserver.com", "media.net", "bidswitch.net", "contextweb.com", "lijit.com", "sonobi.com",
        "teads.tv", "adform.net", "turn.com", "addthis.com", "sharethis.com", "moatads.com", "omtrdc.net",
        "2o7.net", "bat.bing.com", "ads.linkedin.com", "analytics.tiktok.com", "ct.pinterest.com",
        "ads-twitter.com", "analytics.twitter.com", "hubspot.com", "hs-analytics.net", "newrelic.com", "nr-data.net",
    ]

    /// Second-level labels that sit under a country code like a TLD (example.co.uk, example.com.au).
    private static let countrySecondLevels: Set<String> = ["co", "com", "net", "org", "ac", "gov", "edu", "ne", "or", "gob", "nic"]

    /// The site a host belongs to ("mail.google.com" -> "google.com", "www.bbc.co.uk" -> "bbc.co.uk").
    /// A close approximation of the public suffix list that needs no data file.
    static func site(_ host: String) -> String {
        var h = host.lowercased()
        while h.hasPrefix(".") { h.removeFirst() }
        if h.hasSuffix(".") { h.removeLast() }
        let labels = h.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return h }
        if labels.allSatisfy({ Int($0) != nil }) { return h }   // IPv4
        let tld = labels[labels.count - 1], second = labels[labels.count - 2]
        let take = tld.count == 2 && countrySecondLevels.contains(second) ? 3 : 2
        return labels.suffix(take).joined(separator: ".")
    }

    static func isTracker(name: String, host: String) -> Bool {
        if trackerNames.contains(name) || trackerPrefixes.contains(where: { name.hasPrefix($0) }) { return true }
        var h = host.lowercased()
        while h.hasPrefix(".") { h.removeFirst() }
        return trackerDomains.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    enum Verdict: Equatable { case keep, tracker, unused, expired, partitioned }

    /// `usedSites` is nil when the profile's history could not be read: then every site counts as used.
    static func verdict(name: String, host: String, partitioned: Bool, expires: Date?, now: Date,
                        usedSites: Set<String>?) -> Verdict {
        if partitioned { return .partitioned }
        if let expires, expires <= now { return .expired }
        if isTracker(name: name, host: host) { return .tracker }
        if let usedSites, !usedSites.contains(site(host)) { return .unused }
        return .keep
    }
}

/// A saved address from Arc's autofill, as the fill script uses it.
struct AutofillAddress: Codable, Equatable {
    var fullName = "", givenName = "", additionalName = "", familyName = ""
    var organization = "", email = "", phone = ""
    var street = "", city = "", state = "", postalCode = "", country = ""

    var isEmpty: Bool { [fullName, givenName, familyName, organization, email, phone, street, city, postalCode].allSatisfy(\.isEmpty) }

    /// One line for menus: "Ada Lovelace, 12 Example St, London".
    var summary: String {
        let name = fullName.isEmpty ? [givenName, familyName].filter { !$0.isEmpty }.joined(separator: " ") : fullName
        let firstLine = street.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return [name, firstLine, city].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Chromium's FieldType numbers in address_type_tokens.
    mutating func set(chromiumType: Int, value: String) {
        switch chromiumType {
        case 3: givenName = value
        case 4: additionalName = value
        case 5: familyName = value
        case 7: fullName = value
        case 9: email = value
        case 14: phone = value
        case 10 where phone.isEmpty: phone = value
        case 30 where street.isEmpty: street = value
        case 31 where !street.isEmpty && !street.contains("\n"): street += "\n" + value
        case 77: street = value
        case 33: city = value
        case 34: state = value
        case 35: postalCode = value
        case 36: country = value
        case 60: organization = value
        default: break
        }
    }

    /// Same person at the same place, ignoring case and spacing.
    func sameAs(_ o: AutofillAddress) -> Bool {
        func k(_ a: AutofillAddress) -> String {
            [a.summary, a.postalCode, a.phone].joined(separator: "|").lowercased().filter { !$0.isWhitespace }
        }
        return k(self) == k(o)
    }
}

/// Saved addresses live in the Keychain next to the passwords, shared by every Space of the profile.
struct AutofillStore {
    let profile: String
    init(config: URL?) { profile = PasswordStore(config: config).profile }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "ArcLite.Autofill.\(profile)",
         kSecAttrAccount as String: "addresses"]
    }

    func addresses() throws -> [AutofillAddress] {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecItemNotFound { return [] }
        guard st == errSecSuccess, let data = out as? Data else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(st)) }
        return try JSONDecoder().decode([AutofillAddress].self, from: data)
    }

    /// Adds the addresses not already saved; returns how many were new.
    @discardableResult
    func merge(_ new: [AutofillAddress]) throws -> Int {
        var all = try addresses()
        var added = 0
        for a in new where !a.isEmpty && !all.contains(where: { $0.sameAs(a) }) { all.append(a); added += 1 }
        guard added > 0 else { return 0 }
        let data = try JSONEncoder().encode(all)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "ArcLite • Addresses"
        var st = SecItemAdd(add as CFDictionary, nil)
        if st == errSecDuplicateItem {
            st = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard st == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(st)) }
        return added
    }
}

struct ArcSecrets {
    struct Options: Equatable { var cookies = false, passwords = false, addresses = false }

    struct Profile {
        var cookies: [HTTPCookie] = []
        var logins: [ChromiumLogin] = []
        var addresses: [AutofillAddress] = []
    }

    /// Keyed like ArcHistory: "default" or "custom:Profile 5".
    var profiles: [String: Profile] = [:]
    var cookieStats = CookieFilter.Stats()
    var loginFailures = 0
    /// Why the Keychain key could not be read; sign-ins and passwords are then skipped.
    var keyError: String?
    var unreadableProfiles = 0

    /// Profile folder for a sidebar profile key, refusing anything but Default and "Profile N".
    static func folder(for profile: String, userData: URL) -> URL? {
        if profile == "default" { return userData.appendingPathComponent("Default") }
        guard profile.hasPrefix("custom:") else { return nil }
        let name = String(profile.dropFirst("custom:".count))
        guard name.range(of: "^Profile [0-9]+$", options: .regularExpression) != nil else { return nil }
        let url = userData.appendingPathComponent(name)
        return url.resolvingSymlinksInPath() == url.standardizedFileURL ? url : nil
    }

    /// Reads what `options` asks for. Asking for cookies or passwords reads "Arc Safe Storage" from the
    /// Keychain, which shows the macOS access prompt: call it only after the user chose to import.
    static func read(sidebar: URL, profiles keys: Set<String>, options: Options, now: Date = Date()) -> ArcSecrets {
        var result = ArcSecrets()
        let userData = sidebar.deletingLastPathComponent().appendingPathComponent("User Data")
        var key: Data?
        if options.cookies || options.passwords {
            do { key = try ChromiumSafeStorage.key(service: "Arc Safe Storage") }
            catch { result.keyError = error.localizedDescription }
        }
        for profileKey in keys.sorted() {
            guard let dir = folder(for: profileKey, userData: userData) else { result.unreadableProfiles += 1; continue }
            var p = Profile()
            if options.cookies, let key {
                let used = usedSites(history: dir.appendingPathComponent("History"), now: now)
                if let (cookies, stats) = try? readCookies(dir.appendingPathComponent("Cookies"), key: key, usedSites: used, now: now) {
                    p.cookies = cookies
                    result.cookieStats.add(stats)
                } else { result.unreadableProfiles += 1 }
            }
            if options.passwords, let key {
                for file in ["Login Data", "Login Data For Account"] {
                    let url = dir.appendingPathComponent(file)
                    guard FileManager.default.fileExists(atPath: url.path),
                          let r = try? ChromiumLoginData.read(file: url, key: key) else { continue }
                    p.logins += r.logins.filter { !$0.neverSave && !$0.password.isEmpty }
                    result.loginFailures += r.failed
                }
            }
            if options.addresses {
                p.addresses = (try? readAddresses(dir.appendingPathComponent("Web Data"))) ?? []
            }
            result.profiles[profileKey] = p
        }
        return result
    }

    /// Sites visited in the last `CookieFilter.recentDays`; nil if the history can't be read.
    static func usedSites(history: URL, now: Date) -> Set<String>? {
        guard FileManager.default.fileExists(atPath: history.path),
              let db = try? ChromiumDatabase(copying: history) else { return nil }
        defer { db.close() }
        let since = (now.timeIntervalSince1970 - Double(CookieFilter.recentDays) * 86_400 + 11_644_473_600) * 1_000_000
        guard let rows = try? db.query("SELECT url FROM urls WHERE last_visit_time > \(Int64(since))") else { return nil }
        var sites = Set<String>()
        for r in rows { if let s = r["url"]?.string, let h = URL(string: s)?.host { sites.insert(CookieFilter.site(h)) } }
        return sites
    }

    /// Chromium time (microseconds since 1601) to Date; nil for 0.
    static func date(chromium t: Int64) -> Date? {
        guard t > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(t) / 1_000_000 - 11_644_473_600)
    }

    /// Session cookies (no expiry) get this lifetime, so a sign-in survives ArcLite's first relaunch
    /// the way it survived Arc's session restore.
    static let sessionLifetime: TimeInterval = 14 * 86_400

    static func readCookies(_ file: URL, key: Data, usedSites: Set<String>?, now: Date) throws -> ([HTTPCookie], CookieFilter.Stats) {
        let db = try ChromiumDatabase(copying: file)
        defer { db.close() }
        let rows = try db.query("""
            SELECT host_key, top_frame_site_key, name, value, encrypted_value, path, expires_utc,
                   is_secure, is_httponly, has_expires, samesite FROM cookies
            """)
        var stats = CookieFilter.Stats(), out: [HTTPCookie] = []
        for r in rows {
            let host = r["host_key"]?.string ?? "", name = r["name"]?.string ?? ""
            let hasExpiry = (r["has_expires"]?.int ?? 0) != 0
            let expires = hasExpiry ? date(chromium: r["expires_utc"]?.int ?? 0) : nil
            let partitioned = !(r["top_frame_site_key"]?.string ?? "").isEmpty
            switch CookieFilter.verdict(name: name, host: host, partitioned: partitioned, expires: expires, now: now, usedSites: usedSites) {
            case .partitioned: stats.partitioned += 1; continue
            case .expired: stats.expired += 1; continue
            case .tracker: stats.trackers += 1; continue
            case .unused: stats.unused += 1; continue
            case .keep: break
            }
            var value = r["value"]?.string ?? ""
            if value.isEmpty, let blob = r["encrypted_value"]?.data, !blob.isEmpty {
                guard let v = ChromiumCrypto.decryptString(blob, key: key, host: host) else { stats.unreadable += 1; continue }
                value = v
            }
            guard let c = cookie(host: host, name: name, value: value, path: r["path"]?.string ?? "/",
                                 expires: expires ?? now.addingTimeInterval(sessionLifetime),
                                 secure: (r["is_secure"]?.int ?? 0) != 0, httpOnly: (r["is_httponly"]?.int ?? 0) != 0,
                                 sameSite: Int(r["samesite"]?.int ?? -1)) else { stats.unreadable += 1; continue }
            out.append(c)
            stats.kept += 1
        }
        return (out, stats)
    }

    /// A host_key with a leading dot is a domain cookie; without one it is sent only to that host.
    static func cookie(host: String, name: String, value: String, path: String, expires: Date,
                       secure: Bool, httpOnly: Bool, sameSite: Int) -> HTTPCookie? {
        guard !host.isEmpty, !name.isEmpty else { return nil }
        var p: [HTTPCookiePropertyKey: Any] = [
            .domain: host, .path: path.isEmpty ? "/" : path, .name: name, .value: value, .expires: expires,
        ]
        if secure { p[.secure] = "TRUE" }
        if httpOnly { p[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        switch sameSite {
        case 1: p[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax.rawValue
        case 2: p[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict.rawValue
        default: break
        }
        return HTTPCookie(properties: p)
    }

    /// Addresses from Web Data, most used first.
    static func readAddresses(_ file: URL) throws -> [AutofillAddress] {
        let db = try ChromiumDatabase(copying: file)
        defer { db.close() }
        guard try !db.columns(of: "address_type_tokens").isEmpty else { return [] }
        let order = try db.query("SELECT guid FROM addresses ORDER BY use_count DESC, use_date DESC").compactMap { $0["guid"]?.string }
        var byGUID: [String: AutofillAddress] = [:]
        // Lines before street_address, so a full street_address (77) wins over line 1 and 2.
        for r in try db.query("SELECT guid, type, value FROM address_type_tokens WHERE value <> '' ORDER BY guid, type") {
            guard let g = r["guid"]?.string, let t = r["type"]?.int, let v = r["value"]?.string else { continue }
            byGUID[g, default: AutofillAddress()].set(chromiumType: Int(t), value: v)
        }
        var result: [AutofillAddress] = []
        for g in order { if let a = byGUID[g], !a.isEmpty, !result.contains(where: { $0.sameAs(a) }) { result.append(a) } }
        return result
    }
}

extension ArcSecrets {
    /// Saves imported logins into ArcLite's Keychain store without replacing any it already has.
    static func saveLogins(_ logins: [ChromiumLogin], into store: PasswordStore) -> (added: Int, skipped: Int) {
        var added = 0, skipped = 0
        var seen = Set<Credential>()
        for l in logins {
            let url = URL(string: l.originURL).flatMap { $0.host == nil ? nil : $0 } ?? URL(string: l.signonRealm)
            guard let url, let c = Credential(url: url, username: l.username), seen.insert(c).inserted else { skipped += 1; continue }
            if (try? store.insert(c, password: l.password)) == true { added += 1 } else { skipped += 1 }
        }
        return (added, skipped)
    }
}
