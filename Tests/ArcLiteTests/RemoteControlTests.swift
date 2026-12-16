import XCTest
@testable import ArcLite

final class RemoteControlTests: XCTestCase {
    private func raw(_ headers: [String], body: String = "{}") -> Data {
        Data((["POST /rpc HTTP/1.1"] + headers + ["Content-Length: \(body.utf8.count)", "", body]).joined(separator: "\r\n").utf8)
    }

    func testParsesCompleteRequestsAndWaitsForPartialOnes() throws {
        let full = raw(["Host: 127.0.0.1:9555"], body: #"{"method":"tabs"}"#)
        let r = try XCTUnwrap(RemoteHTTP.parse(full))
        XCTAssertEqual(r.method, "POST"); XCTAssertEqual(r.path, "/rpc")
        XCTAssertEqual(String(decoding: r.body, as: UTF8.self), #"{"method":"tabs"}"#)
        XCTAssertNil(try RemoteHTTP.parse(full.dropLast(3)), "body not all here yet")
        XCTAssertNil(try RemoteHTTP.parse(Data("POST /rpc HTTP/1.1\r\nHost: x".utf8)), "headers not all here yet")
        XCTAssertThrowsError(try RemoteHTTP.parse(raw(["Host: 127.0.0.1:9555"], body: String(repeating: "a", count: 2 << 20))))
    }

    func testRefusals() throws {
        let tok = "abc123"
        func check(_ headers: [String]) throws -> Int? { RemoteHTTP.refusal(try XCTUnwrap(RemoteHTTP.parse(raw(headers))), token: tok, port: 9555)?.0 }
        XCTAssertNil(try check(["Host: 127.0.0.1:9555", "Authorization: Bearer abc123"]))
        XCTAssertNil(try check(["Host: localhost:9555", "Authorization: Bearer abc123"]))
        XCTAssertEqual(try check(["Host: 127.0.0.1:9555"]), 401)
        XCTAssertEqual(try check(["Host: 127.0.0.1:9555", "Authorization: Bearer abc124"]), 401)
        XCTAssertEqual(try check(["Host: 127.0.0.1:9555", "Authorization: Bearer abc1234"]), 401)
        XCTAssertEqual(try check(["Host: 127.0.0.1:9555", "Authorization: Bearer abc123", "Origin: https://evil.example"]), 403,
                       "web pages are refused even with the token")
        XCTAssertEqual(try check(["Host: evil.example:9555", "Authorization: Bearer abc123"]), 403, "DNS rebinding")
        XCTAssertEqual(try check(["Authorization: Bearer abc123"]), 403)
    }

    func testOnlyWebPagesOpen() {
        XCTAssertEqual(RemoteHTTP.pageURL("example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(RemoteHTTP.pageURL("http://example.com/a")?.absoluteString, "http://example.com/a")
        XCTAssertNotNil(RemoteHTTP.pageURL("about:blank"))
        XCTAssertNil(RemoteHTTP.pageURL("file:///etc/passwd"))
        XCTAssertNil(RemoteHTTP.pageURL("javascript:alert(1)"))
        XCTAssertNil(RemoteHTTP.pageURL(""))
    }

    func testMCPToolsAreWellFormed() {
        XCTAssertEqual(Set(MCPBridge.tools.map(\.name)).count, MCPBridge.tools.count)
        for t in MCPBridge.tools {
            XCTAssertTrue(t.name.hasPrefix("arclite_"))
            for r in t.required { XCTAssertNotNil(t.properties[r], "\(t.name) requires \(r)") }
            XCTAssertTrue(JSONSerialization.isValidJSONObject(t.properties))
        }
    }
}
