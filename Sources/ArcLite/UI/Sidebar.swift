import AppKit

/// Sidebar: toolbar buttons next to the window buttons, address field, Space title,
/// pinned and Today tabs, Space switcher. Metrics follow the Safari and Finder sidebars.
final class SidebarView: NSView {
    unowned let browser: BrowserController
    let glass = GlassView()
    let addressBar = AddressBar()
    /// The address text field (BrowserController checks whether it is being edited).
    var address: NSTextField { addressBar.field }
    private let spaceTitle = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let list = FlippedStack()
    private let switcher = NSStackView()
    private var sidebarButton: ToolbarButton!
    private var backButton: ToolbarButton!
    private var forwardButton: ToolbarButton!
    private var reloadButton: ToolbarButton!
    private var leftGroup: ToolbarGroup!
    private var navGroup: ToolbarGroup!
    private var rows: [UUID: TabRow] = [:]
    private var listIdentity: [ObjectIdentifier] = []
    /// Collapsed pinned folders, keyed "Space/Folder". Kept for the session.
    private var collapsedFolders: Set<String> = []
    private var style = UIStyle.current

    /// Set by the browser on layout: height of the title bar and right edge of the window buttons
    /// (0 when there are none, e.g. full screen or sidebar on the right).
    var titlebarHeight: CGFloat = 52 { didSet { if titlebarHeight != oldValue { needsLayout = true } } }
    var trafficLightsMaxX: CGFloat = 0 { didSet { if trafficLightsMaxX != oldValue { needsLayout = true } } }

    init(browser: BrowserController) {
        self.browser = browser
        super.init(frame: .zero)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)

