import AppKit
import XCTest
@testable import ArcLite
import PaletteTestSupport

final class WallpaperWatcherTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-wp-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func writePNG(_ name: String, color: NSColor, in folder: URL? = nil) -> URL {
        let url = (folder ?? dir).appendingPathComponent(name)
        let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(color.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        try! rep.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    private func load(_ url: URL) -> CGImage? {
        let e = expectation(description: "load")
        var out: CGImage?
        WallpaperWatcher.loadImage(url) { img in
            XCTAssertTrue(Thread.isMainThread)
            out = img; e.fulfill()
        }
        wait(for: [e], timeout: 20)
        return out
    }

    func testMissingFileGivesNoImage() {
        XCTAssertNil(WallpaperWatcher.imageFile(for: dir.appendingPathComponent("nope.jpg")))
        XCTAssertNil(load(dir.appendingPathComponent("nope.jpg")))
    }

    /// Quick Look returns a generic folder icon for a directory; that must not become the palette.
    func testDirectoryUsesFirstImageInside() {
        let folder = dir.appendingPathComponent("rotate")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try! "x".write(to: folder.appendingPathComponent("a-notes.txt"), atomically: true, encoding: .utf8)
        _ = writePNG("c.png", color: rgb(0x00FF00), in: folder)
        let b = writePNG("b10.png", color: rgb(0x0000FF), in: folder)
        _ = writePNG("b9.png", color: rgb(0xFF0000), in: folder)
        // Natural order: b9 before b10.
        XCTAssertEqual(WallpaperWatcher.imageFile(for: folder)?.lastPathComponent, "b9.png")
        try! FileManager.default.removeItem(at: folder.appendingPathComponent("b9.png"))
        XCTAssertEqual(WallpaperWatcher.imageFile(for: folder)?.resolvingSymlinksInPath(), b.resolvingSymlinksInPath())
        let img = load(folder)
        XCTAssertNotNil(img)
        if let img { XCTAssertEqual(hex(PaletteExtractor.extract(img, accents: 1).dominant), "#0000FF") }
    }

    func testEmptyDirectoryGivesNoImage() {
        let folder = dir.appendingPathComponent("empty")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertNil(WallpaperWatcher.imageFile(for: folder))
        XCTAssertNil(load(folder))
    }

    func testUnreadableFileIsNotAnIcon() {
        // Not an image, and Quick Look has no thumbnail for it: only an icon, which must be refused.
        let f = dir.appendingPathComponent("wall.madeup")
        try! Data([0, 1, 2, 3]).write(to: f)
        XCTAssertNil(load(f))
    }

    func testMadesktopUsesThumbnailPath() {
        let thumb = writePNG("thumb.png", color: rgb(0xFF8800))
        let plist: [String: Any] = ["mobileAssetID": "X", "thumbnailPath": thumb.path, "isDynamic": true]
        let f = dir.appendingPathComponent("X.madesktop")
        try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: f)
        XCTAssertEqual(WallpaperWatcher.imageFile(for: f)?.resolvingSymlinksInPath(), thumb.resolvingSymlinksInPath())
        let img = load(f)
        XCTAssertNotNil(img)
        if let img { XCTAssertEqual(hex(PaletteExtractor.extract(img, accents: 1).dominant), "#FF8800") }
        // Thumbnail missing: nothing.
        try! FileManager.default.removeItem(at: thumb)
        XCTAssertNil(load(f))
    }

    /// Aerial wallpapers are videos; Quick Look gives a frame. Skipped if the system has none installed.
    func testAerialVideoThroughQuickLook() throws {
        let roots = ["/System/Library/Desktop Pictures/.wallpapers",
                     NSHomeDirectory() + "/Library/Application Support/com.apple.wallpaper/aerials/videos"]
        let fm = FileManager.default
        let mov = roots.lazy.compactMap { root in
            fm.enumerator(atPath: root)?.lazy.compactMap { $0 as? String }.first { $0.hasSuffix(".mov") }.map { root + "/" + $0 }
        }.first
        guard let mov else { throw XCTSkip("no Aerial video on this Mac") }
        let img = load(URL(fileURLWithPath: mov))
        XCTAssertNotNil(img)
        if let img { XCTAssertGreaterThan(img.width, 32) }
    }

    /// The same file is read once however often check runs (timer, Space changes, screen changes).
    func testRepeatedChecksDoNotReload() {
        let w = WallpaperWatcher()
        let f = writePNG("one.png", color: rgb(0x336699))
        var calls = 0
        let e = expectation(description: "palette")
        w.onPalette = { _ in calls += 1; e.fulfill() }
        for _ in 0..<20 { w.check(url: f) }
        wait(for: [e], timeout: 10)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(calls, 1)
        XCTAssertNotNil(w.palette)

        // A missing file is tried once and then left alone until it changes.
        let missing = dir.appendingPathComponent("gone.jpg")
        for _ in 0..<20 { w.check(url: missing) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(calls, 1)
    }

    /// A wallpaper change while the previous one is still being read: only the newer palette is used.
    func testOlderExtractionDoesNotOverwriteNewer() {
        let a = writePNG("a.png", color: rgb(0xCC2222))
        let b = writePNG("b.png", color: rgb(0x2244CC))
        let ref = WallpaperWatcher()
        let e0 = expectation(description: "reference")
        ref.onPalette = { _ in e0.fulfill() }
        ref.check(url: b)
        wait(for: [e0], timeout: 10)

        let w = WallpaperWatcher()
        var delivered = 0
        let e = expectation(description: "palette")
        w.onPalette = { _ in delivered += 1; e.fulfill() }
        w.check(url: a)
        w.check(url: b)
        wait(for: [e], timeout: 10)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(delivered, 1)
        XCTAssertEqual(String(describing: w.palette), String(describing: ref.palette))
    }

    func testWatcherIsReleasedWithTimerRunning() {
        weak var weakW: WallpaperWatcher?
        autoreleasepool {
            let w = WallpaperWatcher()
            w.configure(interval: 0.05, colors: 3, enabled: true)
            weakW = w
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNil(weakW)
    }
}
