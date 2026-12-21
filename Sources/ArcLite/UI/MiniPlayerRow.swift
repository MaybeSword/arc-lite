import AppKit

/// The sidebar's mini-player: the tab playing audio in the background, with its title, play/pause
/// and close. Clicking the title brings the tab up.
final class MiniPlayerRow: NSView {
    unowned let host: BrowserWindow
    private var browser: BrowserController { host.browser }
    private let icon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let playPause = ToolbarButton(icon: "pause", label: "Pause", target: nil, action: #selector(togglePlayback))
    private let close = ToolbarButton(icon: "close", label: "Close Mini Player", target: nil, action: #selector(closePlayer))
    private var style = UIStyle.current
    private var theme: ResolvedTheme?
    private var accent: NSColor = .controlAccentColor
    private var hovering = false { didSet { if hovering != oldValue { updateBackground(animated: true) } } }
    private var sizeConstraints: [NSLayoutConstraint] = []
    private var heightConstraint: NSLayoutConstraint!
    private(set) var tab: Tab?

    init(host: BrowserWindow) {
        self.host = host
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        heightConstraint = heightAnchor.constraint(equalToConstant: 44)
        heightConstraint.isActive = true

        titleLabel.lineBreakMode = .byTruncatingTail
        detailLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        playPause.target = self
        close.target = self

        let text = NSStackView(views: [titleLabel, detailLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 0
        text.translatesAutoresizingMaskIntoConstraints = false
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [icon, text, playPause, close] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: playPause.leadingAnchor, constant: -4),
            playPause.centerYAnchor.constraint(equalTo: centerYAnchor),
            playPause.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -2),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
            close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Height of the card for the current style (read by the sidebar's layout).
    var preferredHeight: CGFloat { max(style.rowHeight + 14, 42) }

    func update(tab: Tab?, playing: Bool, style: UIStyle, theme: ResolvedTheme, accent: NSColor) {
        self.style = style
        self.theme = theme
        self.accent = accent
        self.tab = tab
        guard let tab else { return }
        heightConstraint.constant = preferredHeight
        layer?.cornerRadius = style.rowRadius + 2
        let btn = (style.rowHeight * 0.66).rounded()
        let inset = ((style.rowHeight - style.iconSize) / 2).rounded()
        NSLayoutConstraint.deactivate(sizeConstraints)
        sizeConstraints = [
            icon.widthAnchor.constraint(equalToConstant: style.iconSize),
            icon.heightAnchor.constraint(equalToConstant: style.iconSize),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset + 2),
            playPause.widthAnchor.constraint(equalToConstant: btn),
            playPause.heightAnchor.constraint(equalToConstant: btn),
            close.widthAnchor.constraint(equalToConstant: btn),
            close.heightAnchor.constraint(equalToConstant: btn),
        ]
        NSLayoutConstraint.activate(sizeConstraints)

        icon.image = Icon.image("music", size: style.iconSize)
        icon.contentTintColor = theme.foreground
        titleLabel.stringValue = tab.displayTitle
        titleLabel.font = style.font.withWeight(.medium)
        titleLabel.textColor = theme.foreground
        let hostText = tab.url?.host ?? ""
        let spaceName = browser.spaces.first { $0.allTabs.contains { $0 === tab } }?.spec.name
        let extraSpace = spaceName.flatMap { $0 == host.activeSpace.spec.name ? nil : $0 }
        detailLabel.stringValue = [hostText, extraSpace].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        detailLabel.font = style.secondaryFont
        detailLabel.textColor = theme.secondaryForeground
        detailLabel.isHidden = detailLabel.stringValue.isEmpty

        playPause.iconScale = 0.8
        playPause.icon = playing ? "pause" : "play"
        playPause.toolTip = playing ? "Pause" : "Play"
        playPause.apply(style: style, color: theme.foreground)
        playPause.layer?.cornerRadius = btn / 2
        close.iconScale = 0.75
        close.apply(style: style, color: theme.secondaryForeground)
        close.layer?.cornerRadius = btn / 2
        toolTip = tab.url?.absoluteString
        setAccessibilityLabel("Now playing: \(tab.displayTitle)")
        updateBackground(animated: false)
    }

    private func updateBackground(animated: Bool) {
        guard let theme else { return }
        let alpha: CGFloat = hovering ? (theme.dark ? 0.34 : 0.24) : (theme.dark ? 0.22 : 0.14)
        let color = accent.withAlphaComponent(alpha).cgColor
        let changes: () -> Void = { [self] in layer?.backgroundColor = color }
        if animated { style.animate(changes) } else { changes() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let v = super.hitTest(point) else { return nil }
        return v is NSButton ? v : self
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {
        guard let tab else { return }
        if let i = browser.spaces.firstIndex(where: { $0.allTabs.contains { $0 === tab } }), i != host.spaceIndex {
            host.setSelected(tab.id, in: browser.spaces[i])
            browser.switchSpace(to: i, in: host)
        }
        browser.select(tab, in: host)
    }
    override var mouseDownCanMoveWindow: Bool { false }

    @objc private func togglePlayback() { browser.toggleMiniPlayer() }
    @objc private func closePlayer() { browser.closeMiniPlayer() }
}