        sidebarButton = ToolbarButton(symbol: "sidebar.left", label: "Toggle Sidebar", target: self, action: #selector(toggleSidebar))
        backButton = ToolbarButton(symbol: "chevron.backward", label: "Back", target: self, action: #selector(goBack))
        forwardButton = ToolbarButton(symbol: "chevron.forward", label: "Forward", target: self, action: #selector(goForward))
        reloadButton = ToolbarButton(symbol: "arrow.clockwise", label: "Reload", target: self, action: #selector(reload))
        leftGroup = ToolbarGroup([sidebarButton])
        navGroup = ToolbarGroup([backButton, forwardButton, reloadButton])

        addressBar.onSubmit = { [weak self] text in
            guard let self else { return }
            self.browser.navigate(text, newTab: self.browser.activeTab == nil)
            self.window?.makeFirstResponder(self.browser.activeTab?.webView)
        }
        addressBar.onEndEditing = { [weak self] in self?.updateAddress() }

        spaceTitle.lineBreakMode = .byTruncatingTail

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = list
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 2
        list.translatesAutoresizingMaskIntoConstraints = false

        switcher.orientation = .horizontal
        switcher.spacing = 6

        for v in [leftGroup!, navGroup!, addressBar, spaceTitle, scroll, switcher] as [NSView] { addSubview(v) }
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let s = style
        let pad = s.sidebarPadding
        let w = bounds.width
        let h = s.controlHeight
        // Toolbar row: centered on the window buttons, like a unified toolbar.
        let rowY = ((titlebarHeight - h) / 2).rounded()
        let navSize = navGroup.fittingSize
        let leftSize = leftGroup.fittingSize
        navGroup.frame = NSRect(x: w - pad - navSize.width, y: rowY, width: navSize.width, height: h)
        let leftX = trafficLightsMaxX > 0 ? trafficLightsMaxX + pad : pad
        leftGroup.frame = NSRect(x: leftX, y: rowY, width: leftSize.width, height: h)
        leftGroup.isHidden = leftX + leftSize.width > navGroup.frame.minX - 4

        var y = max(titlebarHeight, rowY + h) + (pad * 0.4).rounded()
        addressBar.frame = NSRect(x: pad, y: y, width: w - 2 * pad, height: h)
        y = addressBar.frame.maxY + (pad * 1.6).rounded()
        let titleH = spaceTitle.intrinsicContentSize.height
        spaceTitle.frame = NSRect(x: pad + 4, y: y, width: w - 2 * pad - 8, height: titleH)
        y = spaceTitle.frame.maxY + (pad * 0.6).rounded()
        let bottom = bounds.height - pad - h
        let sw = switcher.fittingSize.width
        switcher.frame = NSRect(x: ((w - sw) / 2).rounded(), y: bottom, width: sw, height: h)
        scroll.frame = NSRect(x: pad / 2, y: y, width: w - pad, height: max(0, bottom - pad / 2 - y))
    }

    @objc private func toggleSidebar() { browser.perform("toggle-sidebar") }
    @objc private func goBack() { browser.perform("back") }
    @objc private func goForward() { browser.perform("forward") }
    @objc private func reload() { browser.perform("reload") }

    func focusAddress() { addressBar.focus() }

    func updateAddress() {
        addressBar.show(url: browser.activeTab?.url)
        backButton.isEnabled = browser.activeTab?.webView?.canGoBack ?? false
        forwardButton.isEnabled = browser.activeTab?.webView?.canGoForward ?? false
    }

    var uiFont: NSFont { style.font }

    /// Brings everything up to date with the browser state. Rows are reused per tab, so hover
    /// state survives title and favicon updates.
    func rebuild() {
        style = UIStyle.current
        let theme = browser.theme
        let c = browser.config
        let space = browser.activeSpace
        let spaceColor = theme.spaceColor(browser.activeSpaceIndex)

        glass.apply(config: c, theme: theme, spaceColor: spaceColor)
        addressBar.apply(style: style, theme: theme)
        let right = c.string("sidebar-position") == "right"
        sidebarButton.image = NSImage(systemSymbolName: right ? "sidebar.right" : "sidebar.left", accessibilityDescription: "Toggle Sidebar")
        leftGroup.apply(style: style, theme: theme)
        navGroup.apply(style: style, theme: theme)

        spaceTitle.stringValue = "\(space.spec.emoji)  \(space.spec.name)"
        spaceTitle.font = style.spaceTitleFont
        spaceTitle.textColor = Contrast.ensure(spaceColor, on: theme.background, ratio: c.cgFloat("min-text-contrast"))

        // Rows, reused by tab id.
        let alive = Set(space.allTabs.map(\.id))
        rows = rows.filter { alive.contains($0.key) }
        func row(_ tab: Tab) -> TabRow {
            let r = rows[tab.id] ?? TabRow(tab: tab, browser: browser)
            rows[tab.id] = r
            r.update(style: style, theme: theme, active: tab.id == space.activeTabID, accent: spaceColor)
            return r
        }
        var views: [NSView] = []
        if !space.pinned.isEmpty {
            views.append(sectionLabel("Pinned", theme: theme))
            views += space.pinned.filter { $0.folder == nil }.map(row)
            var folders: [String] = []
            for t in space.pinned { if let f = t.folder, !folders.contains(f) { folders.append(f) } }
            for f in folders {
                let key = "\(space.spec.name)/\(f)"
                let open = !collapsedFolders.contains(key)
                views.append(FolderRow(title: f, open: open, style: style, theme: theme) { [weak self] in
                    if open { self?.collapsedFolders.insert(key) } else { self?.collapsedFolders.remove(key) }
                    self?.rebuild()
                })
                // A collapsed folder still shows its selected tab, like Arc.
                views += space.pinned.filter { $0.folder == f && (open || $0.id == space.activeTabID) }.map(row)
            }
            views.append(SeparatorRow(color: theme.foreground.withAlphaComponent(theme.dark ? 0.14 : 0.10), inset: style.sidebarPadding))
        }
        views.append(ActionRow(title: "New Tab", symbol: "plus", style: style, color: theme.secondaryForeground) { [weak browser] in
            browser?.perform("new-tab")
        })
        views += space.today.reversed().map(row)

        // Swap the stack contents only when the set or order of tabs changed; the small
        // decoration rows are rebuilt with them so their colors follow the theme.
        let identity = views.compactMap { $0 as? TabRow }.map { ObjectIdentifier($0) } + [ObjectIdentifier(space)]
        list.arrangedSubviews.filter { !($0 is TabRow) }.forEach { $0.removeFromSuperview() }
        if identity != listIdentity { list.arrangedSubviews.forEach { $0.removeFromSuperview() } }
        for (i, v) in views.enumerated() {
            if v.superview === list, list.arrangedSubviews.firstIndex(of: v) == i { continue }
            v.removeFromSuperview()
            list.insertArrangedSubview(v, at: min(i, list.arrangedSubviews.count))
            v.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        listIdentity = identity

        switcher.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, s) in browser.spaces.enumerated() {
            let b = SpaceButton(space: s, index: i, active: i == browser.activeSpaceIndex, color: theme.spaceColor(i),
                                theme: theme, style: style, target: self, action: #selector(spaceClicked(_:)))
            switcher.addArrangedSubview(b)
        }
        updateAddress()
        needsLayout = true
    }

    private func sectionLabel(_ s: String, theme: ResolvedTheme) -> NSView {
        let l = NSTextField(labelWithString: s)
        l.font = style.secondaryFont
        l.textColor = theme.secondaryForeground
        let wrap = NSView()
        l.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: style.sidebarPadding),
            l.topAnchor.constraint(equalTo: wrap.topAnchor, constant: (style.sidebarPadding / 2).rounded()),
            l.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -(style.sidebarPadding / 3).rounded()),
        ])
        return wrap
    }

