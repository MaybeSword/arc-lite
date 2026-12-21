import XCTest
@testable import ArcLite

final class LinkHintsTests: XCTestCase {
    func testParseAllowsHTTPAndHTTPS() {
        XCTAssertEqual(LinkHints.parse(["href": "https://example.com/a"]), URL(string: "https://example.com/a"))
        XCTAssertEqual(LinkHints.parse(["href": "http://example.com"]), URL(string: "http://example.com"))
    }

    func testParseRejectsUnsafeAndNonWebSchemes() {
        XCTAssertNil(LinkHints.parse(["href": "javascript:alert(1)"]))
        XCTAssertNil(LinkHints.parse(["href": "mailto:test@example.com"]))
        XCTAssertNil(LinkHints.parse(["href": "tel:+15551234567"]))
        XCTAssertNil(LinkHints.parse(["href": "data:text/html,hi"]))
        XCTAssertNil(LinkHints.parse(["href": "about:blank"]))
        XCTAssertNil(LinkHints.parse(["href": "https://"]))
        XCTAssertNil(LinkHints.parse(["href": 123]))
        XCTAssertNil(LinkHints.parse("https://example.com"))
    }

    func testParseFileSchemeRequiresFileSource() {
        let target = ["href": "file:///tmp/page.html"]
        XCTAssertNil(LinkHints.parse(target))
        XCTAssertNil(LinkHints.parse(target, from: URL(string: "https://example.com")))
        XCTAssertEqual(LinkHints.parse(target, from: URL(string: "file:///tmp/index.html")),
                       URL(string: "file:///tmp/page.html"))
    }
}
