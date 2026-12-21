import XCTest
@testable import ArcLite

final class ShortcutRunnerTests: XCTestCase {
    func testQueryParsing() {
        XCTAssertEqual(ShortcutRunner.query(from: "Run Shortcut Morning"), "Morning")
        XCTAssertEqual(ShortcutRunner.query(from: "run shortcut: Coffee Time"), "Coffee Time")
        XCTAssertEqual(ShortcutRunner.query(from: "  RUN SHORTCUT   Build Site  "), "Build Site")
        XCTAssertEqual(ShortcutRunner.query(from: "Run Shortcut"), "")
        XCTAssertEqual(ShortcutRunner.query(from: "Run Shortcut  "), "")
        XCTAssertNil(ShortcutRunner.query(from: "Run Shortcutx Morning"))
        XCTAssertNil(ShortcutRunner.query(from: "shortcut Morning"))
        XCTAssertNil(ShortcutRunner.query(from: "Morning"))
        XCTAssertNil(ShortcutRunner.query(from: ""))
    }

    func testParseList() {
        let names = ShortcutRunner.parseList("Morning\n  Coffee  \n\nMorning\nBuild Site\r\n")
        XCTAssertEqual(names, ["Morning", "Coffee", "Build Site"])
        XCTAssertEqual(ShortcutRunner.parseList(""), [])
    }

    func testMatching() {
        let names = ["Morning Routine", "Evening Routine", "Coffee", "Morning Coffee", "Make Coffee"]
        XCTAssertEqual(ShortcutRunner.matches(names, query: "coffee"), ["Coffee", "Make Coffee", "Morning Coffee"])
        XCTAssertEqual(ShortcutRunner.matches(names, query: "morning"), ["Morning Coffee", "Morning Routine"])
        XCTAssertEqual(ShortcutRunner.matches(names, query: "routine"), ["Evening Routine", "Morning Routine"])
        XCTAssertEqual(ShortcutRunner.matches(names, query: "COFF"), ["Coffee", "Make Coffee", "Morning Coffee"])
        XCTAssertEqual(ShortcutRunner.matches(names, query: ""), names)
        XCTAssertEqual(ShortcutRunner.matches(names, query: "zzz"), [])
    }
}
