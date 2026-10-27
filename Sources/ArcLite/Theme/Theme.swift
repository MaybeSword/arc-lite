import AppKit
import QuickLookThumbnailing

struct Palette: Equatable {
    var dominant: NSColor
    var accents: [NSColor]
    /// Average relative luminance of the image, 0...1.
    var luminance: CGFloat
}

/// The colors the UI draws with, after applying every priority rule (see docs/config.md).
struct ResolvedTheme {
    var dark: Bool
    var accent: NSColor
    var foreground: NSColor
    var secondaryForeground: NSColor
    var tint: NSColor?
    var tintOpacity: CGFloat
    /// Space colors after `auto` resolution and contrast fixing, by Space index.
    var spaceColors: [NSColor]
    /// The approximate sidebar background used for contrast checks.
    var background: NSColor

    func spaceColor(_ i: Int) -> NSColor { spaceColors.isEmpty ? accent : spaceColors[i % spaceColors.count] }
}

enum ThemeResolver {
    /// Theme files use the same `key = value` syntax; only color/mode keys are read.
    static func themeFile(named name: String) -> [String: String] {
        let url = ConfigManager.configDirectory.appendingPathComponent("themes").appendingPathComponent(name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            Log.write("theme: \(url.path) not found; using system colors")
            return [:]
        }
        var out: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            out[l[..<eq].trimmingCharacters(in: .whitespaces)] = l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    static func resolve(config: Config, palette: Palette?, spaces: [SpaceSpec], systemDark: Bool) -> ResolvedTheme {
        let themeName = config.string("theme")
        let file = (themeName == "wallpaper" || themeName == "none" || themeName.isEmpty) ? [:] : themeFile(named: themeName)
        let wp = themeName == "wallpaper" ? palette : nil

        // Light/dark: forced > theme file > wallpaper > system.
        var dark = systemDark
        if let wp { dark = wp.luminance < 0.18 }  // relative luminance of mid grey is ~0.21
        if let m = file["wallpaper-theme-mode"], m == "light" || m == "dark" { dark = m == "dark" }
        switch config.string("wallpaper-theme-mode") {
        case "light": dark = false
        case "dark": dark = true
        default: break
        }

        // Each color: config key > theme file > wallpaper > system.
        func pick(_ key: String, wallpaper: NSColor?, system: NSColor?) -> NSColor? {
            config.color(key) ?? file[key].flatMap(ConfigValue.color) ?? wallpaper ?? system
        }
        let accentRaw = pick("accent-color", wallpaper: wp?.accents.first, system: NSColor.controlAccentColor.usingColorSpace(.sRGB))!
        let tint = pick("window-tint-color", wallpaper: wp?.dominant, system: nil)
        let tintOpacity = config.cgFloat("window-tint-opacity")

        // Approximate what the sidebar looks like: material base color with the tint laid over it.
        let base = dark ? NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1) : NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1)
        // Below full glass opacity the desktop shows through; assume it looks like the wallpaper's dominant color.
        let seeThrough = 1 - config.cgFloat("window-glass-opacity")
        let behind = palette?.dominant ?? (dark ? NSColor(white: 0.1, alpha: 1) : NSColor(white: 0.85, alpha: 1))
        let glassBase = base.blended(withFraction: seeThrough, of: behind) ?? base
        let bg = tint.map { glassBase.blended(withFraction: tintOpacity, of: $0) ?? glassBase } ?? glassBase
        let minContrast = config.cgFloat("min-text-contrast")

        let fgWanted = pick("foreground-color", wallpaper: nil, system: dark ? .white : NSColor(white: 0.08, alpha: 1))!
        let fg = Contrast.ensure(fgWanted, on: bg, ratio: minContrast)
        let secondary = Contrast.ensure(fgWanted.withAlphaComponent(1).blended(withFraction: 0.35, of: bg) ?? fgWanted,
                                        on: bg, ratio: max(3, minContrast * 0.7))
        let accent = Contrast.ensure(accentRaw, on: bg, ratio: min(minContrast, 3))

        let accents = (wp?.accents ?? []) + [accentRaw]
        let spaceColors = spaces.enumerated().map { i, s -> NSColor in
            let c = s.color ?? (i == 0 ? accentRaw : accents[(i) % accents.count])
            return Contrast.ensure(c, on: bg, ratio: min(minContrast, 3))
        }
        return ResolvedTheme(dark: dark, accent: accent, foreground: fg, secondaryForeground: secondary,
                             tint: tint, tintOpacity: tintOpacity, spaceColors: spaceColors, background: bg)
    }
}

