import AppKit

/// Every look and behavior value the UI uses, read from the config in one place.
///
/// Options set the main values. Small metrics (corner radii, paddings) are derived from those
/// options with the ratios macOS 26 uses for sidebars, toolbars and HUDs, so they scale with
/// `sidebar-row-height` and `font-size` instead of being fixed numbers.
struct UIStyle {
    enum TabStyle: String { case card, list }
    enum AddressStyle: String { case capsule, rounded, plain }

    /// Liquid Glass requested and available (macOS 26+).
    let liquid: Bool
    let material: NSVisualEffectView.Material
    let blending: NSVisualEffectView.BlendingMode
    let glassOpacity: CGFloat
    let unifiedTitlebar: Bool
    let tabStyle: TabStyle
    let addressStyle: AddressStyle
    let fullURL: Bool
    let animation: TimeInterval
    let rowHeight: CGFloat
    let font: NSFont
    let favicons: Bool
    let commandBarWidth: CGFloat
    let commandBarMaxResults: Int
    let pageRadius: CGFloat
    let pageInset: CGFloat

    init(config c: Config) {
        var liquid = false
        if #available(macOS 26, *) { liquid = c.string("window-glass-style") != "classic" }
        self.liquid = liquid
        material = Glass.material(c.string("window-glass-material"))
        blending = c.string("window-glass-blending") == "withinWindow" ? .withinWindow : .behindWindow
        glassOpacity = c.cgFloat("window-glass-opacity")
        unifiedTitlebar = c.string("window-titlebar") != "compact"
        tabStyle = TabStyle(rawValue: c.string("sidebar-tab-style")) ?? .card
        addressStyle = AddressStyle(rawValue: c.string("address-bar-style")) ?? .capsule
        fullURL = c.bool("address-bar-full-url")
        animation = c.double("animation-duration")
        rowHeight = CGFloat(c.int("sidebar-row-height"))
        let size = c.cgFloat("font-size")
        let fam = c.string("font-family")
        font = (fam.isEmpty ? nil : NSFont(name: fam, size: size)) ?? .systemFont(ofSize: size)
        favicons = c.bool("sidebar-show-favicons")
        commandBarWidth = CGFloat(c.int("command-bar-width"))
        commandBarMaxResults = c.int("command-bar-max-results")
        pageRadius = c.cgFloat("page-corner-radius")
        pageInset = c.cgFloat("page-inset")
    }

    static var current: UIStyle { UIStyle(config: ConfigManager.shared.config) }

    // MARK: derived metrics

    /// Sidebar rows: macOS 26 source lists round selections at roughly a third of the row height.
    var rowRadius: CGFloat { (rowHeight * (liquid ? 0.34 : 0.24)).rounded() }
    /// Toolbar controls (back, forward, address field) are a little taller than a row.
    var controlHeight: CGFloat { (rowHeight + 2).rounded() }
    var addressRadius: CGFloat {
        switch addressStyle {
        case .capsule: return controlHeight / 2
        case .rounded: return rowRadius
        case .plain: return 0
        }
    }
    /// Horizontal padding inside the sidebar; Finder and Safari align items on a 10 pt grid.
    var sidebarPadding: CGFloat { (rowHeight / 3).rounded() }
    var iconSize: CGFloat { (font.pointSize + 3).rounded() }
    var secondaryFont: NSFont { .systemFont(ofSize: max(font.pointSize - 2, 9), weight: .semibold) }
    var spaceTitleFont: NSFont { .systemFont(ofSize: font.pointSize + 2, weight: .bold) }
    /// HUDs and the command bar use the large radius macOS 26 gives floating panels.
    var panelRadius: CGFloat { liquid ? 26 * font.pointSize / 13 : 14 * font.pointSize / 13 }

    /// Runs `changes` animated with the configured duration (instantly when it is 0).
    /// False when "Reduce motion" is on in System Settings. Things then fade in place instead of sliding.
    var moves: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func animate(_ changes: @escaping () -> Void, completion: (() -> Void)? = nil) {
        guard animation > 0 else { changes(); completion?(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = animation
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ctx.allowsImplicitAnimation = true
            changes()
        }, completionHandler: completion)
    }
}

extension NSColor {
    /// Text color that reads well on top of this color (white or near black).
    var contrastingLabel: NSColor {
        Contrast.luminance(self) > 0.45 ? NSColor(white: 0.08, alpha: 1) : .white
    }
}
