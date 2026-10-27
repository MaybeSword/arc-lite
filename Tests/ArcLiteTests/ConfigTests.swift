import XCTest
@testable import ArcLite

final class ConfigTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func write(_ name: String, _ text: String) -> URL {
        let u = dir.appendingPathComponent(name)
        try! text.write(to: u, atomically: true, encoding: .utf8)
        return u
    }

    private func load(_ text: String, previous: Config = .defaults) -> (Config, [Diagnostic]) {
        let parsed = ConfigParser.parse(file: write("config", text))
        let (c, d) = Config.build(entries: parsed.entries, previous: previous)
        return (c, parsed.diagnostics + d)
    }

    func testMissingAndEmptyFileGiveDefaults() {
        let parsed = ConfigParser.parse(file: dir.appendingPathComponent("nope"))
        XCTAssertTrue(parsed.diagnostics.isEmpty)
        XCTAssertEqual(Config.build(entries: parsed.entries, previous: .defaults).0, .defaults)
        let (c, d) = load("")
        XCTAssertEqual(c, .defaults)
        XCTAssertTrue(d.isEmpty)
    }

    func testCommentsBlankLinesAndQuotes() {
        let (c, d) = load("# comment\n\n   \nsidebar-width = 300\nfont-family = \"SF Pro\"\n")
        XCTAssertTrue(d.isEmpty)
        XCTAssertEqual(c.int("sidebar-width"), 300)
        XCTAssertEqual(c.string("font-family"), "SF Pro")
    }

    func testUnknownKeyReportsLineAndSuggestion() {
        let (_, d) = load("sidebar-width = 300\nsidbar-position = right\n")
        XCTAssertEqual(d.count, 1)
        XCTAssertEqual(d[0].line, 2)
        XCTAssertTrue(d[0].message.contains("sidebar-position"))
    }

    func testBadValueKeepsLastGoodValue() {
        let (good, _) = load("sidebar-width = 320\n")
        let (c, d) = load("sidebar-width = 9999\n", previous: good)
        XCTAssertEqual(c.int("sidebar-width"), 320)
        XCTAssertEqual(d.count, 1)
        XCTAssertTrue(d[0].message.contains("keeping 320"))
    }

    func testEmptyValueResetsToDefault() {
        let (c, _) = load("sidebar-width = 300\nsidebar-width =\n")
        XCTAssertEqual(c.int("sidebar-width"), 260)
    }

    func testRepeatableReplaceAndAppend() {
        let (c, _) = load("space = A,#ff0000,🅰️\nspace = B,auto,🅱️\nkeybind = cmd+j=new-tab\n")
        XCTAssertEqual(c.all("space").count, 2)
        XCTAssertEqual(c.all("keybind").count, Schema.byKey["keybind"]!.defaults.count + 1)
        let (cleared, _) = load("keybind = clear\nkeybind = cmd+j=new-tab\n")
        XCTAssertEqual(cleared.all("keybind"), ["cmd+j=new-tab"])
    }

    func testKeybindTableUnbind() {
        let (c, _) = load("keybind = cmd+t=unbind\nkeybind = cmd+shift+comma=open-config\n")
        let t = Keybinds.table(from: c)
        XCTAssertNil(t[KeyCombo.parse("cmd+t").combo!])
        XCTAssertEqual(t[KeyCombo.parse("cmd+shift+comma").combo!], "open-config")
    }

    func testInvalidRepeatableEntryDroppedOthersKept() {
        let (c, d) = load("keybind = cmd+j=frobnicate\nspace = ,#zz\nspace = Ok,auto,✅\n")
        XCTAssertEqual(d.count, 2)
        XCTAssertEqual(c.all("space"), ["Ok,auto,✅"])
    }

    func testIncludesRelativeOptionalAndCycles() {
        _ = write("extra", "font-size = 15\nconfig-file = config\n")
        let (c, d) = load("config-file = extra\nconfig-file = ?missing\nconfig-file = gone\n")
        XCTAssertEqual(c.double("font-size"), 15)
        XCTAssertEqual(d.filter { $0.message.contains("includes itself") }.count, 1)
        XCTAssertEqual(d.filter { $0.message.contains("could not be read") }.count, 1)
    }

    func testDurationsAndColors() {
        XCTAssertEqual(ConfigValue.duration("15m"), 900)
        XCTAssertEqual(ConfigValue.duration("1h30m"), 5400)
        XCTAssertEqual(ConfigValue.duration("0"), 0)
        XCTAssertNil(ConfigValue.duration("10x"))
        XCTAssertNotNil(ConfigValue.rgba("#abc"))
        XCTAssertNotNil(ConfigValue.rgba("#aabbccdd"))
        XCTAssertNil(ConfigValue.rgba("red"))
    }

    func testEveryDefaultIsValid() {
        for def in Schema.options {
            for v in def.defaults { XCTAssertNil(def.kind.validate(v), "\(def.key) default \(v)") }
        }
    }

    func testDefaultFileListsEveryOptionAndParsesClean() {
        let text = Config.defaultFileText()
        for def in Schema.options { XCTAssertTrue(text.contains("# \(def.key) ="), def.key) }
        // Uncommenting every line must give a valid config equal to the defaults.
        let uncommented = text.components(separatedBy: "\n").map { l -> String in
            let s = l.hasPrefix("# ") ? String(l.dropFirst(2)) : l
            return Schema.options.contains { s.hasPrefix($0.key + " =") } ? s : ""
        }.joined(separator: "\n")
        let (c, d) = load(uncommented)
        XCTAssertTrue(d.isEmpty, "\(d)")
        XCTAssertEqual(c, .defaults)
    }

    func testDocsCoverEveryOption() {
        let md = Config.markdownDocs()
        for def in Schema.options { XCTAssertTrue(md.contains("`\(def.key)`"), def.key) }
    }

    func testGarbageNeverCrashes() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let bytes = (0..<Int.random(in: 0...4000, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            let u = dir.appendingPathComponent("fuzz")
            try! Data(bytes).write(to: u)
            let p = ConfigParser.parse(file: u)
            _ = Config.build(entries: p.entries, previous: .defaults)
        }
        _ = load(String(repeating: "a", count: 1_000_000) + " = " + String(repeating: "=", count: 100_000))
        _ = load("keybind = " + String(repeating: "+", count: 10_000))
    }
}
