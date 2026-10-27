import AppKit

/// Spotlight style command bar: open URLs, search, switch tabs and run commands.
final class CommandBar: NSView, NSTextFieldDelegate {
    struct Item {
        let title: String
        let subtitle: String
        let symbol: String
        let run: () -> Void
    }

    unowned let host: BrowserWindow
    var browser: BrowserController { host.browser }
    /// Carries the shadow; `surface` clips to the rounded shape.
    private let panel = NSView()
    private let surface = GlassSurface()
    private let searchIcon = NSImageView()
    private let field = NSTextField()
    private let divider = NSView()
    private let results = FlippedStack()
    private var items: [Item] = []
    private var selected = 0
    /// true = opening a new tab; false = changing the current tab.
    private var newTabMode = true
    /// Find in page (⌘F): Enter searches the current page instead of the web.
    private var findMode = false
    /// Bumped by show(); a fade-out started earlier must not hide a bar that was reopened meanwhile.
    private var generation = 0
    private var lastFind = ""
    private var style = UIStyle.current

    init(host: BrowserWindow) {
        self.host = host
        super.init(frame: .zero)
        panel.wantsLayer = true
        panel.shadow = NSShadow()
        panel.layer?.shadowColor = NSColor.black.cgColor
        panel.layer?.shadowOpacity = 0.28
        panel.layer?.shadowRadius = 30
        panel.layer?.shadowOffset = CGSize(width: 0, height: -12)
        addSubview(panel)
        surface.autoresizingMask = [.width, .height]
        panel.addSubview(surface)

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = "Search, enter a URL, or type a command"
        field.delegate = self
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.contentTintColor = .secondaryLabelColor
        divider.wantsLayer = true
        results.orientation = .vertical
        results.alignment = .leading
        results.spacing = 0
        for v in [searchIcon, field, divider, results] as [NSView] { surface.content.addSubview(v) }
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private var fieldHeight: CGFloat { (style.font.pointSize * 4.3).rounded() }
    private var rowHeight: CGFloat { (style.font.pointSize * 3.1).rounded() }

    override func layout() {
        super.layout()
        let w = min(style.commandBarWidth, bounds.width - 40)
        let rowsH = items.isEmpty ? 0 : CGFloat(items.count) * rowHeight + 13
        let h = fieldHeight + rowsH
        // Spotlight sits a little above the vertical middle.
        let top = bounds.height * 0.2
        panel.frame = NSRect(x: ((bounds.width - w) / 2).rounded(), y: (bounds.height - top - h).rounded(), width: w, height: h)
        surface.frame = panel.bounds
        let c = surface.content.bounds
        let iconSize = (style.font.pointSize * 1.6).rounded()
        let pad = (fieldHeight - iconSize) / 2
        searchIcon.frame = NSRect(x: pad, y: c.height - fieldHeight / 2 - iconSize / 2, width: iconSize, height: iconSize)
        let fh = field.intrinsicContentSize.height
        field.frame = NSRect(x: searchIcon.frame.maxX + pad * 0.55, y: c.height - fieldHeight / 2 - fh / 2,
                             width: c.width - searchIcon.frame.maxX - pad * 1.3, height: fh)
        divider.frame = NSRect(x: 0, y: c.height - fieldHeight, width: c.width, height: 1)
        divider.isHidden = items.isEmpty
        results.frame = NSRect(x: 6, y: 6, width: c.width - 12, height: max(0, c.height - fieldHeight - 7))
    }

    // Click outside the panel closes the bar.
    override func mouseDown(with event: NSEvent) {
        if !panel.frame.contains(convert(event.locationInWindow, from: nil)) { hide() }
    }

    var isOpen: Bool { !isHidden }

    /// `selectAll: false` puts the cursor after `text` (a "history: " prefix to type after).
    func show(newTab: Bool, text: String = "", find: Bool = false, selectAll: Bool = true) {
        style = UIStyle.current
        applyStyle()
        newTabMode = newTab
        findMode = find
        generation += 1
        field.placeholderString = find ? "Find in page" : "Search, enter a URL, or type a command"
        let text = find ? lastFind : text
        let wasHidden = isHidden
        isHidden = false
        // Reopened during a fade-out: cancel the fade.
        if !wasHidden { panel.alphaValue = 1 }
        field.stringValue = text
        refresh()
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(field)
        if selectAll { field.currentEditor()?.selectAll(nil) }
        else { field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0) }
        if wasHidden {
            panel.alphaValue = 0
            panel.layer?.transform = CATransform3DMakeTranslation(0, 10, 0)
            style.animate { [self] in
                panel.animator().alphaValue = 1
                panel.layer?.transform = CATransform3DIdentity
            }
        }
    }

