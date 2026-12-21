import AppKit

enum Glass {
    static func material(_ name: String) -> NSVisualEffectView.Material {
        switch name {
        case "hudWindow": return .hudWindow
        case "underWindowBackground": return .underWindowBackground
        case "windowBackground": return .windowBackground
        case "contentBackground": return .contentBackground
        case "headerView": return .headerView
        case "menu": return .menu
        case "popover": return .popover
        case "titlebar": return .titlebar
        case "sheet": return .sheet
        case "fullScreenUI": return .fullScreenUI
        case "toolTip": return .toolTip
        case "selection": return .selection
        default: return .sidebar
        }
    }

    // CGSSetWindowBackgroundBlurRadius is private CoreGraphics API (also used by iTerm2 and others).
    // Looked up at runtime so a missing symbol only disables extra blur.
    private typealias MainConn = @convention(c) () -> UInt32
    private typealias SetBlur = @convention(c) (UInt32, UInt32, Int32) -> Int32
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let mainConn = dlsym(rtldDefault, "CGSMainConnectionID").map { unsafeBitCast($0, to: MainConn.self) }
    private static let setBlur = dlsym(rtldDefault, "CGSSetWindowBackgroundBlurRadius").map { unsafeBitCast($0, to: SetBlur.self) }

    static func setWindowBlur(_ window: NSWindow, radius: Int) {
        guard let mainConn, let setBlur, window.windowNumber > 0 else { return }
        _ = setBlur(mainConn(), UInt32(window.windowNumber), Int32(radius))
    }
}

/// Frosted window background: Liquid Glass on macOS 26 (window-glass-style = liquid), otherwise
/// an NSVisualEffectView. A color tint (wallpaper or window-tint-color) and the Space color sit on top.
final class GlassView: NSView {
    let effect = NSVisualEffectView()
    private var liquidView: NSView?
    let tint = NSView()
    let spaceTint = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        effect.state = .active
        effect.blendingMode = .behindWindow
        for v in [effect, tint, spaceTint] {
            v.frame = bounds
            v.autoresizingMask = [.width, .height]
            v.wantsLayer = true
            addSubview(v)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(config: Config, theme: ResolvedTheme, spaceColor: NSColor?) {
        let style = UIStyle(config: config)
        effect.material = style.material
        effect.blendingMode = style.blending
        effect.alphaValue = style.glassOpacity
        // Liquid Glass reads as a window background only when it samples the desktop; the classic
        // material is kept underneath so the window never goes fully clear.
        if #available(macOS 26, *), style.liquid, style.blending == .behindWindow {
            let g = (liquidView as? NSGlassEffectView) ?? {
                let g = NSGlassEffectView(frame: bounds)
                g.autoresizingMask = [.width, .height]
                addSubview(g, positioned: .above, relativeTo: effect)
                liquidView = g
                return g
            }()
            g.style = .regular
            g.cornerRadius = 0
            g.tintColor = nil
            g.alphaValue = style.glassOpacity
            g.isHidden = false
        } else {
            liquidView?.isHidden = true
        }
        tint.layer?.backgroundColor = theme.tint?.withAlphaComponent(theme.tintOpacity).cgColor
        spaceTint.layer?.backgroundColor = spaceColor?.withAlphaComponent(config.cgFloat("space-tint-opacity")).cgColor
    }
}

/// A floating glass shape for controls (button groups, address field, command bar, notices).
/// Liquid Glass on macOS 26 when enabled, an NSVisualEffectView otherwise, or a flat fill.
/// Put children in `content`.
final class GlassSurface: NSView {
    private enum Kind { case liquid, effect, flat }
    let content = NSView()
    private var backing: NSView?
    private var kind: Kind?

