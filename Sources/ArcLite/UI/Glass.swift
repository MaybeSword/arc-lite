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

/// Frosted background: an NSVisualEffectView with a color tint on top.
final class GlassView: NSView {
    let effect = NSVisualEffectView()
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
        effect.material = Glass.material(config.string("window-glass-material"))
        effect.blendingMode = config.string("window-glass-blending") == "withinWindow" ? .withinWindow : .behindWindow
        effect.alphaValue = config.cgFloat("window-glass-opacity")
        tint.layer?.backgroundColor = theme.tint?.withAlphaComponent(theme.tintOpacity).cgColor
        spaceTint.layer?.backgroundColor = spaceColor?.withAlphaComponent(config.cgFloat("space-tint-opacity")).cgColor
    }
}

/// The small non-blocking notice at the bottom of the window.
final class NoticeView: NSVisualEffectView {
    private let label = NSTextField(labelWithString: "")
    private var hideWork: DispatchWorkItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingMiddle
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        alphaValue = 0
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { hide() }

    func show(_ text: String, duration: TimeInterval) {
        label.stringValue = text
        label.toolTip = text
        isHidden = false
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; animator().alphaValue = 1 }
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(duration, 1), execute: w)
    }

    var preferredWidth: CGFloat { min(label.intrinsicContentSize.width + 26, 640) }

    func hide() {
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; animator().alphaValue = 0 }) { [weak self] in self?.isHidden = true }
    }
}
