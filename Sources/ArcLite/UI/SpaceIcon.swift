import AppKit

/// Space icons: a name from the icon set, or one letter. Emoji from older configs and from Arc
/// are mapped to the nearest icon, or to the Space's first letter when nothing fits.
enum SpaceIcon {
    /// Icons offered for Spaces, in the order the docs list them.
    static let names = ["house", "briefcase", "flask", "book", "code", "star", "heart", "music",
                        "leaf", "coffee", "camera", "globe", "lock", "dot"]

    private static let fromEmoji: [String: String] = [
        "\u{1F3E0}": "house", "\u{1F3E1}": "house", "\u{1F3D8}": "house",
        "\u{1F4BC}": "briefcase", "\u{1F454}": "briefcase", "\u{1F3E2}": "briefcase",
        "\u{1F52C}": "flask", "\u{1F9EA}": "flask", "\u{2697}": "flask", "\u{1F9EC}": "flask",
        "\u{1F4DA}": "book", "\u{1F4D6}": "book", "\u{1F4D5}": "book", "\u{1F4D8}": "book", "\u{1F4D7}": "book", "\u{1F393}": "book", "\u{270F}": "book", "\u{1F4DD}": "book",
        "\u{1F4BB}": "code", "\u{1F5A5}": "code", "\u{2328}": "code", "\u{1F468}\u{200D}\u{1F4BB}": "code", "\u{1F469}\u{200D}\u{1F4BB}": "code", "\u{1F9D1}\u{200D}\u{1F4BB}": "code", "\u{1F6E0}": "code",
        "⭐": "star", "\u{1F31F}": "star", "\u{2728}": "star",
        "\u{2764}": "heart", "\u{1F496}": "heart", "\u{1F49C}": "heart", "\u{1F499}": "heart", "\u{1F49A}": "heart", "\u{1F9E1}": "heart", "\u{1F49B}": "heart",
        "\u{1F3B5}": "music", "\u{1F3B6}": "music", "\u{1F3A7}": "music", "\u{1F3B8}": "music", "\u{1F3B9}": "music",
        "\u{1F33F}": "leaf", "\u{1F343}": "leaf", "\u{1F331}": "leaf", "\u{1F333}": "leaf", "\u{1F332}": "leaf",
        "\u{2615}": "coffee", "\u{1F375}": "coffee",
        "\u{1F4F7}": "camera", "\u{1F4F8}": "camera", "\u{1F3A8}": "camera", "\u{1F3AC}": "camera",
        "\u{1F30D}": "globe", "\u{1F30E}": "globe", "\u{1F30F}": "globe", "\u{1F310}": "globe", "\u{2708}": "globe",
    ]

    static func isIcon(_ s: String) -> Bool { names.contains(s) }

    /// What a Space shows for the config or Arc value `raw`.
    static func resolve(_ raw: String, name: String) -> String {
        let v = raw.trimmingCharacters(in: .whitespaces)
        if isIcon(v.lowercased()) { return v.lowercased() }
        // Variation selectors (U+FE0F) differ between sources; compare without them.
        let bare = String(v.unicodeScalars.filter { $0.value != 0xFE0F })
        if let mapped = fromEmoji[bare] { return mapped }
        if let c = v.first, !isEmoji(c) { return String(c).uppercased() }
        return String(name.first.map { String($0).uppercased() } ?? "?")
    }

    static func isEmoji(_ c: Character) -> Bool {
        c.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x238C) }
    }

    /// The Space's icon drawn in `color` (not a template, so it keeps its color inside menus and text).
    static func image(for spec: SpaceSpec, size: CGFloat, color: NSColor) -> NSImage {
        let icon = spec.icon
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            if isIcon(icon) {
                Icon.image(icon, size: size).draw(in: rect)
                color.set()
                rect.fill(using: .sourceAtop)
            } else {
                let font = NSFont.systemFont(ofSize: size * 0.8, weight: .semibold)
                let s = NSAttributedString(string: icon, attributes: [.font: font, .foregroundColor: color])
                let b = s.size()
                s.draw(at: NSPoint(x: rect.midX - b.width / 2, y: rect.midY - b.height / 2))
            }
            return true
        }
    }
}
