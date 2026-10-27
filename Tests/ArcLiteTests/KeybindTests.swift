import XCTest
import AppKit
@testable import ArcLite

final class KeybindTests: XCTestCase {
    func testEveryDefaultKeybindValidates() throws {
        let defs = try XCTUnwrap(Schema.byKey["keybind"]).defaults
        XCTAssertFalse(defs.isEmpty)
        for v in defs { XCTAssertNil(Schema.validateKeybind(v), v) }
        // And every default makes it into the table.
        XCTAssertEqual(Keybinds.table(from: .defaults).count, defs.count)
    }

    func testNewWindowIsCmdN() throws {
        let combo = try XCTUnwrap(KeyCombo.parse("cmd+n").combo)
        XCTAssertEqual(Keybinds.table(from: .defaults)[combo], "new-window")
        XCTAssertNil(Schema.validateKeybind("cmd+shift+f=new-folder"))
    }

    func testPeekSiteComparison() {
        XCTAssertEqual(BrowserController.site("mail.google.com"), BrowserController.site("docs.google.com"))
        XCTAssertNotEqual(BrowserController.site("github.com"), BrowserController.site("gitlab.com"))
        XCTAssertNotEqual(BrowserController.site("localhost"), BrowserController.site("127.0.0.1"))
    }

    func testPlainKeysAreRejectedButFKeysAndModifiedKeysPass() {
        for v in ["a=new-tab", "shift+a=new-tab", "escape=find", "esc=find", "tab=next-tab", "enter=reload",
                  "shift+escape=find", "delete=back", "space=reload", "left=back"] {
            XCTAssertNotNil(Schema.validateKeybind(v), v)
        }
        for v in ["f5=reload", "shift+f12=find", "f20=reload", "cmd+escape=find", "ctrl+tab=next-tab",
                  "alt+left=back", "a=unbind", "clear"] {
            XCTAssertNil(Schema.validateKeybind(v), v)
        }
        XCTAssertNotNil(Schema.validateKeybind("f21=reload"))
        XCTAssertNotNil(Schema.validateKeybind("f=reload"))
    }

    func testRejectedKeybindNeverReachesTheTable() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-kb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("config")
        try "keybind = a=new-tab\nkeybind = escape=find\nkeybind = f5=reload\n".write(to: f, atomically: true, encoding: .utf8)
        let parsed = ConfigParser.parse(file: f)
        let (c, d) = Config.build(entries: parsed.entries, previous: .defaults)
        XCTAssertEqual(d.count, 2)
        let t = Keybinds.table(from: c)
        XCTAssertNil(t[KeyCombo.parse("a").combo!])
        XCTAssertNil(t[KeyCombo.parse("escape").combo!])
        XCTAssertEqual(t[KeyCombo.parse("f5").combo!], "reload")
    }

    /// Every F-key a config accepts can also be produced by a key press.
    func testEveryParsableFKeyHasAKeyCode() throws {
        for n in 1...20 {
            let combo = try XCTUnwrap(KeyCombo.parse("f\(n)").combo)
            let code = try XCTUnwrap(Self.fKeyCodes[n - 1])
            let e = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function], timestamp: 0,
                                                   windowNumber: 0, context: nil, characters: "\u{F700}",
                                                   charactersIgnoringModifiers: "\u{F700}", isARepeat: false, keyCode: code))
            XCTAssertEqual(KeyCombo(event: e), combo, "f\(n)")
        }
    }

    static let fKeyCodes: [UInt16?] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
}

final class CommandRankTests: XCTestCase {
    func testQueryMayStartAnyWord() {
        XCTAssertTrue(CommandBar.startsWord("Turn Content Blocking Off", "content bl"))
        XCTAssertTrue(CommandBar.startsWord("Reload Config", "reload c"))
        XCTAssertFalse(CommandBar.startsWord("Reload Config", "onfig"), "middle of a word")
    }
}
