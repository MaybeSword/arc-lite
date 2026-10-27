import XCTest
import WebKit
@testable import ArcLite

final class FileAccessTests: XCTestCase {
    let home = URL(fileURLWithPath: "/Users/someone")

    func testFolderOfANormalFileIsReadable() {
        let f = URL(fileURLWithPath: "/Users/someone/Sites/blog/index.html")
        XCTAssertEqual(WKWebView.readAccessScope(for: f, home: home).path, "/Users/someone/Sites/blog")
    }

    func testFileInHomeOrRootOnlyGetsItself() {
        for p in ["/Users/someone/page.html", "/page.html", "/Users/page.html", "/tmp/page.html", "/Users/someone/x/../page.html"] {
            let f = URL(fileURLWithPath: p)
            XCTAssertEqual(WKWebView.readAccessScope(for: f, home: home), f.standardizedFileURL, p)
        }
    }

    func testDeepTmpFolderIsReadable() {
        let f = URL(fileURLWithPath: "/tmp/site/a.html")
        XCTAssertEqual(WKWebView.readAccessScope(for: f, home: home).path, "/tmp/site")
    }
}
