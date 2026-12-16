import XCTest
@testable import ArcLite

final class ArcSecretsTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testSite() {
        XCTAssertEqual(CookieFilter.site("mail.google.com"), "google.com")
        XCTAssertEqual(CookieFilter.site(".accounts.google.com"), "google.com")
        XCTAssertEqual(CookieFilter.site("www.bbc.co.uk"), "bbc.co.uk")
        XCTAssertEqual(CookieFilter.site("github.com"), "github.com")
        XCTAssertEqual(CookieFilter.site("192.168.1.10"), "192.168.1.10")
    }

    func testVerdicts() {
        let used: Set<String> = ["github.com", "google.com"]
        func v(_ name: String, _ host: String, partitioned: Bool = false, expires: Date? = nil, used u: Set<String>? = used) -> CookieFilter.Verdict {
            CookieFilter.verdict(name: name, host: host, partitioned: partitioned, expires: expires, now: now, usedSites: u)
        }
        XCTAssertEqual(v("user_session", "github.com"), .keep)
        XCTAssertEqual(v("SID", ".google.com", expires: now.addingTimeInterval(3600)), .keep)
        XCTAssertEqual(v("_ga", ".github.com"), .tracker)
        XCTAssertEqual(v("id", ".doubleclick.net"), .tracker)
        XCTAssertEqual(v("IDE", ".google.com"), .tracker)
        XCTAssertEqual(v("session", "unvisited.example"), .unused)
        XCTAssertEqual(v("session", "unvisited.example", used: nil), .keep)
        XCTAssertEqual(v("user_session", "github.com", expires: now.addingTimeInterval(-1)), .expired)
        XCTAssertEqual(v("user_session", "github.com", partitioned: true), .partitioned)
    }

    func testDecryptsWithHostHash() throws {
        let key = ChromiumSafeStorage.deriveKey(password: Data("peanuts".utf8))
        let blob = try XCTUnwrap(ChromiumCrypto.encrypt(Data("secret-value".utf8), key: key, hostHash: ".github.com"))
        XCTAssertEqual(ChromiumCrypto.decryptString(blob, key: key, host: ".github.com"), "secret-value")
        let plain = try XCTUnwrap(ChromiumCrypto.encrypt(Data("no-hash".utf8), key: key))
        XCTAssertEqual(ChromiumCrypto.decryptString(plain, key: key, host: "github.com"), "no-hash")
        let wrong = ChromiumSafeStorage.deriveKey(password: Data("other".utf8))
        XCTAssertNotEqual(ChromiumCrypto.decryptString(blob, key: wrong, host: ".github.com"), "secret-value")
    }

    func testCookieShape() throws {
        let exp = now.addingTimeInterval(86_400)
        let domain = try XCTUnwrap(ArcSecrets.cookie(host: ".example.com", name: "a", value: "1", path: "", expires: exp,
                                                     secure: true, httpOnly: true, sameSite: 1))
        XCTAssertEqual(domain.domain, ".example.com")
        XCTAssertEqual(domain.path, "/")
        XCTAssertTrue(domain.isSecure)
        XCTAssertTrue(domain.isHTTPOnly)
        XCTAssertEqual(domain.sameSitePolicy, .sameSiteLax)
        XCTAssertFalse(domain.isSessionOnly)
        let host = try XCTUnwrap(ArcSecrets.cookie(host: "example.com", name: "b", value: "2", path: "/x", expires: exp,
                                                   secure: false, httpOnly: false, sameSite: -1))
        XCTAssertFalse(host.domain.hasPrefix("."))
        XCTAssertNil(host.sameSitePolicy)
        XCTAssertNil(ArcSecrets.cookie(host: "", name: "c", value: "", path: "/", expires: exp, secure: false, httpOnly: false, sameSite: 0))
    }

    func testChromiumTime() {
        XCTAssertNil(ArcSecrets.date(chromium: 0))
        let d = ArcSecrets.date(chromium: (1_800_000_000 + 11_644_473_600) * 1_000_000)
        XCTAssertEqual(d?.timeIntervalSince1970 ?? 0, 1_800_000_000, accuracy: 0.001)
    }

    func testAddressTokens() {
        var a = AutofillAddress()
        for (t, v) in [(3, "Ada"), (5, "Lovelace"), (7, "Ada Lovelace"), (14, "+44 20 0000 0000"), (30, "Line one"),
                       (31, "Line two"), (33, "London"), (35, "N1 1AA"), (36, "GB")] { a.set(chromiumType: t, value: v) }
        XCTAssertEqual(a.street, "Line one\nLine two")
        a.set(chromiumType: 77, value: "12 Example St\nFlat 3")
        XCTAssertEqual(a.street, "12 Example St\nFlat 3")
        XCTAssertEqual(a.summary, "Ada Lovelace, 12 Example St, London")
        var b = a; b.fullName = "ada  lovelace"
        XCTAssertTrue(a.sameAs(b))
        XCTAssertFalse(AutofillAddress().summary.contains(","))
        XCTAssertTrue(AutofillAddress().isEmpty)
    }

    func testProfileFolders() {
        let root = URL(fileURLWithPath: "/tmp/Arc/User Data")
        XCTAssertEqual(ArcSecrets.folder(for: "default", userData: root)?.lastPathComponent, "Default")
        XCTAssertEqual(ArcSecrets.folder(for: "custom:Profile 5", userData: root)?.lastPathComponent, "Profile 5")
        XCTAssertNil(ArcSecrets.folder(for: "custom:../../etc", userData: root))
        XCTAssertNil(ArcSecrets.folder(for: "other", userData: root))
    }
}
