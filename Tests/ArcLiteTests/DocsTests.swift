import XCTest
@testable import ArcLite

final class DocsTests: XCTestCase {
    func testConfigDocsMatchSchema() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/config.md").standardized
        let committed = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(committed, Config.markdownDocs(), "docs/config.md is out of date; run scripts/build-app.sh")
    }
}
