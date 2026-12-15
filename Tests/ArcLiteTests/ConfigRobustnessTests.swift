import XCTest
@testable import ArcLite

/// Regression tests for config problems found in the daily-driver audit.
final class ConfigRobustnessTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-robust-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        ConfigManager.overridePath = nil
        try? FileManager.default.removeItem(at: dir)
    }

    @discardableResult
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

    // C1: these used to trap in the out-of-range message (Int(inf), Int(1e100)).
    func testExtremeNumbersAreRejectedNotFatal() {
        let doubles = Schema.options.filter { if case .double = $0.kind { return true }; return false }
        XCTAssertFalse(doubles.isEmpty)
        for opt in doubles {
            for v in ["inf", "-inf", "infinity", "nan", "1e100", "-1e100", "1e308", "9223372036854775808"] {
                let (c, d) = load("\(opt.key) = \(v)\n")
                XCTAssertEqual(c.values[opt.key], opt.defaults, "\(opt.key) = \(v)")
                XCTAssertEqual(d.count, 1, "\(opt.key) = \(v)")
            }
        }
        XCTAssertEqual(fmt(1e100), "1e+100")
        XCTAssertEqual(fmt(.infinity), "inf")
        XCTAssertEqual(fmt(14), "14")
    }

    // C2: a Settings edit on a file with a bad UTF-8 byte must leave the file byte-for-byte alone.
    func testSettingsEditRefusesFileThatIsNotUTF8() throws {
        var bytes = Data("font-size = 15\nspace = Work,auto,briefcase\n# caf".utf8)
        bytes.append(0xE9)  // Latin-1 é: not valid UTF-8
        bytes.append(contentsOf: Array("\nsidebar-width = 300\n".utf8))
        let f = dir.appendingPathComponent("config")
        try bytes.write(to: f)
        XCTAssertThrowsError(try ConfigManager.write("content-blocking", "false", to: f))
        XCTAssertEqual(try Data(contentsOf: f), bytes)
    }

    func testSettingsEditCreatesMissingFileAndEditsValidOne() throws {
        let f = dir.appendingPathComponent("config")
        try ConfigManager.write("content-blocking", "false", to: f)
        XCTAssertEqual(try String(contentsOf: f, encoding: .utf8), "content-blocking = false\n")
        try ConfigManager.write("font-size", "15", to: f)
        let parsed = ConfigParser.parse(file: f)
        XCTAssertEqual(parsed.entries.map(\.key), ["content-blocking", "font-size"])
    }

    // H4: once loaded, a config that disappears or can't be read keeps the running settings.
    func testReloadKeepsLastGoodConfigWhenFileIsUnreadable() throws {
        let f = write("config", "space = Lab,auto,flask\nsidebar-width = 333\n")
        ConfigManager.overridePath = f
        let m = ConfigManager()
        m.reload()
        XCTAssertEqual(m.config.int("sidebar-width"), 333)
        XCTAssertEqual(m.config.all("space"), ["Lab,auto,flask"])

        try FileManager.default.removeItem(at: f)
        m.reload()
        XCTAssertEqual(m.config.int("sidebar-width"), 333)
        XCTAssertEqual(m.config.all("space"), ["Lab,auto,flask"])

        // Too big to read counts as unreadable, too.
        try Data(count: ConfigParser.maxFileSize + 1).write(to: f)
        XCTAssertEqual(ConfigParser.parse(file: f).root, .unreadable)
        m.reload()
        XCTAssertEqual(m.config.int("sidebar-width"), 333)

        write("config", "sidebar-width = 280\n")
        m.reload()
        XCTAssertEqual(m.config.int("sidebar-width"), 280)
    }

    func testRootStatus() {
        XCTAssertEqual(ConfigParser.parse(file: dir.appendingPathComponent("nope")).root, .missing)
        XCTAssertEqual(ConfigParser.parse(file: write("config", "")).root, .ok)
    }

    // M1: a typo in one Space keeps that Space as it was; all-invalid keeps the previous list.
    func testInvalidSpaceKeepsItsPreviousDefinition() {
        let (good, _) = load("space = Personal,auto,house\nspace = Work,auto,briefcase\n")
        let (c, d) = load("space = Personal,auto,house\nspace = Work,not-a-color,briefcase\n", previous: good)
        XCTAssertEqual(c.all("space"), ["Personal,auto,house", "Work,auto,briefcase"])
        XCTAssertEqual(d.count, 1)
        XCTAssertTrue(d[0].message.contains("keeping Work,auto,briefcase"))
    }

    func testAllInvalidRepeatableKeepsPreviousList() {
        let (good, _) = load("space = Lab,auto,flask\nspace = Home,auto,house\n")
        let (c, d) = load("space = ,#zz\n", previous: good)
        XCTAssertEqual(c.all("space"), ["Lab,auto,flask", "Home,auto,house"])
        XCTAssertTrue(d.contains { $0.message.contains("no valid lines") })
        // An explicit clear still clears.
        let (cleared, _) = load("space = clear\n", previous: good)
        XCTAssertEqual(cleared.all("space"), [])
    }

    // M4: unbind then rebind of the same key ends bound, even when the rebind is a default line.
    func testUnbindThenRebindDefault() {
        let (c, _) = load("keybind = cmd+t=unbind\nkeybind = cmd+t=new-tab\n")
        XCTAssertEqual(Keybinds.table(from: c)[KeyCombo.parse("cmd+t").combo!], "new-tab")
        XCTAssertEqual(c.all("keybind").filter { $0 == "cmd+t=new-tab" }.count, 1)
        let (u, _) = load("keybind = cmd+t=new-tab\nkeybind = cmd+t=unbind\n")
        XCTAssertNil(Keybinds.table(from: u)[KeyCombo.parse("cmd+t").combo!])
    }

    // M5: includes are bounded in depth and count.
    func testDeepIncludeChainIsCutOff() {
        for i in 0..<40 { write("inc\(i)", "config-file = inc\(i + 1)\n") }
        write("inc40", "font-size = 15\n")
        let (c, d) = load("config-file = inc0\n")
        XCTAssertEqual(c.double("font-size"), Double(Schema.byKey["font-size"]!.defaults[0]))
        XCTAssertEqual(d.filter { $0.message.contains("nested includes") }.count, 1)
    }

    func testBranchingIncludesDoNotExplode() {
        // Each file includes the next one twice: 2^20 loads without a budget.
        for i in 0..<20 { write("b\(i)", "config-file = b\(i + 1)\nconfig-file = b\(i + 1)\n") }
        write("b20", "font-size = 15\n")
        let start = Date()
        let parsed = ConfigParser.parse(file: write("config", "config-file = b0\n"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertLessThanOrEqual(parsed.files.count, ConfigParser.maxIncludedFiles)
    }

    func testIncludesWithinLimitsStillWork() {
        for i in 0..<5 { write("ok\(i)", "config-file = ok\(i + 1)\n") }
        write("ok5", "font-size = 15\n")
        let (c, d) = load("config-file = ok0\n")
        XCTAssertEqual(c.double("font-size"), 15)
        XCTAssertTrue(d.isEmpty)
    }
}
