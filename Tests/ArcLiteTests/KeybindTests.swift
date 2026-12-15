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

    /// The Arc shortcuts the owner relies on are all bound by default.
    func testArcShortcutsAreDefaults() throws {
        let t = Keybinds.table(from: .defaults)
        let expected = ["cmd+t": "new-tab", "cmd+l": "focus-address", "cmd+w": "close-tab", "cmd+n": "new-window",
                        "cmd+s": "toggle-sidebar", "cmd+r": "reload", "cmd+shift+r": "hard-reload",
                        "cmd+[": "back", "cmd+]": "forward", "cmd+d": "pin-tab", "cmd+shift+c": "copy-url",
                        "ctrl+tab": "next-tab", "ctrl+shift+tab": "previous-tab", "cmd+shift+t": "reopen-closed-tab",
                        "cmd+alt+right": "next-space", "cmd+alt+left": "previous-space", "ctrl+1": "goto-space:1",
                        "cmd+1": "goto-tab:1", "cmd+8": "goto-tab:8", "cmd+9": "last-tab"]
        for (k, v) in expected { XCTAssertEqual(t[try XCTUnwrap(KeyCombo.parse(k).combo)], v, k) }
    }

    func testUserKeybindOverridesOnlyItsOwnCombo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-kb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("config")
        try "keybind = cmd+t=command-bar\nkeybind = cmd+shift+]=next-tab\nkeybind = cmd+1=unbind\n".write(to: f, atomically: true, encoding: .utf8)
        let (c, d) = Config.build(entries: ConfigParser.parse(file: f).entries, previous: .defaults)
        XCTAssertTrue(d.isEmpty, "\(d)")
        let t = Keybinds.table(from: c)
        XCTAssertEqual(t[KeyCombo.parse("cmd+t").combo!], "command-bar")
        XCTAssertEqual(t[KeyCombo.parse("cmd+shift+]").combo!], "next-tab")
        XCTAssertNil(t[KeyCombo.parse("cmd+1").combo!])
        // The rest of the defaults are untouched.
        XCTAssertEqual(t[KeyCombo.parse("cmd+w").combo!], "close-tab")
        XCTAssertEqual(t[KeyCombo.parse("cmd+2").combo!], "goto-tab:2")
        XCTAssertEqual(t.count, Keybinds.table(from: .defaults).count)
    }

    func testGotoTabValidation() {
        XCTAssertNil(Schema.validateKeybind("cmd+3=goto-tab:3"))
        XCTAssertNil(Schema.validateKeybind("cmd+9=last-tab"))
        XCTAssertNotNil(Schema.validateKeybind("cmd+3=goto-tab:0"))
        XCTAssertNotNil(Schema.validateKeybind("cmd+3=goto-tab:x"))
        XCTAssertNotNil(Schema.validateKeybind("cmd+3=goto-space:"))
    }

    func testParseAliasesAndErrors() {
        XCTAssertEqual(KeyCombo.parse("Command+Shift+Comma").combo, KeyCombo.parse("cmd+shift+,").combo)
        XCTAssertEqual(KeyCombo.parse("opt+bracketleft").combo, KeyCombo.parse("alt+[").combo)
        XCTAssertEqual(KeyCombo.parse("ctrl + tab").combo, KeyCombo.parse("control+tab").combo)
        XCTAssertNotNil(KeyCombo.parse("hyper+t").error)
        XCTAssertNotNil(KeyCombo.parse("cmd+").error)
        XCTAssertNotNil(KeyCombo.parse("cmd+foo").error)
    }

    /// Key presses map to the same combos the config names, shifted symbols included.
    func testEventsMatchParsedCombos() throws {
        func ev(_ chars: String, _ mods: NSEvent.ModifierFlags, _ code: UInt16) throws -> KeyCombo? {
            KeyCombo(event: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                                                           windowNumber: 0, context: nil, characters: chars,
                                                           charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)))
        }
        XCTAssertEqual(try ev("1", .command, 18), KeyCombo.parse("cmd+1").combo)
        XCTAssertEqual(try ev("}", [.command, .shift], 30), KeyCombo.parse("cmd+shift+]").combo)
        XCTAssertEqual(try ev("C", [.command, .shift], 8), KeyCombo.parse("cmd+shift+c").combo)
        XCTAssertEqual(try ev("\t", [.control, .shift], 48), KeyCombo.parse("ctrl+shift+tab").combo)
        XCTAssertEqual(try ev("\u{F703}", [.command, .option, .function, .numericPad], 124), KeyCombo.parse("cmd+alt+right").combo)
    }

    func testMenuEquivalents() throws {
        let t = try XCTUnwrap(KeyCombo.parse("cmd+shift+t").combo?.menuEquivalent)
        XCTAssertEqual(t.key, "t"); XCTAssertEqual(t.modifiers, [.command, .shift])
        let right = try XCTUnwrap(KeyCombo.parse("cmd+alt+right").combo?.menuEquivalent)
        XCTAssertEqual(right.key.unicodeScalars.first.map { Int($0.value) }, NSRightArrowFunctionKey)
        XCTAssertEqual(KeyCombo.parse("ctrl+tab").combo?.menuEquivalent?.key, "\t")
        XCTAssertEqual(KeyCombo.parse("f5").combo?.menuEquivalent?.key.unicodeScalars.first.map { Int($0.value) }, NSF5FunctionKey)
        XCTAssertEqual(KeyCombo.parse("cmd+comma").combo?.menuEquivalent?.key, ",")
        // Every default has one, so every menu item for a default action shows its shortcut.
        for combo in Keybinds.table(from: .defaults).keys { XCTAssertNotNil(combo.menuEquivalent, combo.key) }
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
