import AppKit

/// The app's icon set: Resources/Icons, drawn on a 16-unit grid with a 1.5 stroke.
/// Images are vector template images, so they tint with the theme and stay sharp at any scale.
enum Icon {
    private static var cache: [String: NSImage] = [:]

    static func image(_ name: String, size: CGFloat = 16, label: String? = nil) -> NSImage {
        let base: NSImage
        if let c = cache[name] {
            base = c
        } else {
            let svg = IconData.svg[name] ?? IconData.svg["dot"]!
            base = NSImage(data: Data(svg.utf8)) ?? NSImage()
            cache[name] = base
        }
        let img = base.copy() as! NSImage
        img.size = NSSize(width: size, height: size)
        img.isTemplate = true
        img.accessibilityDescription = label
        return img
    }
}
