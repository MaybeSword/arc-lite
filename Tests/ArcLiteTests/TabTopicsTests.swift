import XCTest
@testable import ArcLite

final class TabTopicsTests: XCTestCase {
    func testTopicsPreserveIndicesAndSkipInvalidOrIsolatedTabs() {
        XCTAssertEqual(TabTopics.groups([[1,0], nil, [0,2], [4,0], [0,1], [0,0], [-1,0], [1], [.nan,0]]),
                       [[0,3], [2,4]])
    }

    func testBridgeDoesNotChain() {
        XCTAssertEqual(TabTopics.groups([[1,0], [0.8,0.6], [0.28,0.96]]), [[0,1]])
    }

    func testKeywordVotesOncePerTitle() {
        XCTAssertEqual(TabTopics.name(["The blog blog Swift", "Swift and Maps", "Maps"], host: "example.org"), "Swift Maps")
        XCTAssertEqual(TabTopics.name(["123"], host: "example.org"), "example.org")
    }
}
