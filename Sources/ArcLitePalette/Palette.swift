import AppKit

/// Colors taken from an image (the desktop picture).
public struct Palette: Equatable {
    /// The most common color region.
    public var dominant: NSColor
    /// Distinct, saturated colors besides the dominant one, most prominent first.
    public var accents: [NSColor]
    /// Average relative luminance of the image, 0...1.
    public var luminance: CGFloat

    public init(dominant: NSColor, accents: [NSColor], luminance: CGFloat) {
        self.dominant = dominant
        self.accents = accents
        self.luminance = luminance
    }

    /// Below this average luminance the image counts as dark. It is the WCAG black/white
    /// crossover (≈0.179): on darker backgrounds white text has more contrast than black.
    public static let darkLuminanceThreshold: CGFloat = Contrast.blackWhiteCrossover

    /// Whether a UI drawn over this image should be dark (light text).
    public var isDark: Bool { luminance < Self.darkLuminanceThreshold }
}

/// A small perceptual color space (Björn Ottosson's OKLab) used for distinctness checks.
public struct OKLab: Equatable {
    public var l: Double, a: Double, b: Double

    public init(l: Double, a: Double, b: Double) { self.l = l; self.a = a; self.b = b }

    /// From sRGB components 0...1.
    public init(r: Double, g: Double, b: Double) {
        let lr = Double(Contrast.linear(CGFloat(r))), lg = Double(Contrast.linear(CGFloat(g))), lb = Double(Contrast.linear(CGFloat(b)))
        let L = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let M = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let S = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        self.l = 0.2104542553 * L + 0.7936177850 * M - 0.0040720468 * S
        self.a = 1.9779984951 * L - 2.4285922050 * M + 0.4505937099 * S
        self.b = 0.0259040371 * L + 0.7827717662 * M - 0.8086757660 * S
    }

    public init(_ c: NSColor) {
        let s = c.usingColorSpace(.sRGB) ?? c
        self.init(r: Double(s.redComponent), g: Double(s.greenComponent), b: Double(s.blueComponent))
    }

    public func distance(to o: OKLab) -> Double {
        let dl = l - o.l, da = a - o.a, db = b - o.b
        return (dl * dl + da * da + db * db).squareRoot()
    }
}

public enum PaletteExtractor {
    /// Accents closer than this (OKLab distance) to each other or the dominant color count as the same color.
    /// About 4× the just-noticeable difference.
    public static let minAccentDistance = 0.08

    /// Downsamples to 48×48 and buckets colors (4 bits per channel). The dominant color is the
    /// bucket with the most pixels in its 3×3×3 neighbourhood (so noise does not split a region
    /// into many small buckets). Accents are the most populous, most saturated other buckets
    /// that are perceptually distinct; missing ones are derived by rotating the hue.
    /// Always returns exactly `max(0, n)` accents.
    public static func extract(_ image: CGImage, accents n: Int) -> Palette {
        let n = max(0, n)
        let w = 48, h = 48
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }

        // Per-bucket population and color sums, plus average luminance via a lookup table.
        var count = [Int](repeating: 0, count: 4096)
        var sum = [(Int, Int, Int)](repeating: (0, 0, 0), count: 4096)
        var lumSum: Double = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
            let k = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4)
            count[k] += 1
            sum[k].0 += r; sum[k].1 += g; sum[k].2 += b
            lumSum += lumR[r] + lumG[g] + lumB[b]
        }
        let occupied = (0..<4096).filter { count[$0] > 0 }

        func color(_ s: (Int, Int, Int), _ n: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(s.0) / CGFloat(n * 255), green: CGFloat(s.1) / CGFloat(n * 255),
                     blue: CGFloat(s.2) / CGFloat(n * 255), alpha: 1)
        }

        // Dominant: mode of the bucket histogram smoothed over each bucket's neighbours.
        var bestKey = -1, bestScore = -1
        for k in occupied {
            let r = k >> 8, g = (k >> 4) & 15, b = k & 15
            var score = 0
            for dr in -1...1 where (0...15).contains(r + dr) {
                for dg in -1...1 where (0...15).contains(g + dg) {
                    for db in -1...1 where (0...15).contains(b + db) {
                        score += count[(r + dr) << 8 | (g + dg) << 4 | (b + db)]
                    }
                }
            }
            if score > bestScore || (score == bestScore && count[k] > count[bestKey]) { bestScore = score; bestKey = k }
        }
        var dominant = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        if bestKey >= 0 {
            let r = bestKey >> 8, g = (bestKey >> 4) & 15, b = bestKey & 15
            var s = (0, 0, 0), c = 0
            for dr in -1...1 where (0...15).contains(r + dr) {
                for dg in -1...1 where (0...15).contains(g + dg) {
                    for db in -1...1 where (0...15).contains(b + db) {
                        let k = (r + dr) << 8 | (g + dg) << 4 | (b + db)
                        s.0 += sum[k].0; s.1 += sum[k].1; s.2 += sum[k].2; c += count[k]
                    }
                }
            }
            dominant = color(s, c)
        }

        // Accent candidates: population weighted by saturation and brightness, skipping near-grey and near-black.
        let candidates = occupied.map { k -> (NSColor, Double) in
            let c = color(sum[k], count[k])
            let s = c.saturationComponent, v = c.brightnessComponent
            guard s > 0.18 && v > 0.22 else { return (c, -1) }
            return (c, Double(count[k]) * Double(0.3 + s) * Double(0.5 + v))
        }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }

        var taken = [OKLab(dominant)]
        var picked: [NSColor] = []
        func distinct(_ lab: OKLab) -> Bool { taken.allSatisfy { $0.distance(to: lab) >= minAccentDistance } }
        for (c, _) in candidates where picked.count < n {
            let lab = OKLab(c)
            if distinct(lab) { picked.append(c); taken.append(lab) }
        }

        // Not enough distinct colors (e.g. a monochrome wallpaper): derive them by rotating the hue
        // of the strongest accent (or the dominant color), skipping any that collide with existing ones.
        let seed = picked.first ?? dominant
        let (h0, s0, v0) = (seed.hueComponent, max(seed.saturationComponent, 0.45), max(seed.brightnessComponent, 0.6))
        var step = 1
        while picked.count < n {
            let hue = (h0 + 0.12 * CGFloat(step)).truncatingRemainder(dividingBy: 1)
            // After a full turn, vary brightness so we never loop forever.
            let v = step > 8 ? max(0.35, v0 - 0.15 * CGFloat(step / 8)) : v0
            let c = NSColor(hue: hue, saturation: s0, brightness: v, alpha: 1).usingColorSpace(.sRGB)!
            let lab = OKLab(c)
            if distinct(lab) || step > 40 { picked.append(c); taken.append(lab) }
            step += 1
        }
        return Palette(dominant: dominant, accents: picked, luminance: CGFloat(lumSum / Double(w * h)))
    }

    // Luminance contribution of each 8-bit channel value.
    private static let lumR: [Double] = (0..<256).map { 0.2126 * Double(Contrast.linear(CGFloat($0) / 255)) }
    private static let lumG: [Double] = (0..<256).map { 0.7152 * Double(Contrast.linear(CGFloat($0) / 255)) }
    private static let lumB: [Double] = (0..<256).map { 0.0722 * Double(Contrast.linear(CGFloat($0) / 255)) }
}