    func hide() {
        guard !isHidden else { return }
        window?.makeFirstResponder(host.activeTab?.webView)
        let gen = generation
        style.animate({ [self] in panel.animator().alphaValue = 0 }) { [weak self] in
            guard let self, self.generation == gen else { return }
            self.isHidden = true
            self.panel.alphaValue = 1
        }
    }

    private func applyStyle() {
        let theme = browser.theme
        let r = style.liquid ? fieldHeight / 2 : style.panelRadius
        surface.configure(style: style, radius: r, material: .popover)
        appearance = NSAppearance(named: theme.dark ? .darkAqua : .aqua)
        field.font = .systemFont(ofSize: (style.font.pointSize * 1.7).rounded(), weight: .regular)
        field.textColor = .labelColor
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: (style.font.pointSize * 1.45).rounded(), weight: .medium))
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): select(selected + 1); return true
        case #selector(NSResponder.moveUp(_:)): select(selected - 1); return true
        case #selector(NSResponder.cancelOperation(_:)): hide(); return true
        case #selector(NSResponder.insertNewline(_:)):
            // In find mode the bar stays open so Enter again moves to the next match.
            if items.indices.contains(selected) { let it = items[selected]; if !findMode { hide() }; it.run() }
            return true
        default: return false
        }
    }

    private func select(_ i: Int) {
        guard !items.isEmpty else { return }
        selected = (i + items.count) % items.count
        renderRows()
    }

    private func refresh() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        let lq = q.lowercased()
        var out: [Item] = []
        let newTab = newTabMode
        if findMode {
            if !q.isEmpty {
                out.append(Item(title: "Find “\(q)” in page", subtitle: "Enter again for the next match", symbol: "text.magnifyingglass") { [weak self, weak browser] in
                    self?.lastFind = q
                    browser?.find(q)
                })
            }
            items = out
            selected = 0
            renderRows()
            needsLayout = true
            return
        }
        // "history:" and "archive:" list only those, newest or best first.
        for (prefix, archiveOnly) in [("history:", false), ("archive:", true)] where lq.hasPrefix(prefix) {
            let rest = String(q.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            out = archiveOnly ? archiveItems(rest, limit: style.commandBarMaxResults)
                : historyItems(rest, limit: style.commandBarMaxResults, newTab: newTab, skipOpen: false)
            if out.isEmpty {
                out.append(Item(title: archiveOnly ? "Nothing in the archive matches" : "No history matches", subtitle: "", symbol: "questionmark.circle") {})
            }
            items = out
            selected = 0
            renderRows()
            needsLayout = true
            return
        }
        // A command with a word that starts the query goes first, so "reload c" + Enter runs it.
        let commands = browser.commands().filter { lq.isEmpty || $0.title.lowercased().contains(lq) }
        if lq.count >= 2 { out += commands.filter { Self.startsWord($0.title, lq) } }
        if !q.isEmpty {
            let (url, isSearch) = browser.resolveInput(q)
            out.append(Item(title: isSearch ? "Search for “\(q)”" : "Open \(url?.absoluteString ?? q)",
                            subtitle: isSearch ? (url?.host ?? "") : "", symbol: isSearch ? "magnifyingglass" : "globe") { [weak browser] in
                browser?.navigate(q, newTab: newTab)
            })
        }
        // Open tabs across all Spaces.
        for (si, space) in browser.spaces.enumerated() {
            for tab in space.allTabs where !lq.isEmpty && (tab.displayTitle.lowercased().contains(lq) || (tab.url?.absoluteString.lowercased().contains(lq) ?? false)) {
                out.append(Item(title: tab.displayTitle, subtitle: "Switch to Tab · \(space.spec.emoji) \(space.spec.name)", symbol: "square.on.square") { [weak browser] in
                    browser?.switchSpace(to: si); browser?.select(tab)
                })
            }
        }
        // History, then closed tabs.
        if !lq.isEmpty {
            let n = browser.config.int("command-bar-history-results")
            let h = historyItems(q, limit: n, newTab: newTab, skipOpen: true)
            out += h
            out += archiveItems(q, limit: n - h.count)
        }
        // Commands.
        for c in commands where !(lq.count >= 2 && Self.startsWord(c.title, lq)) {
            out.append(c)
        }
        items = Array(out.prefix(style.commandBarMaxResults))
        selected = 0
        renderRows()
        needsLayout = true
    }

    /// The query starts the title or one of its words: "content bl" finds "Turn Content Blocking Off".
    static func startsWord(_ title: String, _ lq: String) -> Bool {
        let t = title.lowercased()
        return t.hasPrefix(lq) || t.contains(" " + lq)
    }

    private static let ago: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    private func spaceLabel(_ name: String) -> String {
        browser.spaces.first { $0.spec.name == name }.map { "\($0.spec.emoji) \(name)" } ?? name
    }

    /// History rows. `skipOpen` leaves out pages already open as tabs (they show as Switch to Tab).
    private func historyItems(_ q: String, limit: Int, newTab: Bool, skipOpen: Bool) -> [Item] {
        guard limit > 0 else { return [] }
        let open = skipOpen ? Set(browser.spaces.flatMap(\.allTabs).compactMap { $0.url?.absoluteString }) : []
        let found = q.isEmpty ? browser.history.recent(limit: limit) : browser.history.search(q, limit: limit + open.count)
        var seen = Set<String>()
        return found.filter { !open.contains($0.url) && seen.insert($0.url).inserted }.prefix(limit).map { e in
            Item(title: e.title.isEmpty ? e.url : e.title,
                 subtitle: "History · \(spaceLabel(e.space)) · \(Self.ago.localizedString(for: e.lastVisit, relativeTo: Date()))",
                 symbol: "clock") { [weak browser] in browser?.navigate(e.url, newTab: newTab) }
        }
    }

    /// Archived tab rows; choosing one reopens it in its Space.
    private func archiveItems(_ q: String, limit: Int) -> [Item] {
        guard limit > 0 else { return [] }
        return browser.archive.search(q, limit: limit).map { a in
            Item(title: a.title.isEmpty ? a.url : a.title,
                 subtitle: "\(a.auto ? "Archived" : "Closed") · \(spaceLabel(a.space)) · \(Self.ago.localizedString(for: a.closedAt, relativeTo: Date()))",
                 symbol: "archivebox") { [weak browser] in browser?.reopen(a) }
        }
    }

    private func renderRows() {
        results.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let accent = browser.theme.accent
        for (i, it) in items.enumerated() {
            let row = CommandRow(item: it, selected: i == selected, accent: accent, style: style, height: rowHeight) { [weak self] in
                self?.hide(); it.run()
            }
            results.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: results.widthAnchor).isActive = true
        }
    }
}

