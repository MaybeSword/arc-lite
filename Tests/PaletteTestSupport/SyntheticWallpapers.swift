import AppKit
import ArcLitePalette

/// Deterministic xorshift RNG so tests and the results table are reproducible.
public struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    public init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    public mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
}

public func rgb(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}

public func hex(_ c: NSColor) -> String {
    let s = c.usingColorSpace(.sRGB)!
    func b(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
    return String(format: "#%02X%02X%02X", b(s.redComponent), b(s.greenComponent), b(s.blueComponent))
}

/// A synthetic wallpaper and what a sensible palette for it looks like.
public struct SyntheticWallpaper {
    public let name: String
    public let image: CGImage
    /// The dominant color must be close (OKLab) to one of these.
    public let plausibleDominants: [NSColor]
    /// Allowed OKLab distance from a plausible dominant.
    public let dominantTolerance: Double
    public let expectDark: Bool
}

public enum SyntheticWallpapers {
    public static let size = 256

    public static func make(_ draw: (CGContext, CGFloat, CGFloat) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(ctx, CGFloat(size), CGFloat(size))
        return ctx.makeImage()!
    }

    static func fill(_ ctx: CGContext, _ c: NSColor, _ r: CGRect) {
        ctx.setFillColor(c.cgColor); ctx.fill(r)
    }

    public static var all: [SyntheticWallpaper] {
        [veryDark, veryBright, lowContrastGrey, mostlyOneColor, blackAndWhite, gradient, stripes, noisyPhoto]
    }

    public static var veryDark: SyntheticWallpaper {
        let img = make { ctx, w, h in
            fill(ctx, rgb(0x0B0D12), CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setFillColor(rgb(0x1A1F2B).cgColor)
            ctx.fillEllipse(in: CGRect(x: w * 0.6, y: h * 0.6, width: w * 0.25, height: h * 0.25))
        }
        return SyntheticWallpaper(name: "very dark", image: img, plausibleDominants: [rgb(0x0B0D12)], dominantTolerance: 0.04, expectDark: true)
    }

    public static var veryBright: SyntheticWallpaper {
        let img = make { ctx, w, h in
            fill(ctx, rgb(0xF5F3EE), CGRect(x: 0, y: 0, width: w, height: h))
            fill(ctx, .white, CGRect(x: 0, y: h * 0.7, width: w, height: h * 0.15))
        }
        return SyntheticWallpaper(name: "very bright", image: img, plausibleDominants: [rgb(0xF5F3EE)], dominantTolerance: 0.04, expectDark: false)
    }

    public static var lowContrastGrey: SyntheticWallpaper {
        let img = make { ctx, w, h in
            fill(ctx, rgb(0x7A7A7A), CGRect(x: 0, y: 0, width: w, height: h))
            for i in stride(from: 0, to: Int(w), by: 32) {
                fill(ctx, rgb(0x858585), CGRect(x: CGFloat(i), y: 0, width: 8, height: h))
            }
        }
        // sRGB 0x7A has luminance ~0.195: just above the crossover, so dark text contrasts more.
        return SyntheticWallpaper(name: "low contrast grey", image: img, plausibleDominants: [rgb(0x7A7A7A), rgb(0x858585)],
                                  dominantTolerance: 0.04, expectDark: false)
    }

    public static var mostlyOneColor: SyntheticWallpaper {
        let img = make { ctx, w, h in
            fill(ctx, rgb(0x1E5AA8), CGRect(x: 0, y: 0, width: w, height: h))
            fill(ctx, rgb(0xF28C28), CGRect(x: w * 0.7, y: 0, width: w * 0.3, height: h * 0.3))
        }
        return SyntheticWallpaper(name: "mostly one color", image: img, plausibleDominants: [rgb(0x1E5AA8)], dominantTolerance: 0.04, expectDark: true)
    }

    public static var blackAndWhite: SyntheticWallpaper {
        let img = make { ctx, w, h in
            fill(ctx, .black, CGRect(x: 0, y: 0, width: w, height: h))
            for i in 0..<8 where i % 2 == 0 {
                fill(ctx, .white, CGRect(x: CGFloat(i) * w / 8, y: 0, width: w / 8, height: h))
            }
        }
        // Half the pixels are white: average luminance 0.5, a light UI.
        return SyntheticWallpaper(name: "black and white", image: img, plausibleDominants: [.black, .white], dominantTolerance: 0.04, expectDark: false)
    }

    public static var gradient: SyntheticWallpaper {
        let img = make { ctx, w, h in
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                               colors: [rgb(0x2B5876).cgColor, rgb(0x4E4376).cgColor, rgb(0xFF7E5F).cgColor] as CFArray,
                               locations: [0, 0.5, 1])!
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: w, y: 0), options: [])
            _ = h
        }
        // Any color along the gradient is plausible.
        let path = (0...20).map { i -> NSColor in
            let t = CGFloat(i) / 20
            let a = t < 0.5 ? rgb(0x2B5876) : rgb(0x4E4376), b = t < 0.5 ? rgb(0x4E4376) : rgb(0xFF7E5F)
            return a.blended(withFraction: t < 0.5 ? t * 2 : (t - 0.5) * 2, of: b)!
        }
        return SyntheticWallpaper(name: "gradient", image: img, plausibleDominants: path, dominantTolerance: 0.06, expectDark: true)
    }

    public static let stripeColors: [NSColor] = [0xE53935, 0xFB8C00, 0xFDD835, 0x43A047, 0x1E88E5, 0x8E24AA].map(rgb)

    public static var stripes: SyntheticWallpaper {
        let img = make { ctx, w, h in
            // Unequal widths so there is a clear dominant (the green one).
            let widths: [CGFloat] = [0.12, 0.12, 0.12, 0.34, 0.15, 0.15]
            var x: CGFloat = 0
            for (c, f) in zip(stripeColors, widths) {
                fill(ctx, c, CGRect(x: x, y: 0, width: f * w + 1, height: h)); x += f * w
            }
        }
        return SyntheticWallpaper(name: "multi-color stripes", image: img, plausibleDominants: [stripeColors[3]],
                                  dominantTolerance: 0.04, expectDark: false)
    }

    public static var noisyPhoto: SyntheticWallpaper {
        var rng = SeededRNG(seed: 42)
        let s = size
        var px = [UInt8](repeating: 255, count: s * s * 4)
        let sky = (r: 110.0, g: 160.0, b: 215.0), grass = (r: 70.0, g: 120.0, b: 50.0), sun = (r: 250.0, g: 215.0, b: 120.0)
        for y in 0..<s {
            for x in 0..<s {
                let fy = Double(y) / Double(s)
                var c: (r: Double, g: Double, b: Double)
                let dx = Double(x) - 180, dy = Double(y) - 60
                if dx * dx + dy * dy < 22 * 22 { c = sun }
                else if fy < 0.42 { c = (sky.r + 40 * fy, sky.g + 30 * fy, sky.b + 20 * fy) }  // lighter near the horizon
                else { c = (grass.r - 20 * (fy - 0.42), grass.g - 30 * (fy - 0.42), grass.b) }
                func noise() -> Double { Double(Int(rng.next() % 41) - 20) }
                let i = (y * s + x) * 4
                px[i] = UInt8(max(0, min(255, c.r + noise())))
                px[i + 1] = UInt8(max(0, min(255, c.g + noise())))
                px[i + 2] = UInt8(max(0, min(255, c.b + noise())))
            }
        }
        let data = CFDataCreate(nil, px, px.count)!
        let img = CGImage(width: s, height: s, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: s * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                          provider: CGDataProvider(data: data)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        // Grass covers 58% of the picture.
        return SyntheticWallpaper(name: "noisy photo-like", image: img,
                                  plausibleDominants: [rgb(0x467832), rgb(0x3C6E32), rgb(0x6EA0D7), rgb(0x84ACE0)],
                                  dominantTolerance: 0.07, expectDark: false)
    }
}
