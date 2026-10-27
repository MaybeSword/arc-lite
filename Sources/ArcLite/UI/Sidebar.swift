import AppKit

/// Sidebar: navigation buttons, address field, Space title, pinned and Today tabs, Space switcher.
final class SidebarView: NSView, NSTextFieldDelegate {
    unowned let browser: BrowserController
    let glass = GlassView()
    let address = NSTextField()
    private let navStack = NSStackView()
    private let spaceTitle = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let list = FlippedStack()
    private let switcher = NSStackView()
    private var backButton: NSButton!
    private var forwardButton: NSButton!
    private var reloadButton: NSButton!

    init(browser: BrowserController) {
        self.browser = browser
        super.init(frame: .zero)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)

        backButton = symbolButton("chevron.left", #selector(goBack))
        forwardButton = symbolButton("chevron.right", #selector(goForward))
        reloadButton = symbolButton("arrow.clockwise", #selector(reload))
        navStack.orientation = .horizontal
        navStack.spacing = 2
        for b in [backButton!, forwardButton!, reloadButton!] { navStack.addArrangedSubview(b) }

        address.placeholderString = "Search or enter address"
        address.isBordered = false
        address.drawsBackground = true
        address.focusRingType = .none
        address.wantsLayer = true
        address.layer?.cornerRadius = 8
        address.delegate = self
        address.cell?.isScrollable = true
        address.cell?.lineBreakMode = .byTruncatingTail
        address.target = self
        address.action = #selector(addressSubmitted)

        spaceTitle.font = .boldSystemFont(ofSize: 13)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 1

        switcher.orientation = .horizontal
        switcher.spacing = 4

        for v in [navStack, address, spaceTitle, scroll, switcher] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            navStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            navStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            navStack.heightAnchor.constraint(equalToConstant: 22),
            address.topAnchor.constraint(equalTo: topAnchor, constant: 38),
            address.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            address.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            address.heightAnchor.constraint(equalToConstant: 30),
            spaceTitle.topAnchor.constraint(equalTo: address.bottomAnchor, constant: 14),
            spaceTitle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            spaceTitle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: spaceTitle.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: switcher.topAnchor, constant: -8),
            switcher.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            switcher.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            switcher.heightAnchor.constraint(equalToConstant: 28),
            list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        list.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func symbolButton(_ name: String, _ action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: name, accessibilityDescription: name)!, target: self, action: action)
        b.isBordered = false
        b.bezelStyle = .regularSquare
        b.widthAnchor.constraint(equalToConstant: 24).isActive = true
        return b
    }

    @objc private func goBack() { browser.perform("back") }
    @objc private func goForward() { browser.perform("forward") }
    @objc private func reload() { browser.perform("reload") }
    @objc private func addressSubmitted() {
        let text = address.stringValue.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        browser.navigate(text, newTab: browser.activeTab == nil)
        window?.makeFirstResponder(browser.activeTab?.webView)
    }

    func controlTextDidEndEditing(_ obj: Notification) { updateAddress() }

    func focusAddress() {
        address.stringValue = browser.activeTab?.url?.absoluteString ?? ""
        window?.makeFirstResponder(address)
        address.currentEditor()?.selectAll(nil)
    }

    func updateAddress() {
        guard address.currentEditor() == nil else { return }
        let url = browser.activeTab?.url
        // Show the host when idle, like Arc; the full URL appears when editing.
        address.stringValue = url.map { u in (u.host.map { $0.replacingOccurrences(of: "www.", with: "") } ?? u.absoluteString) } ?? ""
        backButton.isEnabled = browser.activeTab?.webView?.canGoBack ?? false
        forwardButton.isEnabled = browser.activeTab?.webView?.canGoForward ?? false
    }

    var uiFont: NSFont {
        let c = browser.config
        let size = c.cgFloat("font-size")
        let fam = c.string("font-family")
        return (fam.isEmpty ? nil : NSFont(name: fam, size: size)) ?? .systemFont(ofSize: size)
    }

