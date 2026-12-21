import XCTest
@testable import ArcLite

final class TabScrollTests: XCTestCase {
    let url = URL(string: "https://example.org/article")!

    func testOffsetSurvivesNewDocumentOnce() {
        var scroll = TabLifecycle.Scroll()
        scroll.report([12.5, 450.0])
        scroll.report([Double.nan, 1])
        scroll.unload(url: url)
        scroll.didCommit()
        XCTAssertEqual(scroll.take(for: url), [12.5, 450])
        XCTAssertNil(scroll.take(for: url))
    }

    func testRedirectConsumesOffset() {
        var scroll = TabLifecycle.Scroll()
        scroll.report([0.0, 450.0])
        scroll.unload(url: url)
        XCTAssertNil(scroll.take(for: url.appendingPathComponent("other")))
        XCTAssertNil(scroll.take(for: url))
    }

    func testDisabledOrBackAtTop() {
        var scroll = TabLifecycle.Scroll()
        scroll.report([0.0, 450.0])
        scroll.unload(url: nil)
        XCTAssertNil(scroll.take(for: url))
        scroll.report([0.0, 450.0])
        scroll.report([0.0, 0.0])
        scroll.unload(url: url)
        XCTAssertNil(scroll.take(for: url))
    }
}
