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

    func testPolicySpacesAndBlockedSites() {
        let open = RemotePolicy()
        XCTAssertTrue(open.allows(space: "anything"))
        XCTAssertFalse(open.blocks(host: "bank.com"))
        let p = RemotePolicy(spaces: ["School", " job search "], blocked: ["https://www.Bank.com/login", "*.paypal.com", "mail.google.com"])
        XCTAssertTrue(p.allows(space: "school")); XCTAssertTrue(p.allows(space: "Job Search"))
        XCTAssertFalse(p.allows(space: "personal"))
        XCTAssertEqual(p.blocked, ["bank.com", "paypal.com", "mail.google.com"])
        for h in ["bank.com", "www.bank.com", "secure.bank.com", "paypal.com", "www.paypal.com", "mail.google.com"] { XCTAssertTrue(p.blocks(host: h), h) }
        for h in ["notbank.com", "bank.com.evil.example", "google.com", "docs.google.com", ""] { XCTAssertFalse(p.blocks(host: h), h) }
        XCTAssertTrue(p.blocks(URL(string: "https://Secure.Bank.com/x")))
        XCTAssertTrue(p.blocks(host: "bank.com."), "trailing dot is the same site")
        XCTAssertTrue(p.blocks(URL(string: "https://www.bank.com.:443/x")))
        XCTAssertEqual(RemotePolicy(blocked: ["bank.com."]).blocked, ["bank.com"])
    }

    func testUploadsStayInTheFolder() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("arclite-upload-test-\(UUID().uuidString)")
        let folder = base.appendingPathComponent("Uploads"), outside = base.appendingPathComponent("secret.txt")
        try fm.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        try Data("ok".utf8).write(to: folder.appendingPathComponent("photo.png"))
        try Data("ok".utf8).write(to: folder.appendingPathComponent("sub/doc.pdf"))
        try Data("no".utf8).write(to: outside)
        try fm.createSymbolicLink(at: folder.appendingPathComponent("link.txt"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: folder.appendingPathComponent("escape"), withDestinationURL: base)

        XCTAssertEqual(try RemoteUploads.resolve(["photo.png", "sub/doc.pdf"], in: folder).map(\.lastPathComponent), ["photo.png", "doc.pdf"])
        XCTAssertNoThrow(try RemoteUploads.resolve([folder.appendingPathComponent("photo.png").path], in: folder))
        XCTAssertThrowsError(try RemoteUploads.resolve(["."], in: folder)) { XCTAssertTrue(($0 as? RemoteError)?.message.contains("folder itself") == true) }
        for bad in ["../secret.txt", "link.txt", "escape/secret.txt", outside.path, "/etc/passwd", "~/.ssh/id_rsa", "sub", "missing.png", "sub/../../secret.txt"] {
            XCTAssertThrowsError(try RemoteUploads.resolve([bad], in: folder), bad)
        }
        XCTAssertThrowsError(try RemoteUploads.resolve([], in: folder))
    }

    func testKeys() throws {
        XCTAssertEqual(try RemoteKeys.parse("Enter").code, 36)
        let st = try RemoteKeys.parse("Shift+Tab")
        XCTAssertEqual(st.code, 48); XCTAssertTrue(NSEvent.ModifierFlags(rawValue: st.flags).contains(.shift))
        XCTAssertNoThrow(try RemoteKeys.parse("Meta+a"))
        XCTAssertNoThrow(try RemoteKeys.parse("Control+a"))
        for bad in ["Meta+q", "Meta+w", "Meta+v", "cmd+c", "Meta+Shift+a", "Hyper+a", "NoSuchKey", ""] {
            XCTAssertThrowsError(try RemoteKeys.parse(bad), bad)
        }
        XCTAssertEqual(RemoteKeys.character("A")?.plain, "a")
        XCTAssertEqual(RemoteKeys.character("?")?.plain, "/")
        XCTAssertEqual(RemoteKeys.character("é")?.code, 0)
    }
}
