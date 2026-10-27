import AppKit
import XCTest
import ArcLitePalette
import PaletteTestSupport

final class PaletteExtractorTests: XCTestCase {
    func testDominantColorIsPlausible() {
        for wp in SyntheticWallpapers.all {
            let p = PaletteExtractor.extract(wp.image, accents: 3)
            let d = OKLab(p.dominant)
            let nearest = wp.plausibleDominants.map { OKLab($0).distance(to: d) }.min()!
            XCTAssertLessThanOrEqual(nearest, wp.dominantTolerance, "\(wp.name): dominant \(hex(p.dominant))")
        }
    }

    func testRequestedAccentCountIsReturned() {
        for wp in SyntheticWallpapers.all {
            for n in 0...4 {
                XCTAssertEqual(PaletteExtractor.extract(wp.image, accents: n).accents.count, n, "\(wp.name) n=\(n)")
            }
        }
        XCTAssertEqual(PaletteExtractor.extract(SyntheticWallpapers.veryDark.image, accents: -2).accents.count, 0)
    }

    func testAccentsAreDistinctFromEachOtherAndTheDominant() {
        for wp in SyntheticWallpapers.all {
            for n in 1...4 {
                let p = PaletteExtractor.extract(wp.image, accents: n)
                let labs = ([p.dominant] + p.accents).map(OKLab.init)
                for i in labs.indices {
                    for j in labs.indices where j > i {
                        XCTAssertGreaterThanOrEqual(labs[i].distance(to: labs[j]), PaletteExtractor.minAccentDistance,
                                                    "\(wp.name) n=\(n): \(i) vs \(j)")
                    }
                }
            }
        }
    }

    func testLuminanceClassification() {
        for wp in SyntheticWallpapers.all {
            let p = PaletteExtractor.extract(wp.image, accents: 3)
            XCTAssertEqual(p.isDark, wp.expectDark, "\(wp.name): luminance \(p.luminance)")
            XCTAssert((0...1).contains(p.luminance))
        }
    }

    /// The dark/light threshold must be where white and black text have equal contrast.
    func testDarkThresholdIsTheContrastCrossover() {
        let t = Palette.darkLuminanceThreshold
        XCTAssertEqual(t, 0.179, accuracy: 0.001)
        XCTAssertEqual(Contrast.ratio(luminance: t, 1), Contrast.ratio(luminance: t, 0), accuracy: 1e-9)
        for l in stride(from: 0.0, through: 1.0, by: 0.01) {
            let whiteWins = Contrast.ratio(luminance: l, 1) > Contrast.ratio(luminance: l, 0)
            XCTAssertEqual(whiteWins, l < t, "luminance \(l)")
        }
    }

    func testSolidImagesGiveExactColorAndLuminance() {
        for c in [0x000000, 0xFFFFFF, 0x336699, 0xC0FFEE].map({ rgb(UInt32($0)) }) {
            let img = SyntheticWallpapers.make { ctx, w, h in ctx.setFillColor(c.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
            let p = PaletteExtractor.extract(img, accents: 2)
            XCTAssertEqual(hex(p.dominant), hex(c))
            XCTAssertEqual(p.luminance, Contrast.luminance(c), accuracy: 0.002)
        }
    }

    func testStripeAccentsComeFromTheImage() {
        let p = PaletteExtractor.extract(SyntheticWallpapers.stripes.image, accents: 4)
        for a in p.accents {
            let nearest = SyntheticWallpapers.stripeColors.map { OKLab($0).distance(to: OKLab(a)) }.min()!
            XCTAssertLessThan(nearest, 0.03, "accent \(hex(a)) is not a stripe color")
        }
    }

    func testMostlyOneColorFindsTheMinorityAccent() {
        let p = PaletteExtractor.extract(SyntheticWallpapers.mostlyOneColor.image, accents: 1)
        XCTAssertLessThan(OKLab(p.accents[0]).distance(to: OKLab(rgb(0xF28C28))), 0.03, hex(p.accents[0]))
    }

    func testExtractionIsFastFor256pxThumbnail() {
        let img = SyntheticWallpapers.noisyPhoto.image
        _ = PaletteExtractor.extract(img, accents: 4)  // warm up lookup tables
        let runs = 20
        let start = Date()
        for _ in 0..<runs { _ = PaletteExtractor.extract(img, accents: 4) }
        let avg = Date().timeIntervalSince(start) / Double(runs)
        // Budget is 50 ms; require a wide margin even in debug builds.
        XCTAssertLessThan(avg, 0.020, "average \(avg * 1000) ms")
        measure { _ = PaletteExtractor.extract(img, accents: 4) }
    }
}
