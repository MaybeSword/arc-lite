import XCTest
@testable import ArcLite

final class ShortcutListTests: XCTestCase {
    private let table = Keybinds.table(from: Config(values: ["keybind": [
        "cmd+w=close-tab", "clear", "cmd+t=new-tab", "cmd+t=reload",
        "cmd+r=reload", "cmd+r=unbind", "cmd+1=goto-tab:1",
        "cmd+shift+equal=zoom-in", "cmd+equal=zoom-in"
    ]]))

    func testEffectiveBindingsAndStableOrder() {
        let groups = ShortcutList.groups(table, query: " ")
        XCTAssertEqual(groups.map(\.id), ["Navigation", "Page", "Tabs"])
        XCTAssertEqual(groups.flatMap(\.rows).map(\.title), ["Reload", "Zoom In", "Zoom In", "Go to Tab 1"])
        XCTAssertEqual(groups.flatMap(\.rows).map(\.keys), ["⌘T", "⌘=", "⇧⌘=", "⌘1"])
    }

    func testSearchAcrossCategoryActionAndKeys() {
        XCTAssertEqual(ShortcutList.groups(table, query: " tABS  1 ").map(\.id), ["Tabs"])
        XCTAssertEqual(ShortcutList.groups(table, query: "zoom CMD+Shift+=").flatMap(\.rows).map(\.keys), ["⇧⌘="])
        XCTAssertEqual(ShortcutList.groups(table, query: "⌘T").map(\.id), ["Navigation"])
        XCTAssertEqual(ShortcutList.groups(table, query: "cmd+t").map(\.id), ["Navigation"])
        XCTAssertTrue(ShortcutList.groups(table, query: "close").isEmpty)
        XCTAssertTrue(ShortcutList.groups([:], query: "").isEmpty)
    }
}
