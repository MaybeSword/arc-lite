// Draws the app icon and writes Resources/AppIcon.icns.
//   swift scripts/make-icon.swift [preview.png]
import AppKit

func squircle(_ r: NSRect) -> NSBezierPath {
    // Apple's macOS icon outline: a 824 pt body with about 185 pt corners.
    NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225)
}

func draw(size px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high

    // macOS icon grid: 824 pt body centered in 1024, with room for the system shadow.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = squircle(body)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 28
    shadow.set()
    NSColor.black.setFill(); shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    // Dawn sky: deep blue at the top, warm at the horizon.
    NSGradient(colors: [NSColor(srgbRed: 0.14, green: 0.19, blue: 0.42, alpha: 1),
                        NSColor(srgbRed: 0.36, green: 0.36, blue: 0.70, alpha: 1),
                        NSColor(srgbRed: 0.93, green: 0.58, blue: 0.52, alpha: 1),
                        NSColor(srgbRed: 0.99, green: 0.80, blue: 0.62, alpha: 1)],
               atLocations: [0, 0.42, 0.82, 1], colorSpace: .sRGB)!.draw(in: body, angle: -90)

    // Glass horizon: the lower part of the icon is frosted, like the sidebar material.
    let horizon: CGFloat = 330
    NSColor.white.withAlphaComponent(0.24).setFill()
    NSRect(x: 100, y: 100, width: 824, height: horizon - 100).fill()
    NSColor.white.withAlphaComponent(0.55).setFill()
    NSRect(x: 100, y: horizon - 3, width: 824, height: 6).fill()

    // The arc: light coming up over the horizon.
    let arc = NSBezierPath()
    arc.appendArc(withCenter: NSPoint(x: 512, y: horizon), radius: 250, startAngle: 180, endAngle: 0, clockwise: true)
    arc.lineWidth = 76
    arc.lineCapStyle = .butt
    NSGraphicsContext.saveGraphicsState()
    let glow = NSShadow()
    glow.shadowColor = NSColor(srgbRed: 1, green: 0.85, blue: 0.7, alpha: 0.9)
    glow.shadowBlurRadius = 60
    glow.set()
    NSColor.white.setStroke()
    arc.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // A soft highlight along the top edge.
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: 100, y: 700, width: 824, height: 224), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    NSColor.black.withAlphaComponent(0.12).setStroke(); shape.lineWidth = 2; shape.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! draw(size: base * scale).representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
    }
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
if CommandLine.arguments.count > 1 {
    try! draw(size: 1024).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
print(p.terminationStatus == 0 ? "wrote Resources/AppIcon.icns" : "iconutil failed")
