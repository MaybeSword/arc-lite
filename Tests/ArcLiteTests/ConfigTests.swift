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

    func testBatteryFreezeAfterConfiguresPolicy() {
        let (c, d) = load("battery-freeze-after = 3m\n")
        XCTAssertTrue(d.isEmpty)
        XCTAssertEqual(c.duration("battery-freeze-after"), 180)
        let p = TabLifecycle.Policy(config: c)
        XCTAssertEqual(p.batteryFreezeAfter, 180)
        XCTAssertEqual(p.freezeAfter, 15 * 60)
        XCTAssertEqual(p.discardAfter, 30 * 60)
        let (off, _) = load("battery-freeze-after = 0\n")
        XCTAssertEqual(TabLifecycle.Policy(config: off).batteryFreezeAfter, 0)
        let (bad, diags) = load("battery-freeze-after = soon\n")
        XCTAssertEqual(diags.count, 1)
        XCTAssertEqual(TabLifecycle.Policy(config: bad).batteryFreezeAfter, 0)
    }

    func testRepeatableReplaceAndAppend() {
        let (c, _) = load("space = A,#ff0000,\u{1F170}\u{FE0F}\nspace = B,auto,\u{1F171}\u{FE0F}\nkeybind = cmd+j=new-tab\n")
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
        let (c, d) = load("keybind = cmd+j=frobnicate\nspace = ,#zz\nspace = Ok,auto,\u{2705}\n")
        XCTAssertEqual(d.count, 2)
        XCTAssertEqual(c.all("space"), ["Ok,auto,\u{2705}"])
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

    func testBytes() {
        XCTAssertEqual(ConfigValue.bytes("0"), 0)
        XCTAssertEqual(ConfigValue.bytes("512MB"), 512_000_000)
        XCTAssertEqual(ConfigValue.bytes("2 GB"), 2_000_000_000)
        XCTAssertEqual(ConfigValue.bytes("1.5TB"), 1_500_000_000_000)
        // A bare number means MB, not bytes.
        XCTAssertEqual(ConfigValue.bytes("1024"), 1_024_000_000)
        XCTAssertNil(ConfigValue.bytes("-1GB"))
        XCTAssertNil(ConfigValue.bytes("inf"))
        XCTAssertNil(ConfigValue.bytes("nanMB"))
        XCTAssertNil(ConfigValue.bytes("99999999TB"))
        XCTAssertNil(ConfigValue.bytes("1e19GB"))
        XCTAssertNil(ConfigValue.bytes("18446744073709551616"))
    }

    func testMemoryBudgetClampsBelowMinimum() {
        XCTAssertEqual(ConfigValue.memoryBudget("0"), 0)
        XCTAssertEqual(ConfigValue.memoryBudget("1GB"), 1_000_000_000)
        // Below the 512MB floor is clamped up, not rejected.
        XCTAssertEqual(ConfigValue.memoryBudget("100MB"), ConfigValue.minMemoryBudget)
        XCTAssertEqual(ConfigValue.memoryBudget("10"), ConfigValue.minMemoryBudget)
        XCTAssertEqual(ConfigValue.memoryBudget("512MB"), 512_000_000)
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

    private func loadData(_ data: Data) -> (Config, [Diagnostic]) {
        let u = dir.appendingPathComponent("config")
        try! data.write(to: u)
        let parsed = ConfigParser.parse(file: u)
        let (c, d) = Config.build(entries: parsed.entries, previous: .defaults)
        return (c, ConfigParser.report(parsed.diagnostics + d, files: parsed.files))
    }

    func testWindowsLineEndingsAndBOM() {
        let text = "\u{FEFF}sidebar-width = 300\r\ntheme = none\r\nfoo = bar\r\nfont-size = 99\r\n"
        let (c, d) = loadData(Data(text.utf8))
        XCTAssertEqual(c.int("sidebar-width"), 300)
        XCTAssertEqual(c.string("theme"), "none")
        XCTAssertEqual(d.map(\.line), [3, 4], "CRLF must not double line numbers")
        // Old Mac style lone CR.
        let (c2, d2) = loadData(Data("sidebar-width = 310\rfoo = 1\r".utf8))
        XCTAssertEqual(c2.int("sidebar-width"), 310)
        XCTAssertEqual(d2.map(\.line), [2])
    }

    func testInvalidUTF8LineIsReportedOthersKept() {
        var data = Data("sidebar-width = 300\n".utf8)
        data.append(contentsOf: [0xFF, 0xFE, 0x20, 0x41, 0x0A])
        data.append(contentsOf: Data("font-size = 15\n".utf8))
        let (c, d) = loadData(data)
        XCTAssertEqual(c.int("sidebar-width"), 300)
        XCTAssertEqual(c.double("font-size"), 15)
        XCTAssertEqual(d.count, 1)
        XCTAssertEqual(d[0].line, 2)
        XCTAssertTrue(d[0].message.contains("UTF-8"))
    }

    func testHugeFileIsRejectedFast() {
        let line = Data("nonsense-key-here = 1\n".utf8)
        var data = Data(capacity: ConfigParser.maxFileSize + line.count)
        while data.count <= ConfigParser.maxFileSize { data.append(line) }
        let start = Date()
        let (c, d) = loadData(data)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertEqual(c, .defaults)
        XCTAssertEqual(d.count, 1)
        XCTAssertTrue(d[0].message.contains("larger than"))
    }

    func testManyProblemsAreCappedAndFast() {
        let text = String(repeating: "sidebr-wdth = 1\nsidebar-width = 1\n", count: 20_000)
        let start = Date()
        let (_, d) = loadData(Data(text.utf8))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertEqual(d.count, ConfigParser.maxDiagnostics + 1)
        XCTAssertTrue(d.last!.message.contains("39900 more"))
        // Parser and value problems come out in line order.
        XCTAssertEqual(Array(d.prefix(4).map(\.line)), [1, 2, 3, 4])
    }

    func testBadDurationsRejected() {
        for v in ["-5", "-5s", "nan", "inf", "1e400", "-0.5"] {
            XCTAssertNil(ConfigValue.duration(v), v)
            XCTAssertNotNil(OptionKind.duration.validate(v), v)
        }
        XCTAssertEqual(ConfigValue.duration("0.5"), 0.5)
    }

    func testBadLineKeepsEarlierGoodLineOfSameFile() {
        let (c, d) = load("sidebar-width = 300\nsidebar-width = abc\n")
        XCTAssertEqual(c.int("sidebar-width"), 300)
        XCTAssertTrue(d[0].message.contains("keeping 300"))
    }

    func testMissingKeyMessage() {
        let (_, d) = load("= 5\n")
        XCTAssertEqual(d.first?.message, "missing key before =")
    }

    func testLogFileAppliesLiveAndIsRelativeToConfigFolder() {
        XCTAssertFalse(Schema.byKey["log-file"]!.needsRestart, "Log reads log-file on every write")
        let saved = ConfigManager.overridePath
        defer { ConfigManager.overridePath = saved }
        ConfigManager.overridePath = dir.appendingPathComponent("config")
        let (c, _) = load("log-file = logs/a.log\n")
        XCTAssertEqual(c.path("log-file")?.path, dir.appendingPathComponent("logs/a.log").path)
    }

    func testFormerlyHardCodedValuesAreOptions() {
        let (c, d) = load("command-bar-max-results = 12\nzoom-step = 0.25\nzoom-min = 0.5\nzoom-max = 5\n"
                          + "sidebar-auto-hide-trigger-width = 20\nclosed-tab-history = 0\n")
        XCTAssertTrue(d.isEmpty, "\(d)")
        XCTAssertEqual(UIStyle(config: c).commandBarMaxResults, 12)
        XCTAssertEqual(c.double("zoom-step"), 0.25)
        XCTAssertEqual(c.int("closed-tab-history"), 0)
        XCTAssertEqual(UIStyle(config: .defaults).commandBarMaxResults, 8)
        XCTAssertEqual(Config.defaults.double("zoom-max"), 3)
        XCTAssertEqual(Config.defaults.int("sidebar-auto-hide-trigger-width"), 6)
    }

    func testDefaultFileCommentsNeverLookLikeSettings() {
        // Someone uncommenting every "# x = y" line must not get unknown keys from description text.
        for line in Config.defaultFileText().components(separatedBy: "\n") where line.hasPrefix("# ") {
            let body = line.dropFirst(2)
            guard let eq = body.firstIndex(of: "="), !body.hasPrefix("Type:") else { continue }
            let key = body[..<eq].trimmingCharacters(in: .whitespaces)
            if key.contains(" ") || key.contains("\"") { continue }
            XCTAssertNotNil(Schema.byKey[key], "comment line reads like a setting: \(line)")
        }
    }
}
