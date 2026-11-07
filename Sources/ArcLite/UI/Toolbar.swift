import AppKit

/// A borderless icon button with a rounded hover highlight, like macOS 26 toolbar items.
final class ToolbarButton: NSButton {
    private var hovering = false { didSet { updateHighlight() } }
    private var pressed = false { didSet { updateHighlight() } }
    var highlightColor: NSColor = .labelColor
    var style = UIStyle.current

    var icon: String { didSet { updateImage() } }

    init(icon: String, label: String, target: AnyObject?, action: Selector) {
        self.icon = icon
        super.init(frame: .zero)
        image = Icon.image(icon, label: label)
        toolTip = label
        self.target = target
        self.action = action
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        wantsLayer = true
        layer?.cornerCurve = .continuous
        setButtonType(.momentaryChange)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(style: UIStyle, color: NSColor) {
        self.style = style
        updateImage()
        contentTintColor = color
        highlightColor = color
        layer?.cornerRadius = style.controlHeight / 2
        updateHighlight()
    }

    /// Icon size for toolbar buttons; `iconScale` shrinks it for small controls like a row's close button.
    var iconScale: CGFloat = 1 { didSet { updateImage() } }

    private func updateImage() {
        image = Icon.image(icon, size: ((style.font.pointSize + 4) * iconScale).rounded(), label: toolTip)
    }

    override var isEnabled: Bool { didSet { alphaValue = isEnabled ? 1 : 0.35 } }

    private func updateHighlight() {
        let a: CGFloat = !isEnabled ? 0 : pressed ? 0.16 : hovering ? 0.08 : 0
        let c = a > 0 ? highlightColor.withAlphaComponent(a).cgColor : nil
        style.animate { [weak self] in self?.layer?.backgroundColor = c }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {
        pressed = true
        super.mouseDown(with: event)
        pressed = false
    }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// A row of toolbar buttons sharing one glass capsule (Liquid Glass) or no background (classic).
final class ToolbarGroup: NSView {
    let surface = GlassSurface()
    let stack = NSStackView()
    let buttons: [ToolbarButton]

    init(_ buttons: [ToolbarButton]) {
        self.buttons = buttons
        super.init(frame: .zero)
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        stack.orientation = .horizontal
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        buttons.forEach(stack.addArrangedSubview)
        surface.content.addSubview(stack)
        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: surface.content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: surface.content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: surface.content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: surface.content.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private var sizeConstraints: [NSLayoutConstraint] = []

    func apply(style: UIStyle, theme: ResolvedTheme) {
        let h = style.controlHeight
        NSLayoutConstraint.deactivate(sizeConstraints)
        sizeConstraints = buttons.flatMap { [$0.widthAnchor.constraint(equalToConstant: (h * (style.liquid ? 1.15 : 1)).rounded()),
                                             $0.heightAnchor.constraint(equalToConstant: h)] }
        NSLayoutConstraint.activate(sizeConstraints)
        for b in buttons { b.apply(style: style, color: theme.foreground.withAlphaComponent(0.85)) }
        if style.liquid {
            surface.configure(style: style, radius: h / 2, material: .sidebar, interactive: true)
        } else {
            surface.configure(style: style, radius: h / 2, material: .sidebar, fill: .clear)
        }
    }
}