    @objc private func spaceClicked(_ sender: NSButton) { browser.switchSpace(to: sender.tag) }
}

/// Space switcher button: the Space emoji in a circle filled with the Space color when active.
final class SpaceButton: NSButton {
    private var hovering = false { didSet { update() } }
    private let active: Bool
    private let color: NSColor
    private let theme: ResolvedTheme

    init(space: Space, index: Int, active: Bool, color: NSColor, theme: ResolvedTheme, style: UIStyle, target: AnyObject, action: Selector) {
        self.active = active
        self.color = color
        self.theme = theme
        super.init(frame: .zero)
        title = space.spec.emoji
        tag = index
        toolTip = "\(space.spec.name) (⌃\(index + 1))"
        self.target = target
        self.action = action
        isBordered = false
        font = .systemFont(ofSize: style.font.pointSize + 1)
        wantsLayer = true
        layer?.cornerRadius = style.controlHeight / 2
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: style.controlHeight).isActive = true
        heightAnchor.constraint(equalToConstant: style.controlHeight).isActive = true
        setAccessibilityLabel(space.spec.name)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        update()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func update() {
        let bg: NSColor? = active ? color.withAlphaComponent(theme.dark ? 0.40 : 0.30)
            : hovering ? theme.foreground.withAlphaComponent(0.08) : nil
        alphaValue = active || hovering ? 1 : 0.75
        layer?.backgroundColor = bg?.cgColor
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override var mouseDownCanMoveWindow: Bool { false }
}

final class FlippedStack: NSStackView {
    override var isFlipped: Bool { true }
}

final class SeparatorRow: NSView {
    init(color: NSColor, inset: CGFloat) {
        super.init(frame: .zero)
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = color.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: (inset * 1.2).rounded()),
            line.heightAnchor.constraint(equalToConstant: 1),
            line.centerYAnchor.constraint(equalTo: centerYAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// One tab in the sidebar. Card style: the selected tab is a raised card (Safari, Arc).
/// List style: a flat tinted highlight (Finder).
final class TabRow: NSView {
    let tab: Tab
    unowned let browser: BrowserController
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let close = ToolbarButton(symbol: "xmark", label: "Close Tab", target: nil, action: #selector(closeTab))
    private var active = false
    private var theme: ResolvedTheme?
    private var accent: NSColor = .controlAccentColor
    private var style = UIStyle.current
    private var hovering = false { didSet { if hovering != oldValue { updateBackground() } } }
    private var heightConstraint: NSLayoutConstraint!
    private var sizeConstraints: [NSLayoutConstraint] = []

    init(tab: Tab, browser: BrowserController) {
        self.tab = tab
        self.browser = browser
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.shadowColor = NSColor.black.cgColor
        heightConstraint = heightAnchor.constraint(equalToConstant: 30)
        heightConstraint.isActive = true

        icon.imageScaling = .scaleProportionallyUpOrDown
        label.lineBreakMode = .byTruncatingTail
        close.target = self
        close.action = #selector(closeTab)
        close.alphaValue = 0

        for v in [icon, label, close] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -4),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(style: UIStyle, theme: ResolvedTheme, active: Bool, accent: NSColor) {
        self.style = style
        self.theme = theme
        self.active = active
        self.accent = accent
        heightConstraint.constant = style.rowHeight
        layer?.cornerRadius = style.rowRadius
        NSLayoutConstraint.deactivate(sizeConstraints)
        let closeSize = (style.rowHeight * 0.66).rounded()
        let inset = ((style.rowHeight - style.iconSize) / 2).rounded()
        sizeConstraints = [icon.widthAnchor.constraint(equalToConstant: style.iconSize),
                           icon.heightAnchor.constraint(equalToConstant: style.iconSize),
                           icon.leadingAnchor.constraint(equalTo: leadingAnchor,
                                                         constant: inset + 2 + (tab.folder != nil && tab.pinned ? style.iconSize + 4 : 0)),
                           close.widthAnchor.constraint(equalToConstant: closeSize),
                           close.heightAnchor.constraint(equalToConstant: closeSize),
                           close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -((style.rowHeight - closeSize) / 2).rounded())]
        NSLayoutConstraint.activate(sizeConstraints)

        icon.image = (style.favicons ? tab.favicon : nil) ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        icon.contentTintColor = theme.secondaryForeground
        label.stringValue = tab.displayTitle
        label.font = active ? style.font.withWeight(.medium) : style.font
        // Unloaded tabs are dimmed, like Safari's suspended tabs.
        label.textColor = tab.webView == nil && !active ? theme.secondaryForeground : theme.foreground
        close.apply(style: style, color: theme.secondaryForeground)
        close.image = NSImage(systemSymbolName: tab.pinned ? "minus" : "xmark", accessibilityDescription: "Close")?
            .withSymbolConfiguration(.init(pointSize: max(style.font.pointSize - 3, 8), weight: .bold))
        close.toolTip = tab.pinned ? "Unload (back to pinned URL)" : "Close Tab"
        close.layer?.cornerRadius = closeSize / 2
        toolTip = tab.url?.absoluteString
        updateBackground(animated: false)
    }

    private func updateBackground(animated: Bool = true) {
        guard let theme else { return }
        let bg: NSColor?
        var shadow: Float = 0
        if active {
            switch style.tabStyle {
            case .card:
                bg = theme.dark ? NSColor(white: 1, alpha: 0.15) : NSColor(white: 1, alpha: 0.85)
                shadow = theme.dark ? 0 : 0.12
            case .list:
                bg = accent.withAlphaComponent(theme.dark ? 0.32 : 0.24)
            }
        } else if hovering {
            bg = theme.foreground.withAlphaComponent(theme.dark ? 0.09 : 0.06)
        } else {
            bg = nil
        }
        layer?.shadowRadius = 1.5
        layer?.shadowOffset = CGSize(width: 0, height: -0.5)
        let changes = { [self] in
            layer?.backgroundColor = bg?.cgColor
            layer?.shadowOpacity = shadow
            close.animator().alphaValue = hovering ? 1 : 0
        }
        if animated { style.animate(changes) } else { changes() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A reused row may have missed mouseExited while it was out of the window.
        if let w = window { hovering = bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 { browser.select(tab) }
    }
    override var mouseDownCanMoveWindow: Bool { false }
    override func otherMouseUp(with event: NSEvent) { browser.close(tab) }
    @objc private func closeTab() { browser.close(tab) }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: tab.pinned ? "Unpin" : "Pin", action: #selector(togglePin), keyEquivalent: "").target = self
        m.addItem(withTitle: "Copy Link", action: #selector(copyLink), keyEquivalent: "").target = self
        if tab.webView != nil {
            m.addItem(withTitle: "Unload from Memory", action: #selector(unload), keyEquivalent: "").target = self
        }
        if tab.folder != nil {
            m.addItem(withTitle: "Remove from Folder", action: #selector(removeFromFolder), keyEquivalent: "").target = self
        }
        let move = NSMenuItem(title: "Move to Space", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (i, s) in browser.spaces.enumerated() where i != browser.activeSpaceIndex {
            let it = sub.addItem(withTitle: "\(s.spec.emoji) \(s.spec.name)", action: #selector(moveTo(_:)), keyEquivalent: "")
            it.tag = i; it.target = self
        }
        move.submenu = sub
        m.addItem(move)
        m.addItem(.separator())
        m.addItem(withTitle: "Close", action: #selector(closeTab), keyEquivalent: "").target = self
        return m
    }

    @objc private func togglePin() { browser.togglePin(tab) }
    @objc private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tab.url?.absoluteString ?? "", forType: .string)
    }
    @objc private func unload() { browser.discard(tab) }
    @objc private func removeFromFolder() { tab.folder = nil; browser.sidebar.rebuild(); browser.scheduleSave() }
    @objc private func moveTo(_ sender: NSMenuItem) { browser.move(tab, toSpace: sender.tag) }
}

/// A pinned folder header: disclosure chevron, folder icon and name. Click to fold.
final class FolderRow: NSView {
    private let action: () -> Void
    private let hoverColor: NSColor
    private let style: UIStyle
    private var hovering = false {
        didSet { style.animate { [self] in layer?.backgroundColor = hovering ? hoverColor.withAlphaComponent(0.08).cgColor : nil } }
    }

    init(title: String, open: Bool, style: UIStyle, theme: ResolvedTheme, action: @escaping () -> Void) {
        self.action = action
        self.hoverColor = theme.foreground
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = style.rowRadius
        layer?.cornerCurve = .continuous
        heightAnchor.constraint(equalToConstant: style.rowHeight).isActive = true
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: style.font.pointSize, weight: .medium)
        let chevron = NSImageView(image: NSImage(systemSymbolName: open ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: max(style.font.pointSize - 4, 8), weight: .bold)) ?? NSImage())
        chevron.contentTintColor = theme.secondaryForeground
        let icon = NSImageView(image: NSImage(systemSymbolName: open ? "folder" : "folder.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig) ?? NSImage())
        icon.contentTintColor = theme.secondaryForeground
        let l = NSTextField(labelWithString: title)
        l.font = style.font
        l.textColor = theme.foreground
        l.lineBreakMode = .byTruncatingTail
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [chevron, icon, l] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        let inset = ((style.rowHeight - style.iconSize) / 2).rounded()
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset + 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: style.iconSize),
            l.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            l.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.leadingAnchor.constraint(greaterThanOrEqualTo: l.trailingAnchor, constant: 6),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset - 2),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityRole(.disclosureTriangle)
        setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { action() }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// "New Tab" row above the Today tabs.
final class ActionRow: NSView {
    private let action: () -> Void
    private let color: NSColor
    private let style: UIStyle
    private var hovering = false {
        didSet { style.animate { [self] in layer?.backgroundColor = hovering ? color.withAlphaComponent(0.10).cgColor : nil } }
    }

    init(title: String, symbol: String, style: UIStyle, color: NSColor, action: @escaping () -> Void) {
        self.action = action
        self.color = color
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = style.rowRadius
        layer?.cornerCurve = .continuous
        heightAnchor.constraint(equalToConstant: style.rowHeight).isActive = true
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: style.font.pointSize, weight: .medium)) ?? NSImage())
        icon.contentTintColor = color
        let l = NSTextField(labelWithString: title)
        l.font = style.font; l.textColor = color
        for v in [icon, l] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        let inset = ((style.rowHeight - style.iconSize) / 2).rounded()
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset + 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: style.iconSize),
            l.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            l.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { action() }
    override var mouseDownCanMoveWindow: Bool { false }
}

extension NSFont {
    func withWeight(_ w: NSFont.Weight) -> NSFont {
        let d = fontDescriptor.addingAttributes([.traits: [NSFontDescriptor.TraitKey.weight: w]])
        return NSFont(descriptor: d, size: pointSize) ?? self
    }
}
