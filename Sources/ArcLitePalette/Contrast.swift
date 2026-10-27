import AppKit

/// WCAG 2.x relative luminance and contrast helpers.
public enum Contrast {
    /// sRGB channel (0...1) to linear light.
    @inline(__always)
    public static func linear(_ v: CGFloat) -> CGFloat {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    /// Relative luminance of sRGB components, 0...1.
    public static func luminance(r: CGFloat, g: CGFloat, b: CGFloat) -> CGFloat {
        0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// Relative luminance of a color (converted to sRGB). Alpha is ignored.
    public static func luminance(_ c: NSColor) -> CGFloat {
        guard let s = c.usingColorSpace(.sRGB) else { return 0.5 }
        return luminance(r: clamp(s.redComponent), g: clamp(s.greenComponent), b: clamp(s.blueComponent))
    }

    /// WCAG contrast ratio, 1...21.
    public static func ratio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        ratio(luminance: luminance(a), luminance(b))
    }

    public static func ratio(luminance la: CGFloat, _ lb: CGFloat) -> CGFloat {
        (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// The best ratio any color can reach against `bg` (pure black or pure white).
    /// It is at least about 4.58 for every background; 21 needs a pure black or white background.
    public static func maxAchievableRatio(on bg: NSColor) -> CGFloat {
        let l = luminance(bg)
        return max(ratio(luminance: l, 0), ratio(luminance: l, 1))
    }

    /// Luminance where black and white text have equal contrast: sqrt(1.05 * 0.05) - 0.05 ≈ 0.179.
    /// Backgrounds darker than this get light text, brighter ones get dark text.
    public static let blackWhiteCrossover: CGFloat = (1.05 * 0.05).squareRoot() - 0.05

    /// Returns `c` mixed toward black or white just enough to reach `target` contrast against `bg`.
    ///
    /// The direction is whichever reaches the target with the smaller change. When neither
    /// can (the target exceeds `maxAchievableRatio(on:)`), returns pure black or white,
    /// whichever contrasts more. Alpha of `c` is kept.
    public static func ensure(_ c: NSColor, on bg: NSColor, ratio target: CGFloat) -> NSColor {
        guard let s = c.usingColorSpace(.sRGB) else { return c }
        let lbg = luminance(bg)
        let r0 = clamp(s.redComponent), g0 = clamp(s.greenComponent), b0 = clamp(s.blueComponent)
        let alpha = s.alphaComponent
        if ratio(luminance: luminance(r: r0, g: g0, b: b0), lbg) >= target { return s }

        func mix(_ f: CGFloat, _ t: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            (r0 + (t - r0) * f, g0 + (t - g0) * f, b0 + (t - b0) * f)
        }
        func reaches(_ f: CGFloat, _ t: CGFloat) -> Bool {
            let m = mix(f, t)
            return ratio(luminance: luminance(r: m.0, g: m.1, b: m.2), lbg) >= target
        }
        // Minimal mixing fraction toward t (0 = black, 1 = white), or nil if unreachable.
        // Luminance is monotonic in f, so contrast is too once we move away from bg.
        func minFraction(_ t: CGFloat) -> CGFloat? {
            guard reaches(1, t) else { return nil }
            var lo: CGFloat = 0, hi: CGFloat = 1
            for _ in 0..<24 {
                let mid = (lo + hi) / 2
                if reaches(mid, t) { hi = mid } else { lo = mid }
            }
            return hi
        }
        let options = [(CGFloat(0), minFraction(0)), (CGFloat(1), minFraction(1))]
            .compactMap { t, f in f.map { (t, $0) } }
        if let best = options.min(by: { $0.1 < $1.1 }) {
            let m = mix(best.1, best.0)
            return NSColor(srgbRed: m.0, green: m.1, blue: m.2, alpha: alpha)
        }
        let v: CGFloat = ratio(luminance: lbg, 0) >= ratio(luminance: lbg, 1) ? 0 : 1
        return NSColor(srgbRed: v, green: v, blue: v, alpha: alpha)
    }

    @inline(__always)
    static func clamp(_ v: CGFloat) -> CGFloat { min(1, max(0, v)) }
}
