import AppKit
import XCTest
@testable import ArcLite
import PaletteTestSupport

/// Runs the palette extractor and ThemeResolver on real macOS wallpapers (read only) and the current
/// desktop picture. Opt in with REAL_WALLPAPERS=1; prints `REALROW` lines for docs/theming-tests.md.
final class RealWallpaperTests: XCTestCase {
    static let pictures = "/System/Library/Desktop Pictures/"
    static let samples = [
        "Sonoma.heic", "iMac Blue.heic", "iMac Silver.heic", "Mac Pink.heic", "Mac Yellow.heic", "Radial Sky Blue.heic",
        "The Beach.madesktop", "Big Sur.madesktop", "Catalina Evening.madesktop", "Chroma Red.madesktop", "Pro Black.madesktop",
        "Solid Colors/Black.png", "Solid Colors/Silver.png", "Solid Colors/Yellow.png", "Solid Colors/Teal.png",
        ".wallpapers/Tahoe Day/Tahoe Day.mov",
    ]

    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-real-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        ConfigManager.overridePath = dir.appendingPathComponent("config")
    }

    override func tearDown() {
        ConfigManager.overridePath = nil
        try? FileManager.default.removeItem(at: dir)
    }

    private func load(_ url: URL) -> CGImage? {
        let e = expectation(description: "load")
        var out: CGImage?
        WallpaperWatcher.loadImage(url) { out = $0; e.fulfill() }
        wait(for: [e], timeout: 30)
        return out
    }

    func testRealWallpapers() throws {
        guard ProcessInfo.processInfo.environment["REAL_WALLPAPERS"] == "1" else { throw XCTSkip("REAL_WALLPAPERS not set") }
        var inputs: [(String, URL)] = Self.samples.map { ($0, URL(fileURLWithPath: Self.pictures + $0)) }
        if let screen = NSScreen.main, let current = NSWorkspace.shared.desktopImageURL(for: screen) {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: current.path, isDirectory: &isDir)
            inputs.append(("current wallpaper (\(isDir.boolValue ? "folder" : current.pathExtension))", current))
        }
        var rows: [String] = []
        var loaded = 0
        for (name, url) in inputs {
            guard let img = load(url) else { rows.append("| \(name) | not readable | | | | | | |"); continue }
            loaded += 1
            let p = PaletteExtractor.extract(img, accents: 3)
            var cells: [String] = []
            var mode = ""
            for opacity in ["1.0", "0.6"] {
                var c = Config.defaults
                c.set("theme", "wallpaper"); c.set("window-glass-opacity", opacity)
                let min = c.cgFloat("min-text-contrast")
                let t = ThemeResolver.resolve(config: c, palette: p, spaces: [], systemDark: false)
                mode = t.dark ? "dark" : "light"
                let fg = Contrast.ratio(t.foreground, t.background)
                let sec = Contrast.ratio(t.secondaryForeground, t.background)
                XCTAssertGreaterThanOrEqual(fg, min, "\(name) foreground at opacity \(opacity)")
                XCTAssertGreaterThanOrEqual(sec, min, "\(name) secondary at opacity \(opacity)")
                cells.append(String(format: "%@ %.2f / %.2f", hex(t.background), fg, sec))
            }
            rows.append(String(format: "| %@ | %@ | %@ | %.3f | %@ | %@ | %@ |", name, hex(p.dominant),
                               p.accents.map(hex).joined(separator: " "), p.luminance, mode, cells[0], cells[1]))
        }
        print(rows.map { "REALROW" + $0 }.joined(separator: "\n"))
        XCTAssertGreaterThanOrEqual(loaded, 8)
    }
}
