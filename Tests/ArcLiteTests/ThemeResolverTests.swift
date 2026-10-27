import AppKit
import XCTest
@testable import ArcLite
import PaletteTestSupport

final class ThemeResolverTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-theme-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("themes"), withIntermediateDirectories: true)
        ConfigManager.overridePath = dir.appendingPathComponent("config")
    }

    override func tearDown() {
        ConfigManager.overridePath = nil
        try? FileManager.default.removeItem(at: dir)
    }

    private func config(_ pairs: [String: String]) -> Config {
        var c = Config.defaults
        for (k, v) in pairs { c.set(k, v) }
        return c
    }

    private func writeTheme(_ name: String, _ text: String) {
        try! text.write(to: dir.appendingPathComponent("themes").appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    /// A palette whose colors are easy to tell apart from config/theme-file colors.
    private let palette = Palette(dominant: rgb(0x204060), accents: [rgb(0xE07A20), rgb(0x30A050), rgb(0x9050C0)], luminance: 0.05)

    private func same(_ a: NSColor?, _ b: NSColor, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { return XCTFail("nil color", file: file, line: line) }
        XCTAssertEqual(hex(a), hex(b), file: file, line: line)
    }

    /// The accent before contrast fixing is what Space 0 uses (with contrast fixing at the same ratio).
    private func rawAccentCheck(_ t: ResolvedTheme, expected: NSColor, cfg: Config, file: StaticString = #filePath, line: UInt = #line) {
        let ratio = min(cfg.cgFloat("min-text-contrast"), 3)
        same(t.accent, Contrast.ensure(expected, on: t.background, ratio: ratio), file: file, line: line)
    }

    // MARK: accent-color

    func testAccentPriority() {
        writeTheme("t", "accent-color = #112233\n")
        // Wallpaper only.
        var c = config(["theme": "wallpaper"])
        rawAccentCheck(ThemeResolver.resolve(config: c, palette: palette, spaces: [], systemDark: false), expected: palette.accents[0], cfg: c)
        // Theme file beats wallpaper (the wallpaper palette is not used with a theme file).
        c = config(["theme": "t"])
        rawAccentCheck(ThemeResolver.resolve(config: c, palette: palette, spaces: [], systemDark: false), expected: rgb(0x112233), cfg: c)
        // Config key beats both.
        c = config(["theme": "t", "accent-color": "#AA0055"])
        rawAccentCheck(ThemeResolver.resolve(config: c, palette: palette, spaces: [], systemDark: false), expected: rgb(0xAA0055), cfg: c)
        c = config(["theme": "wallpaper", "accent-color": "#AA0055"])
        rawAccentCheck(ThemeResolver.resolve(config: c, palette: palette, spaces: [], systemDark: false), expected: rgb(0xAA0055), cfg: c)
        // Nothing: system accent.
        c = config(["theme": "none"])
        rawAccentCheck(ThemeResolver.resolve(config: c, palette: palette, spaces: [], systemDark: false),
                       expected: NSColor.controlAccentColor.usingColorSpace(.sRGB)!, cfg: c)
        // Wallpaper theme but no palette yet: system accent.
        c = config(["theme": "wallpaper"])
        rawAccentCheck(ThemeResolver.resolve(config: c, palette: nil, spaces: [], systemDark: false),
                       expected: NSColor.controlAccentColor.usingColorSpace(.sRGB)!, cfg: c)
    }

    // MARK: window-tint-color

    func testTintPriority() {
        writeTheme("t", "window-tint-color = #445566\n")
        same(ThemeResolver.resolve(config: config(["theme": "wallpaper"]), palette: palette, spaces: [], systemDark: false).tint, palette.dominant)
        same(ThemeResolver.resolve(config: config(["theme": "t"]), palette: palette, spaces: [], systemDark: false).tint, rgb(0x445566))
        same(ThemeResolver.resolve(config: config(["theme": "t", "window-tint-color": "#778899"]), palette: palette, spaces: [], systemDark: false).tint, rgb(0x778899))
        XCTAssertNil(ThemeResolver.resolve(config: config(["theme": "none"]), palette: palette, spaces: [], systemDark: false).tint)
    }

    // MARK: foreground-color

    func testForegroundPriorityWithContrastStillEnforced() {
        writeTheme("t", "foreground-color = #F0E0D0\nwallpaper-theme-mode = dark\n")
        var t = ThemeResolver.resolve(config: config(["theme": "t"]), palette: nil, spaces: [], systemDark: false)
        same(t.foreground, Contrast.ensure(rgb(0xF0E0D0), on: t.background, ratio: 4.5))
        t = ThemeResolver.resolve(config: config(["theme": "t", "foreground-color": "#FFFF00"]), palette: nil, spaces: [], systemDark: false)
        same(t.foreground, Contrast.ensure(rgb(0xFFFF00), on: t.background, ratio: 4.5))
        // A config foreground with poor contrast is still fixed.
        t = ThemeResolver.resolve(config: config(["theme": "none", "foreground-color": "#E8E8E8", "wallpaper-theme-mode": "light"]),
                                  palette: nil, spaces: [], systemDark: false)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(t.foreground, t.background), 4.5)
        // System default: white on dark, near-black on light.
        t = ThemeResolver.resolve(config: config(["theme": "none"]), palette: nil, spaces: [], systemDark: true)
        same(t.foreground, .white)
    }

    // MARK: light/dark mode

    func testModePriority() {
        let darkWP = palette
        var lightWP = palette; lightWP.luminance = 0.6
        func dark(_ c: [String: String], _ p: Palette?, system: Bool) -> Bool {
            ThemeResolver.resolve(config: config(c), palette: p, spaces: [], systemDark: system).dark
        }
        XCTAssertTrue(dark(["theme": "wallpaper"], darkWP, system: false))
        XCTAssertFalse(dark(["theme": "wallpaper"], lightWP, system: true))
        XCTAssertTrue(dark(["theme": "wallpaper"], nil, system: true))
        XCTAssertFalse(dark(["theme": "none"], darkWP, system: false), "theme none ignores the wallpaper")
        writeTheme("lightfile", "wallpaper-theme-mode = light\n")
        XCTAssertFalse(dark(["theme": "lightfile"], darkWP, system: true))
        XCTAssertTrue(dark(["theme": "lightfile", "wallpaper-theme-mode": "dark"], darkWP, system: false))
        XCTAssertFalse(dark(["theme": "wallpaper", "wallpaper-theme-mode": "light"], darkWP, system: true))
    }

    // MARK: Space colors

    func testSpaceColorBeatsEverything() {
        writeTheme("t", "accent-color = #112233\n")
        let spaces = [SpaceSpec(name: "A", colorHex: "#00C0C0", emoji: "a"), SpaceSpec(name: "B", colorHex: nil, emoji: "b"),
                      SpaceSpec(name: "C", colorHex: nil, emoji: "c")]
        for cfg in [config(["theme": "wallpaper", "accent-color": "#AA0055"]), config(["theme": "t"])] {
            let t = ThemeResolver.resolve(config: cfg, palette: palette, spaces: spaces, systemDark: false)
            same(t.spaceColor(0), Contrast.ensure(rgb(0x00C0C0), on: t.background, ratio: 3))
        }
        // auto Spaces take wallpaper accents in order.
        let t = ThemeResolver.resolve(config: config(["theme": "wallpaper"]), palette: palette, spaces: spaces, systemDark: false)
        same(t.spaceColor(1), Contrast.ensure(palette.accents[1], on: t.background, ratio: 3))
        same(t.spaceColor(2), Contrast.ensure(palette.accents[2], on: t.background, ratio: 3))
    }

    // MARK: contrast

    /// Text reaches min-text-contrast for random wallpapers, tints, glass opacities and targets.
    func testTextAlwaysReachesMinTextContrast() {
        var rng = SeededRNG(seed: 99)
        func r() -> CGFloat { CGFloat.random(in: 0...1, using: &rng) }
        func color() -> NSColor { NSColor(srgbRed: r(), green: r(), blue: r(), alpha: 1) }
        for i in 0..<2000 {
            let p = Palette(dominant: color(), accents: [color(), color()], luminance: r())
            let target = i % 4 == 0 ? 4.5 : 1 + r() * 20
            var pairs = ["theme": "wallpaper", "min-text-contrast": "\(target)",
                         "window-tint-opacity": "\(r())", "window-glass-opacity": "\(r())"]
            if i % 3 == 0 { pairs["foreground-color"] = hex(color()) }
            if i % 5 == 0 { pairs["window-tint-color"] = hex(color()) }
            if i % 7 == 0 { pairs["wallpaper-theme-mode"] = ["light", "dark"][i % 2] }
            let t = ThemeResolver.resolve(config: config(pairs), palette: p, spaces: [], systemDark: i % 2 == 0)
            let best = Contrast.maxAchievableRatio(on: t.background)
            let want = min(CGFloat(target), best)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(t.foreground, t.background), want - 1e-9, "case \(i)")
            XCTAssertGreaterThanOrEqual(Contrast.ratio(t.secondaryForeground, t.background), want - 1e-9, "secondary, case \(i)")
            XCTAssertGreaterThanOrEqual(Contrast.ratio(t.accent, t.background), min(want, 3) - 1e-9, "case \(i)")
        }
    }

    /// Prints the per-image results used in docs/theming-tests.md, and checks AA text on each.
    func testSyntheticWallpaperResults() {
        let cfg = config(["theme": "wallpaper"])
        var rows: [String] = []
        for wp in SyntheticWallpapers.all {
            let p = PaletteExtractor.extract(wp.image, accents: 3)
            let t = ThemeResolver.resolve(config: cfg, palette: p, spaces: [], systemDark: false)
            let ratio = Contrast.ratio(t.foreground, t.background)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, wp.name)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(t.secondaryForeground, t.background), 4.5, "secondary " + wp.name)
            XCTAssertEqual(t.dark, wp.expectDark, wp.name)
            rows.append(String(format: "| %@ | %@ | %@ | %.3f | %@ | %@ | %@ | %.2f |", wp.name, hex(p.dominant),
                               p.accents.map(hex).joined(separator: " "), p.luminance, t.dark ? "dark" : "light",
                               hex(t.background), hex(t.foreground), ratio))
        }
        print(rows.map { "THEMEROW" + $0 }.joined(separator: "\n"))
    }
}
