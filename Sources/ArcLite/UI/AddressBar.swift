import AppKit

/// Safari style address field: a glass capsule with a lock or site icon and the host name.
/// Shows the full URL while editing.
final class AddressBar: NSView, NSTextFieldDelegate {
    let field = AddressField()
    private let surface = GlassSurface()
    private let icon = NSImageView()
    private var style = UIStyle.current
    private var theme: ResolvedTheme?
    private var hovering = false { didSet { updateFill() } }
    var onSubmit: ((String) -> Void)?
    var onEndEditing: (() -> Void)?
    /// Escape: the window gives the keyboard back to the page.
    var onCancel: (() -> Void)?
    private var url: URL?

    override init(frame: NSRect) {
        super.init(frame: frame)
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = "Search or enter website name"
        field.delegate = self
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.cell?.lineBreakMode = .byTruncatingTail
        field.target = self
        field.action = #selector(submitted)
        // A click straight into the field (not just on the capsule) edits the full URL, not the host.
        field.onFocus = { [weak self] in
            guard let self else { return }
            self.field.stringValue = self.url?.absoluteString ?? ""
            DispatchQueue.main.async { [weak self] in self?.field.currentEditor()?.selectAll(nil) }
        }
        icon.imageScaling = .scaleProportionallyDown
        for v in [icon, field] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; surface.content.addSubview(v) }
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    private var metricConstraints: [NSLayoutConstraint] = []
    /// Rebuilt on every apply so address-bar-style, font-size and sidebar-row-height change live.
    private func buildConstraints() {
        NSLayoutConstraint.deactivate(metricConstraints)
        let pad = style.addressStyle == .plain ? 2 : (style.controlHeight * 0.36).rounded()
        metricConstraints = [
            icon.leadingAnchor.constraint(equalTo: surface.content.leadingAnchor, constant: pad),
            icon.centerYAnchor.constraint(equalTo: surface.content.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: style.iconSize - 2),
            icon.heightAnchor.constraint(equalToConstant: style.iconSize - 2),
            field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: (pad * 0.6).rounded()),
            field.trailingAnchor.constraint(equalTo: surface.content.trailingAnchor, constant: -pad),
            field.centerYAnchor.constraint(equalTo: surface.content.centerYAnchor),
        ]
        NSLayoutConstraint.activate(metricConstraints)
    }

    var isEditing: Bool { field.currentEditor() != nil }

    func apply(style: UIStyle, theme: ResolvedTheme) {
        self.style = style
        self.theme = theme
        buildConstraints()
        field.font = style.font
        field.textColor = theme.foreground
        field.placeholderAttributedString = NSAttributedString(string: "Search or enter website name",
                                                               attributes: [.foregroundColor: theme.secondaryForeground, .font: style.font])
        icon.contentTintColor = theme.secondaryForeground
        updateFill()
        updateIcon()
    }

    private func updateFill() {
        guard let theme else { return }
        let fg = theme.foreground
        let editing = isEditing
        // Focus ring in the theme accent while editing, like Safari's address field.
        wantsLayer = true
        layer?.cornerRadius = style.addressRadius
        layer?.cornerCurve = .continuous
        layer?.borderColor = theme.accent.withAlphaComponent(0.55).cgColor
        let ring: CGFloat = editing && style.addressStyle != .plain ? 2.5 : 0
        style.animate { [weak self] in self?.layer?.borderWidth = ring }
        switch style.addressStyle {
        case .plain:
            surface.configure(style: style, radius: 0, material: .sidebar, fill: .clear)
        case .capsule, .rounded:
            if style.liquid {
                surface.configure(style: style, radius: style.addressRadius, material: .sidebar, interactive: true)
            } else {
                let a: CGFloat = editing ? (theme.dark ? 0.16 : 0.10) : hovering ? (theme.dark ? 0.13 : 0.08) : (theme.dark ? 0.10 : 0.06)
                surface.configure(style: style, radius: style.addressRadius, material: .sidebar, fill: fg.withAlphaComponent(a))
            }
        }
    }

    private func updateIcon() {
        let name: String
        if isEditing || url == nil { name = "search" }
        else if url?.scheme == "https" { name = "lock" }
        else if url?.isFileURL == true { name = "document" }
        else { name = "lock-open" }
        icon.image = Icon.image(name, size: style.font.pointSize, label: name == "lock" ? "Secure connection" : nil)
        icon.toolTip = name == "lock" ? "Secure connection" : name == "lock-open" ? "Not secure" : nil
    }

    /// Shows `url` when not editing: the host only (like Safari) unless address-bar-full-url is on.
    func show(url: URL?) {
        self.url = url
        guard !isEditing else { return }
        if let u = url {
            if style.fullURL { field.stringValue = u.absoluteString }
            else { field.stringValue = u.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? u.absoluteString }
        } else {
            field.stringValue = ""
        }
        field.alignment = .left
        updateIcon()
    }

    func focus() {
        window?.makeFirstResponder(field)
        field.stringValue = url?.absoluteString ?? ""
        field.currentEditor()?.selectAll(nil)
        updateIcon(); updateFill()
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { if !isEditing { focus() } }

    func controlTextDidBeginEditing(_ obj: Notification) { updateIcon(); updateFill() }
    func controlTextDidEndEditing(_ obj: Notification) {
        onEndEditing?()
        updateFill()
        show(url: url)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) {
            window?.makeFirstResponder(nil)
            onEndEditing?()
            onCancel?()
            return true
        }
        return false
    }

    @objc private func submitted() {
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        onSubmit?(text)
    }
}

/// The address text field; tells the bar when it takes the keyboard, however that happened.
final class AddressField: NSTextField {
    var onFocus: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let wasEditing = currentEditor() != nil
        if !wasEditing { onFocus?() }
        return super.becomeFirstResponder()
    }
}
