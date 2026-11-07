import XCTest
@testable import ArcLite

final class ConfigEditorTests: XCTestCase {
    func testReplacesLastLiveLine() {
        let text = "a = 1\ntab-discard-timeout = 10m\n# note\ntab-discard-timeout = 20m\n"
        XCTAssertEqual(ConfigEditor.set("tab-discard-timeout", to: "30m", in: text),
                       "a = 1\ntab-discard-timeout = 10m\n# note\ntab-discard-timeout = 30m\n")
    }

    func testInsertsUnderCommentedDefault() {
        let text = "# Tabs\n# tab-discard-timeout = 60m\n# tab-archive-timeout = 12h\n"
        XCTAssertEqual(ConfigEditor.set("tab-discard-timeout", to: "15m", in: text),
                       "# Tabs\n# tab-discard-timeout = 60m\ntab-discard-timeout = 15m\n# tab-archive-timeout = 12h\n")
    }

    func testAppendsWhenMissing() {
        XCTAssertEqual(ConfigEditor.set("x", to: "1", in: "a = 2\n"), "a = 2\nx = 1\n")
        XCTAssertEqual(ConfigEditor.set("x", to: "1", in: "a = 2"), "a = 2\nx = 1\n")
        XCTAssertEqual(ConfigEditor.set("x", to: "1", in: ""), "x = 1\n")
    }

    func testDoesNotMatchLongerKeys() {
        let text = "tab-discard-timeout-extra = 1\n"
        XCTAssertEqual(ConfigEditor.set("tab-discard-timeout", to: "5m", in: text), text + "tab-discard-timeout = 5m\n")
    }

    func testResultParses() {
        let text = Config.defaultFileText()
        let edited = ConfigEditor.set("tab-discard-timeout", to: "15m", in: text)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appendingPathComponent("config")
        try? edited.write(to: f, atomically: true, encoding: .utf8)
        let parsed = ConfigParser.parse(file: f)
        let (cfg, diags) = Config.build(entries: parsed.entries, previous: .defaults)
        XCTAssertTrue(diags.isEmpty, "\(diags)")
        XCTAssertEqual(cfg.duration("tab-discard-timeout"), 15 * 60)
        try? FileManager.default.removeItem(at: dir)
    }
}
