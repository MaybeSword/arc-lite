import XCTest
@testable import ArcLite

final class CommandBarOrderingTests: XCTestCase {
    func testNavigationFirst() {
        for query in ["2024-01-15", "555-1234", "24/7", "9 - 3", "5 km in mi", "3pm PST in EST", "3pm phoenix to est", "now in mexico city"] {
            XCTAssertEqual(CommandBarOrdering.rows(for: query, navigation: "open", smart: ["result"]), ["open", "result"], query)
        }
    }

    func testExplicitArithmeticFirst() {
        for query in ["=24/7", "2*3", "2x3", "2 x 3", "(2)x3", "2×3", "2+3", "2^3", "(9-3)", "50%"] {
            XCTAssertEqual(CommandBarOrdering.rows(for: query, navigation: "open", smart: ["result"]), ["result", "open"], query)
        }
    }
}
