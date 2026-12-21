import AppKit

/// Favorites: pinned-site icons in a grid at the top of a Space's sidebar (above Pinned). Click opens
/// the site in a new tab; right-click offers Remove. Wraps to as many rows as the sidebar width needs.
final class FavoritesGridRow: NSView {
    private var buttons: [FavoriteIconButton] = []
    private let iconSize: CGFloat
    private let spacing: CGFloat = 10
    private var heightConstraint: NSLayoutConstraint!

    init(host: BrowserWindow, favorites: [Favorite], style: UIStyle, theme: ResolvedTheme) {
        iconSize = style.rowHeight
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint = heightAnchor.constraint(equalToConstant: iconSize)
        heightConstraint.isActive = true
        buttons = favorites.map { fav in
            let b = FavoriteIconButton(favorite: fav, host: host, size: iconSize)
            b.update(style: style, theme: theme)
            addSubview(b)
            return b
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        reflow()
    }

    private func reflow() {
        guard !buttons.isEmpty, bounds.width > 0 else { heightConstraint.constant = 0; return }
        var x: CGFloat = 0, y: CGFloat = 0
        for b in buttons {
            if x > 0, x + iconSize > bounds.width { x = 0; y += iconSize + spacing }
            b.frame = NSRect(x: x, y: y, width: iconSize, height: iconSize)
            x += iconSize + spacing
        }
        heightConstraint.constant = y + iconSize
    }
}

/// One favorite's icon: click opens it, right-click offers to remove it from the grid.
final class FavoriteIconButton: NSView {
    let favorite: Favorite
    unowned let host: BrowserWindow
    private var browser: BrowserController { host.browser }
    private let icon = NSImageView()
    private var style: UIStyle = .current
    private var hovering = false { didSet { updateBackground() } }

    init(favorite: Favorite, host: BrowserWindow, size: CGFloat) {
        self.favorite = favorite
        self.host = host
        super.init(frame: .zero)
        wantsLayer = true
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        let inset = (size * 0.2).rounded()
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            icon.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            icon.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
        ])
        toolTip = favorite.title.isEmpty ? favorite.url.absoluteString : favorite.title
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(style: UIStyle, theme: ResolvedTheme) {
        self.style = style
        layer?.cornerRadius = style.rowRadius
        icon.image = Icon.image("globe", size: style.iconSize)
        icon.contentTintColor = theme.secondaryForeground
        updateBackground()
    }

    private func updateBackground() {
        layer?.backgroundColor = hovering ? NSColor(white: 0.5, alpha: 0.14).cgColor : nil
    }

    // Keep clicks and context menus on the button even over its image view.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        _ = browser.openTab(url: favorite.url, in: host.activeSpace, select: true)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: "Open", action: #selector(open), keyEquivalent: "").target = self
        m.addItem(withTitle: "Copy Link", action: #selector(copyLink), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Remove from Favorites", action: #selector(remove), keyEquivalent: "").target = self
        return m
    }

    @objc private func open() { _ = browser.openTab(url: favorite.url, in: host.activeSpace, select: true) }
    @objc private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(favorite.url.absoluteString, forType: .string)
    }
    @objc private func remove() {
        FavoritesStore.shared.remove(favorite.id, from: host.activeSpace.spec.name)
        browser.rebuildSidebars()
    }
}
