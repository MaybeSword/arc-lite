import XCTest
@testable import ArcLite

final class PasswordTests: XCTestCase {
    func testExactHTTPSOrigin() {
        func login(_ input: String) -> Credential? {
            URL(string: input).flatMap { Credential(url: $0, username: "sample") }
        }
        let base = login("https://EXAMPLE.com:443/login?x=1")
        XCTAssertEqual(base?.origin, "https://example.com")
        XCTAssertEqual(base, login("https://example.com/other"))
        XCTAssertNotEqual(base, login("https://other.example.com/"))
        XCTAssertNotEqual(base, login("https://example.com:8443/"))
        XCTAssertNil(login("http://example.com"))
        XCTAssertNil(login("https://example.com@different.com"))
        XCTAssertNil(login("https://example.com:0"))
        XCTAssertNil(login("file:///tmp/test"))
    }

    func testQuotedCSV() throws {
        let text = "\u{FEFF}name,url,username,password,note\r\nTest,https://example.com,\"a,b\",\"p\"\"q\n2\",\r\n"
        XCTAssertEqual(try PasswordCSV.parse(text), [
            ImportedLogin(url: "https://example.com", username: "a,b", password: "p\"q\n2")
        ])
        XCTAssertThrowsError(try PasswordCSV.parse("url,password\nhttps://example.com,\"unterminated"))
        XCTAssertThrowsError(try PasswordCSV.parse("url,password\nhttps://example.com,a,b"))
        XCTAssertThrowsError(try PasswordCSV.parse("url,user\nhttps://example.com,b"))
    }

    func testProfileSeparation() {
        let test = PasswordStore(config: URL(fileURLWithPath: "/tmp/sample/config"))
        XCTAssertNotEqual(test.profile, PasswordStore(config: nil).profile)
        XCTAssertNotEqual(test.profile, PasswordStore(config: URL(fileURLWithPath: "/tmp/another/config")).profile)
    }
}