private final class CommandRow: NSView {
    private let run: () -> Void
    init(item: CommandBar.Item, selected: Bool, accent: NSColor, style: UIStyle, height: CGFloat, run: @escaping () -> Void) {
        self.run = run
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = style.liquid ? height / 2.6 : style.rowRadius
        layer?.cornerCurve = .continuous
        // Spotlight: the selected result is filled with the accent color and its text turns white.
        let onAccent = accent.contrastingLabel
        layer?.backgroundColor = selected ? accent.cgColor : nil
        heightAnchor.constraint(equalToConstant: height).isActive = true
        let size = style.font.pointSize
        let icon = NSImageView(image: NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size + 3, weight: .regular)) ?? NSImage())
        icon.contentTintColor = selected ? onAccent : .secondaryLabelColor
        let t = NSTextField(labelWithString: item.title)
        t.font = .systemFont(ofSize: size + 1, weight: .regular)
        t.textColor = selected ? onAccent : .labelColor
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let s = NSTextField(labelWithString: item.subtitle)
        s.font = .systemFont(ofSize: size - 1)
        s.textColor = selected ? onAccent.withAlphaComponent(0.8) : .secondaryLabelColor
        s.lineBreakMode = .byTruncatingTail
        for v in [icon, t, s] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        let pad = (height * 0.36).rounded()
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: (size * 1.6).rounded()),
            t.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: pad * 0.7),
            t.centerYAnchor.constraint(equalTo: centerYAnchor),
            s.leadingAnchor.constraint(greaterThanOrEqualTo: t.trailingAnchor, constant: pad),
            s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            s.centerYAnchor.constraint(equalTo: centerYAnchor),
            s.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.4),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) { run() }
}
