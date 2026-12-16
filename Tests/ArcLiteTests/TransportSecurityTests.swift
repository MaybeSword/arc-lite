import XCTest

/// The plain-HTTP exception must cover web content only, so ArcLite's own requests stay on HTTPS.
final class TransportSecurityTests: XCTestCase {
    func testATSExceptionIsLimitedToWebContent() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources/Info.plist").standardized
        let plist = try XCTUnwrap(NSDictionary(contentsOf: file) as? [String: Any])
        let ats = try XCTUnwrap(plist["NSAppTransportSecurity"] as? [String: Any])
        XCTAssertEqual(ats["NSAllowsArbitraryLoadsInWebContent"] as? Bool, true)
        XCTAssertNil(ats["NSAllowsArbitraryLoads"], "app-wide plain HTTP is not allowed")
        XCTAssertEqual(plist["LSFileQuarantineEnabled"] as? Bool, true)
    }
}
