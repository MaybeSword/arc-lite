import AppKit
// Palette, PaletteExtractor and Contrast live in ArcLitePalette; re-exported so every ArcLite file sees them.
@_exported import ArcLitePalette
import QuickLookThumbnailing
import AVFoundation
import UniformTypeIdentifiers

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
        if let wp { dark = wp.isDark }  // luminance below the WCAG black/white crossover (~0.179)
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
        let accentRaw = pick("accent-color", wallpaper: wp?.accents.first, system: NSColor.controlAccentColor.usingColorSpace(.sRGB)) ?? .systemBlue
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

        let fgWanted = pick("foreground-color", wallpaper: nil, system: dark ? .white : NSColor(white: 0.08, alpha: 1)) ?? .labelColor
        let fg = Contrast.ensure(fgWanted, on: bg, ratio: minContrast)
        // Secondary text (section labels, sleeping tabs, placeholders) is still text: it is faded toward the
        // background but never below min-text-contrast. With a high target it may equal the foreground.
        let secondary = Contrast.ensure(fgWanted.withAlphaComponent(1).blended(withFraction: 0.35, of: bg) ?? fgWanted,
                                        on: bg, ratio: minContrast)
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

/// Watches the desktop picture and extracts a palette from it.
final class WallpaperWatcher {
    private var timer: Timer?
    private var lastKey = ""
    private var colorsWanted = 3
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    var onPalette: ((Palette) -> Void)?
    private(set) var palette: Palette?
    weak var window: NSWindow?

    init() {
        let ws = NSWorkspace.shared.notificationCenter
        observers.append((ws, ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.check() }))
        let nc = NotificationCenter.default
        observers.append((nc, nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.check() }))
        // Posted by System Settings on some macOS versions when the wallpaper changes.
        let dc = DistributedNotificationCenter.default()
        observers.append((dc, dc.addObserver(forName: NSNotification.Name("com.apple.desktop"), object: nil, queue: .main) { [weak self] _ in self?.check() }))
    }

    deinit {
        timer?.invalidate()
        for (center, token) in observers { center.removeObserver(token) }
    }

    func configure(interval: TimeInterval, colors: Int, enabled: Bool) {
        timer?.invalidate(); timer = nil
        let colorsChanged = colors != colorsWanted
        colorsWanted = colors
        guard enabled else { return }
        if interval > 0 {
            // A tiny interval would read the wallpaper file in a busy loop.
            timer = Timer.scheduledTimer(withTimeInterval: max(interval, 1), repeats: true) { [weak self] _ in self?.check() }
        }
        if colorsChanged { lastKey = "" }
        check()
    }

    func check() {
        let screen = window?.screen ?? NSScreen.main
        guard let screen, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
        check(url: url)
    }

    /// Extracts a palette from `url` unless it is the same file (path, modification date, color count) as last time.
    /// A file that cannot be read is logged once and not retried until it changes.
    func check(url: URL) {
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
                    // A newer wallpaper may have started extracting meanwhile; an older result must not win.
                    guard let self, self.lastKey == key else { return }
                    self.palette = p
                    Log.write("wallpaper: palette from \(url.lastPathComponent)")
                    self.onPalette?(p)
                }
            }
        }
    }

    /// The image file to read for a desktop picture URL, or nil if there is none.
    ///
    /// - A directory (the "rotate through a folder" setting reports the folder): its first image by name.
    ///   Which picture is on screen right now is not public, so this is an approximation.
    /// - A `.madesktop` file (a plist naming a downloadable dynamic wallpaper): its `thumbnailPath`.
    /// - A missing file: nil.
    static func imageFile(for url: URL) -> URL? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        if isDir.boolValue {
            // Directory metadata may be unavailable when Launch Services is offline.
            let names = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
            return names.filter { !$0.hasPrefix(".") }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .lazy.map { url.appendingPathComponent($0) }
                .first { file in
                    guard let attrs = try? fm.attributesOfItem(atPath: file.path),
                          attrs[.type] as? FileAttributeType == .typeRegular else { return false }
                    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return false }
                    return CGImageSourceGetCount(source) > 0
                }
        }
        if url.pathExtension.lowercased() == "madesktop" {
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let thumb = plist["thumbnailPath"] as? String, fm.fileExists(atPath: thumb) else { return nil }
            return URL(fileURLWithPath: thumb)
        }
        return url
    }

    /// Loads still images directly; anything else (Aerial videos, other formats) through Quick Look.
    /// Only real thumbnails are used: a Quick Look file-type icon (what a folder, a missing file or an
    /// unknown format produces) says nothing about the desktop and would give a wrong palette.
    /// `completion` runs once, on the main queue.
    static func loadImage(_ url: URL, completion: @escaping (CGImage?) -> Void) {
        guard let file = imageFile(for: url) else { DispatchQueue.main.async { completion(nil) }; return }
        if let src = CGImageSourceCreateWithURL(file as CFURL, nil),
           let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                               kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary) {
            DispatchQueue.main.async { completion(img) }; return
        }
        let req = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 256, height: 256), scale: 1, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in
            let img = rep?.type == .thumbnail ? rep?.cgImage : nil
            if img == nil, ["mov", "m4v", "mp4"].contains(file.pathExtension.lowercased()) {
                Task {
                    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
                    generator.maximumSize = CGSize(width: 256, height: 256)
                    generator.appliesPreferredTrackTransform = true
                    let frame = try? await generator.image(at: .zero).image
                    let image = frame ?? softwareThumbnail(file)
                    await MainActor.run { completion(image) }
                }
            } else {
                DispatchQueue.main.async { completion(img) }
            }
        }
    }

    /// Optional software decoder for Macs where Quick Look and AVFoundation cannot
    /// decode the system Aerial codec. Never run a tool selected by a web page or PATH.
    private static func softwareThumbnail(_ file: URL) -> CGImage? {
        guard let path = ProcessInfo.processInfo.environment["ARCLITE_FFMPEG"],
              path.hasPrefix("/"), file.isFileURL,
              file.resolvingSymlinksInPath().path.hasPrefix("/System/Library/Desktop Pictures/") else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = ["-nostdin", "-loglevel", "error", "-protocol_whitelist", "file",
                          "-i", file.path, "-frames:v", "1", "-vf", "scale=256:256:force_original_aspect_ratio=decrease",
                          "-f", "image2pipe", "-vcodec", "png", "pipe:1"]
        let output = Pipe()
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) { if task.isRunning { task.terminate() } }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0, let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}