enum Contrast {
    static func luminance(_ c: NSColor) -> CGFloat {
        guard let s = c.usingColorSpace(.sRGB) else { return 0.5 }
        func ch(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * ch(s.redComponent) + 0.7152 * ch(s.greenComponent) + 0.0722 * ch(s.blueComponent)
    }

    static func ratio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Moves `c` toward white or black until it reaches `target` contrast against `bg`.
    static func ensure(_ c: NSColor, on bg: NSColor, ratio target: CGFloat) -> NSColor {
        guard let c = c.usingColorSpace(.sRGB) else { return c }
        if ratio(c, bg) >= target { return c }
        let toward: NSColor = luminance(bg) > 0.5 ? .black : .white
        var f: CGFloat = 0.05
        while f <= 1 {
            if let m = c.blended(withFraction: f, of: toward), ratio(m, bg) >= target { return m }
            f += 0.05
        }
        return toward
    }
}

/// Watches the desktop picture and extracts a palette from it.
final class WallpaperWatcher {
    private var timer: Timer?
    private var lastKey = ""
    private var colorsWanted = 3
    var onPalette: ((Palette) -> Void)?
    private(set) var palette: Palette?
    weak var window: NSWindow?

    init() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.check() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.check() }
        // Posted by System Settings on some macOS versions when the wallpaper changes.
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.desktop"), object: nil, queue: .main) { [weak self] _ in self?.check() }
    }

    func configure(interval: TimeInterval, colors: Int, enabled: Bool) {
        timer?.invalidate(); timer = nil
        let colorsChanged = colors != colorsWanted
        colorsWanted = colors
        guard enabled else { return }
        if interval > 0 {
            timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.check() }
        }
        if colorsChanged { lastKey = "" }
        check()
    }

    func check() {
        let screen = window?.screen ?? NSScreen.main
        guard let screen, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
        let mod = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(mod)|\(colorsWanted)"
        guard key != lastKey else { return }
        lastKey = key
        let n = colorsWanted
        Self.loadImage(url) { [weak self] cg in
            guard let cg else { Log.write("wallpaper: could not read \(url.path)"); return }
            DispatchQueue.global(qos: .utility).async {
                let p = PaletteExtractor.extract(cg, accents: n)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.palette = p
                    Log.write("wallpaper: palette from \(url.lastPathComponent)")
                    self.onPalette?(p)
                }
            }
        }
    }

    /// Loads still images directly; anything else (HEIC dynamic, Aerial videos, bundles) through Quick Look.
    private static func loadImage(_ url: URL, completion: @escaping (CGImage?) -> Void) {
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                               kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary) {
            completion(img); return
        }
        let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 256, height: 256), scale: 1, representationTypes: .all)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in
            DispatchQueue.main.async { completion(rep?.cgImage) }
        }
    }
}

enum PaletteExtractor {
    /// Downsamples to 48×48, buckets colors (4 bits per channel), then picks the dominant
    /// bucket and the most distinct, most saturated other buckets as accents.
    static func extract(_ image: CGImage, accents n: Int) -> Palette {
        let w = 48, h = 48
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        struct Bucket { var r = 0.0, g = 0.0, b = 0.0, n = 0 }
        var buckets: [Int: Bucket] = [:]
        var lumSum: CGFloat = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
            let k = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4)
            var bk = buckets[k] ?? Bucket()
            bk.r += Double(r); bk.g += Double(g); bk.b += Double(b); bk.n += 1
            buckets[k] = bk
            lumSum += Contrast.luminance(NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1))
        }
        let colors = buckets.values.map { b -> (NSColor, Int) in
            (NSColor(srgbRed: b.r / Double(b.n) / 255, green: b.g / Double(b.n) / 255, blue: b.b / Double(b.n) / 255, alpha: 1), b.n)
        }.sorted { $0.1 > $1.1 }
        let dominant = colors.first?.0 ?? .gray

        func hsb(_ c: NSColor) -> (CGFloat, CGFloat, CGFloat) { (c.hueComponent, c.saturationComponent, c.brightnessComponent) }
        func hueDist(_ a: CGFloat, _ b: CGFloat) -> CGFloat { let d = abs(a - b); return min(d, 1 - d) }

        // Score: population weighted by saturation, skip near-grey and near-black.
        let candidates = colors.filter { let (_, s, v) = hsb($0.0); return s > 0.18 && v > 0.22 }
            .map { c -> (NSColor, Double) in let (_, s, v) = hsb(c.0); return (c.0, Double(c.1) * Double(0.3 + s) * Double(0.5 + v)) }
            .sorted { $0.1 > $1.1 }
        var picked: [NSColor] = []
        for (c, _) in candidates where picked.count < n {
            let tooClose = (picked + [dominant]).contains { p in
                hueDist(p.hueComponent, c.hueComponent) < 0.06 && abs(p.brightnessComponent - c.brightnessComponent) < 0.2
            }
            if !tooClose { picked.append(c) }
        }
        // Not enough distinct colors (e.g. a monochrome wallpaper): derive them by rotating the hue.
        var rot: CGFloat = 0.12
        let seed = picked.first ?? dominant
        while picked.count < n {
            let (hh, s, v) = hsb(seed)
            picked.append(NSColor(hue: (hh + rot).truncatingRemainder(dividingBy: 1), saturation: max(s, 0.45), brightness: max(v, 0.6), alpha: 1)
                .usingColorSpace(.sRGB)!)
            rot += 0.12
        }
        return Palette(dominant: dominant, accents: picked, luminance: lumSum / CGFloat(w * h))
    }
}
