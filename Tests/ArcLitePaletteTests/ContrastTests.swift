import AppKit
import XCTest
import ArcLitePalette
import PaletteTestSupport

final class ContrastTests: XCTestCase {
    func testKnownRatios() {
        XCTAssertEqual(Contrast.ratio(.black, .white), 21, accuracy: 0.001)
        XCTAssertEqual(Contrast.ratio(rgb(0x777777), .white), 4.48, accuracy: 0.01)
        XCTAssertEqual(Contrast.ratio(rgb(0x336699), rgb(0x336699)), 1, accuracy: 1e-9)
    }

    /// Property: for any background, color and target 1...21, the result reaches the target
    /// whenever any color can (black or white), and otherwise is the best extreme.
    func testEnsureAlwaysReachesReachableTargets() {
        var rng = SeededRNG(seed: 7)
        func r() -> CGFloat { CGFloat.random(in: 0...1, using: &rng) }
        for i in 0..<20_000 {
            let bg = NSColor(srgbRed: r(), green: r(), blue: r(), alpha: 1)
            let fg = NSColor(srgbRed: r(), green: r(), blue: r(), alpha: 1)
            // Mix in integer ratios and the edges.
            let target: CGFloat = i % 10 == 0 ? [1, 3, 4.5, 7, 21][i / 10 % 5] : 1 + r() * 20
            let out = Contrast.ensure(fg, on: bg, ratio: target)
            let got = Contrast.ratio(out, bg)
            let best = Contrast.maxAchievableRatio(on: bg)
            if target <= best {
                XCTAssertGreaterThanOrEqual(got, target, "bg \(hex(bg)) fg \(hex(fg)) target \(target)")
            } else {
                XCTAssertEqual(got, best, accuracy: 1e-9, "unreachable target should give the best extreme")
            }
            if Contrast.ratio(fg, bg) >= target { XCTAssertEqual(hex(out), hex(fg), "already fine: unchanged") }
        }
    }

    /// Every background allows at least ~4.58:1, so WCAG AA (4.5) is always reachable.
    func testAAIsReachableOnEveryBackground() {
        var worst: CGFloat = 21
        for v in 0...255 {
            let g = CGFloat(v) / 255
            worst = min(worst, Contrast.maxAchievableRatio(on: NSColor(srgbRed: g, green: g, blue: g, alpha: 1)))
        }
        XCTAssertGreaterThan(worst, 4.5)
        XCTAssertLessThan(worst, 4.62)  // 8-bit greys; the exact minimum is ~4.583
    }

    func testRatio21OnlyWithPureBlackOrWhite() {
        XCTAssertEqual(Contrast.ratio(Contrast.ensure(rgb(0x808080), on: .black, ratio: 21), .black), 21, accuracy: 1e-9)
        XCTAssertEqual(Contrast.ratio(Contrast.ensure(rgb(0x808080), on: .white, ratio: 21), .white), 21, accuracy: 1e-9)
        let near = rgb(0x050505)
        XCTAssertLessThan(Contrast.maxAchievableRatio(on: near), 21)
        XCTAssertEqual(hex(Contrast.ensure(rgb(0x808080), on: near, ratio: 21)), "#FFFFFF")
    }

    /// Regression: the old code chose white whenever bg luminance <= 0.5, which cannot reach 4.5
    /// on a background of luminance 0.3 (white gives only 3:1 there, black gives 7:1).
    func testMidLuminanceBackgroundPicksTheDirectionThatWorks() {
        let bg = rgb(0x959595)  // luminance ~0.30
        let out = Contrast.ensure(rgb(0xB0B0B0), on: bg, ratio: 4.5)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(out, bg), 4.5)
        XCTAssertLessThan(Contrast.luminance(out), Contrast.luminance(bg))
    }

    func testEnsureChangesTheColorAsLittleAsPossibleAndKeepsAlpha() {
        let bg = rgb(0x202020)
        let out = Contrast.ensure(NSColor(srgbRed: 0.2, green: 0.3, blue: 0.9, alpha: 0.6), on: bg, ratio: 4.5)
        XCTAssertEqual(Contrast.ratio(out, bg), 4.5, accuracy: 0.01)
        XCTAssertEqual(out.alphaComponent, 0.6, accuracy: 1e-6)
        XCTAssertGreaterThan(out.blueComponent, out.redComponent, "hue is kept")
    }
}