    /// Rebuilds everything from the browser state. Cheap enough for the tab counts a sidebar holds.
    func rebuild() {
        let theme = browser.theme
        let c = browser.config
        let space = browser.activeSpace
        let font = uiFont
        let spaceColor = theme.spaceColor(browser.activeSpaceIndex)

        glass.apply(config: c, theme: theme, spaceColor: spaceColor)
        address.font = font
        address.textColor = theme.foreground
        address.backgroundColor = theme.foreground.withAlphaComponent(theme.dark ? 0.10 : 0.07)
        for b in [backButton!, forwardButton!, reloadButton!] { b.contentTintColor = theme.secondaryForeground }
        // Leave room for the traffic lights when the sidebar is on the left.
        navStack.isHidden = false

        spaceTitle.stringValue = "\(space.spec.emoji)  \(space.spec.name)"
        spaceTitle.font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        spaceTitle.textColor = Contrast.ensure(spaceColor, on: theme.background, ratio: c.cgFloat("min-text-contrast"))

        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let rowHeight = CGFloat(c.int("sidebar-row-height"))
        let favicons = c.bool("sidebar-show-favicons")
        func addRow(_ tab: Tab) {
            let row = TabRow(tab: tab, browser: browser, font: font, theme: theme, height: rowHeight,
                             active: tab.id == space.activeTabID, favicons: favicons, accent: spaceColor)
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        if !space.pinned.isEmpty {
            list.addArrangedSubview(sectionLabel("Pinned", theme: theme, font: font))
            space.pinned.forEach(addRow)
            let sep = NSBox(); sep.boxType = .separator
            list.addArrangedSubview(sep)
            sep.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        let newTab = ActionRow(title: "New Tab", symbol: "plus", font: font, color: theme.secondaryForeground, height: rowHeight) { [weak browser] in
            browser?.perform("new-tab")
        }
        list.addArrangedSubview(newTab)
        newTab.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        space.today.reversed().forEach(addRow)

        switcher.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, s) in browser.spaces.enumerated() {
            let b = SpaceButton(title: s.spec.emoji, target: self, action: #selector(spaceClicked(_:)))
            b.tag = i
            b.toolTip = "\(s.spec.name) (⌃\(i + 1))"
            b.isBordered = false
            b.font = .systemFont(ofSize: 15)
            b.wantsLayer = true
            b.layer?.cornerRadius = 6
            b.layer?.backgroundColor = i == browser.activeSpaceIndex ? theme.spaceColor(i).withAlphaComponent(0.35).cgColor : nil
            b.widthAnchor.constraint(equalToConstant: 28).isActive = true
            switcher.addArrangedSubview(b)
        }
        updateAddress()
    }

    private func sectionLabel(_ s: String, theme: ResolvedTheme, font: NSFont) -> NSView {
        let l = NSTextField(labelWithString: s.uppercased())
        l.font = .systemFont(ofSize: max(font.pointSize - 3, 9), weight: .semibold)
        l.textColor = theme.secondaryForeground
        let wrap = NSView()
        l.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 8),
            l.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 4),
            l.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -2),
        ])
        return wrap
    }

    @objc private func spaceClicked(_ sender: NSButton) { browser.switchSpace(to: sender.tag) }
}

final class SpaceButton: NSButton {}

final class FlippedStack: NSStackView {
    override var isFlipped: Bool { true }
}

/// One tab in the sidebar.
final class TabRow: NSView {
    let tab: Tab
    unowned let browser: BrowserController
    private let icon = NSImageView()
    private let label: NSTextField
    private let close = NSButton()
    private let active: Bool
    private let theme: ResolvedTheme
    private let accent: NSColor
    private var hovering = false { didSet { updateBackground() } }

    init(tab: Tab, browser: BrowserController, font: NSFont, theme: ResolvedTheme, height: CGFloat, active: Bool, favicons: Bool, accent: NSColor) {
        self.tab = tab
        self.browser = browser
        self.active = active
        self.theme = theme
        self.accent = accent
        label = NSTextField(labelWithString: tab.displayTitle)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        heightAnchor.constraint(equalToConstant: height).isActive = true

        icon.image = (favicons ? tab.favicon : nil) ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        icon.contentTintColor = theme.secondaryForeground
        icon.imageScaling = .scaleProportionallyUpOrDown
        label.font = active ? NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) : font
        label.textColor = tab.webView == nil && !active ? theme.secondaryForeground : theme.foreground
        label.lineBreakMode = .byTruncatingTail
        close.image = NSImage(systemSymbolName: tab.pinned ? "minus" : "xmark", accessibilityDescription: "Close")
        close.isBordered = false
        close.contentTintColor = theme.secondaryForeground
        close.target = self
        close.action = #selector(closeTab)
        close.isHidden = true
        close.toolTip = tab.pinned ? "Unload (back to pinned URL)" : "Close"

        for v in [icon, label, close] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16), icon.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -4),
            close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 18),
        ])
        toolTip = tab.url?.absoluteString
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        updateBackground()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateBackground() {
        let c: NSColor? = active ? accent.withAlphaComponent(theme.dark ? 0.30 : 0.22)
            : hovering ? theme.foreground.withAlphaComponent(0.07) : nil
        layer?.backgroundColor = c?.cgColor
        close.isHidden = !hovering
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 { browser.select(tab) }
    }
    override func otherMouseUp(with event: NSEvent) { browser.close(tab) }
    @objc private func closeTab() { browser.close(tab) }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: tab.pinned ? "Unpin" : "Pin", action: #selector(togglePin), keyEquivalent: "").target = self
        m.addItem(withTitle: "Copy Link", action: #selector(copyLink), keyEquivalent: "").target = self
        if tab.webView != nil {
            m.addItem(withTitle: "Unload from Memory", action: #selector(unload), keyEquivalent: "").target = self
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
    @objc private func moveTo(_ sender: NSMenuItem) { browser.move(tab, toSpace: sender.tag) }
}

final class ActionRow: NSView {
    private let action: () -> Void
    init(title: String, symbol: String, font: NSFont, color: NSColor, height: CGFloat, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        heightAnchor.constraint(equalToConstant: height).isActive = true
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.contentTintColor = color
        let l = NSTextField(labelWithString: title)
        l.font = font; l.textColor = color
        for v in [icon, l] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            l.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            l.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) { action() }
}