    init() {
        super.init(frame: .zero)
        content.autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `fill` replaces the glass with a flat color (classic controls, address-bar-style = plain).
    func configure(style: UIStyle, radius: CGFloat, material: NSVisualEffectView.Material, tint: NSColor? = nil, fill: NSColor? = nil, interactive: Bool = false) {
        let want: Kind = fill != nil ? .flat : style.liquid ? .liquid : .effect
        if want != kind || backing == nil {
            // NSGlassEffectView owns its contentView with constraints. Detach it fully, or after a live
            // switch to classic glass (or address-bar-style = plain) the content keeps a stale frame
            // and the buttons or address text disappear.
            if #available(macOS 26, *), let g = backing as? NSGlassEffectView { g.contentView = nil }
            backing?.removeFromSuperview()
            content.removeFromSuperview()
            content.translatesAutoresizingMaskIntoConstraints = true
            content.autoresizingMask = [.width, .height]
            kind = want
            let v: NSView
            if #available(macOS 26, *), want == .liquid {
                let g = NSGlassEffectView(frame: bounds)
                g.contentView = content
                v = g
            } else {
                v = want == .effect ? NSVisualEffectView(frame: bounds) : NSView(frame: bounds)
                v.wantsLayer = true
                content.frame = v.bounds
                v.addSubview(content)
            }
            v.autoresizingMask = [.width, .height]
            addSubview(v)
            backing = v
        }
        if #available(macOS 26, *), let g = backing as? NSGlassEffectView {
            g.cornerRadius = radius
            g.tintColor = tint
            g.style = .regular
            if #available(macOS 27, *), g.responds(to: NSSelectorFromString("setEffectIsInteractive:")) { g.setValue(interactive, forKey: "effectIsInteractive") }
            return
        }
        guard let v = backing else { return }
        v.layer?.cornerRadius = radius
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        v.layer?.backgroundColor = (fill ?? tint)?.cgColor
        if let e = v as? NSVisualEffectView {
            e.material = material
            e.state = .active
            e.blendingMode = .withinWindow
        }
    }
}

/// Small non-blocking notice: a glass capsule near the bottom of the window, like a system HUD.
final class NoticeView: NSView {
    private let surface = GlassSurface()
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let button = NSButton(title: "Open anyway", target: nil, action: nil)
    private var onOpen: (() -> Void)?
    private var hideWork: DispatchWorkItem?
    private var style = UIStyle.current

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
        label.lineBreakMode = .byTruncatingMiddle
        label.textColor = .labelColor
        icon.image = Icon.image("info")
        icon.contentTintColor = .secondaryLabelColor
        button.target = self
        button.action = #selector(openAnyway)
        button.controlSize = .small
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView(views: [label, button])
        row.spacing = 10
        row.alignment = .centerY
        for v in [icon, row] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; surface.content.addSubview(v) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: surface.content.leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: surface.content.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            row.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: surface.content.trailingAnchor, constant: -16),
            row.centerYAnchor.constraint(equalTo: surface.content.centerYAnchor),
        ])
        shadow = NSShadow()
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        alphaValue = 0
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { hide() }

    var preferredHeight: CGFloat { (style.font.pointSize * 2.8).rounded() }

    @objc private func openAnyway() {
        guard let action = onOpen else { return }
        hide()
        action()
    }

    func show(_ text: String, duration: TimeInterval, onOpen: (() -> Void)? = nil) {
        self.onOpen = onOpen
        button.isHidden = onOpen == nil
        style = UIStyle.current
        label.font = .systemFont(ofSize: style.font.pointSize, weight: .medium)
        surface.configure(style: style, radius: preferredHeight / 2, material: .hudWindow)
        label.stringValue = text
        label.toolTip = text
        // Config problems ("file:12: message") and failures get a warning icon.
        let lower = text.lowercased()
        let warn = lower.contains("error") || lower.contains("fail") || lower.contains("unknown")
            || text.range(of: #":\d+: "#, options: .regularExpression) != nil
        icon.image = Icon.image(warn ? "warning" : "info")
        icon.contentTintColor = warn ? .systemOrange : .secondaryLabelColor
        let wasHidden = isHidden
        isHidden = false
        if wasHidden && style.moves {
            layer?.transform = CATransform3DMakeTranslation(0, -8, 0)
        }
        style.animate { [self] in
            animator().alphaValue = 1
            layer?.transform = CATransform3DIdentity
        }
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(duration, 1), execute: w)
    }

    var preferredWidth: CGFloat {
        let extra = button.isHidden ? 0 : button.intrinsicContentSize.width + 10
        return (label.attributedStringValue.size().width + 14 + 16 + 8 + 16 + 6 + extra).rounded(.up)
    }

    func hide() {
        onOpen = nil
        hideWork?.cancel()
        hideWork = nil
        style.animate({ [self] in animator().alphaValue = 0 }) { [weak self] in
            if self?.hideWork == nil { self?.isHidden = true }
        }
    }
}
