import XCTest
@testable import ArcLite

final class CloseSelectionTests: XCTestCase {
    private func tab(_ t: TimeInterval, pinned: Bool = false) -> Tab {
        Tab(url: URL(string: "https://example.com/\(t)"), pinned: pinned, lastActive: Date(timeIntervalSince1970: t))
    }

    func testRecentGoesBackToThePreviousTab() {
        let pin = tab(1, pinned: true), a = tab(5), b = tab(3), closing = tab(9)
        let order = [pin, closing, a, b]
        XCTAssertTrue(BrowserController.tabAfterClosing(closing, order: order, mode: "recent") === a)
    }

    func testNeighbors() {
        let p = tab(1, pinned: true), a = tab(2), b = tab(3), c = tab(4)
        let order = [p, a, b, c]
        XCTAssertTrue(BrowserController.tabAfterClosing(b, order: order, mode: "below") === c)
        XCTAssertTrue(BrowserController.tabAfterClosing(b, order: order, mode: "above") === a)
        XCTAssertTrue(BrowserController.tabAfterClosing(c, order: order, mode: "below") === b, "last tab falls back upward")
        XCTAssertTrue(BrowserController.tabAfterClosing(p, order: order, mode: "above") === a, "first tab falls back downward")
        XCTAssertNil(BrowserController.tabAfterClosing(a, order: [a], mode: "recent"))
    }
}
