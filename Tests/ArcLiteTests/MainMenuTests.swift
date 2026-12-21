import XCTest
import AppKit
@testable import ArcLite

final class MainMenuTests: XCTestCase {
    private var menu: NSMenu!
    private let delegate = AppDelegate()

    override func setUp() {
        _ = NSApplication.shared
        delegate.buildMenu()
        menu = NSApp.mainMenu
    }

    private func sub(_ title: String) throws -> NSMenu { try XCTUnwrap(menu.item(withTitle: title)?.submenu, title) }

    func testTopLevelMenus() {
        XCTAssertEqual(menu.items.map(\.title), ["ArcLite", "File", "Edit", "Passwords", "View", "History", "Tabs", "Window", "Help"])
        XCTAssertEqual(NSApp.windowsMenu?.title, "Window")
        XCTAssertEqual(NSApp.helpMenu?.title, "Help")
        XCTAssertNotNil(NSApp.servicesMenu)
    }

    /// Editing commands go to the first responder (page, address bar or command bar), never a fixed target.
    func testEditMenuUsesFirstResponder() throws {
        let edit = try sub("Edit")
        let expected: [(String, String, String, NSEvent.ModifierFlags)] = [
            ("Undo", "undo:", "z", .command), ("Redo", "redo:", "z", [.command, .shift]),
            ("Cut", "cut:", "x", .command), ("Copy", "copy:", "c", .command), ("Paste", "paste:", "v", .command),
            ("Paste and Match Style", "pasteAsPlainText:", "v", [.command, .option, .shift]),
            ("Delete", "delete:", "", .command), ("Select All", "selectAll:", "a", .command),
        ]
        for (title, sel, key, mods) in expected {
            let i = try XCTUnwrap(edit.item(withTitle: title), title)
            XCTAssertNil(i.target, title)
            XCTAssertEqual(i.action.map(NSStringFromSelector), sel, title)
            XCTAssertEqual(i.keyEquivalent, key, title)
            if !key.isEmpty { XCTAssertEqual(i.keyEquivalentModifierMask, mods, title) }
        }
    }

    func testBrowserActionsShowTheirShortcuts() throws {
        func check(_ menuTitle: String, _ title: String, _ key: String, _ mods: NSEvent.ModifierFlags) throws {
            let i = try XCTUnwrap(try sub(menuTitle).item(withTitle: title), title)
            XCTAssertEqual(i.keyEquivalent, key, title)
            XCTAssertEqual(i.keyEquivalentModifierMask, mods, title)
        }
        try check("File", "New Tab", "t", .command)
        try check("File", "New Window", "n", .command)
        try check("File", "New Private Window", "n", [.command, .shift])
        try check("File", "Close Tab", "w", .command)
        try check("File", "Close Window", "w", [.command, .shift])
        try check("File", "Reopen Closed Tab", "t", [.command, .shift])
        try check("File", "Open Location…", "l", .command)
        try check("View", "Toggle Sidebar", "s", .command)
        try check("View", "Reload Page", "r", .command)
        try check("History", "Back", "[", .command)
        try check("History", "Forward", "]", .command)
        try check("Tabs", "Next Tab", "\t", .control)
        try check("Tabs", "Pin or Unpin Tab", "d", .command)
        try check("Edit", "Copy URL", "c", [.command, .shift])
        let window = try sub("Window")
        XCTAssertNotNil(window.item(withTitle: "Bring All to Front"))
        XCTAssertEqual(window.item(withTitle: "Minimize")?.keyEquivalent, "m")
    }
}
