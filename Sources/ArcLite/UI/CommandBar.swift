import AppKit

/// Arc-style command bar: open URLs, search, switch tabs and run commands.
final class CommandBar: NSView, NSTextFieldDelegate {
    struct Item {
        let title: String
        let subtitle: String
        let symbol: String
        let run: () -> Void
    }

    unowned let browser: BrowserController
    private let panel = NSVisualEffectView()
    private let field = NSTextField()
    private let results = NSStackView()
    private var items: [Item] = []
    private var selected = 0
    /// true = opening a new tab; false = changing the current tab.
    private var newTabMode = true

    init(browser: BrowserController) {
        self.browser = browser
        super.init(frame: .zero)
        panel.material = .hudWindow
        panel.blendingMode = .withinWindow
        panel.state = .active
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 14
        panel.layer?.masksToBounds = true
        addSubview(panel)

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 20)
        field.placeholderString = "Search, enter a URL, or type a command"
        field.delegate = self
        results.orientation = .vertical
        results.alignment = .leading
        results.spacing = 2
        for v in [field, results] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(v) }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: panel.topAnchor, constant: 16),
            field.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 18),
            field.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -18),
            results.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            results.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 8),
            results.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -8),
        ])
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = min(640, bounds.width - 40)
        let h = 70 + CGFloat(min(items.count, 8)) * 36
        panel.frame = NSRect(x: (bounds.width - w) / 2, y: bounds.height - h - bounds.height * 0.18, width: w, height: h)
    }

    // Click outside the panel closes the bar.
    override func mouseDown(with event: NSEvent) {
        if !panel.frame.contains(convert(event.locationInWindow, from: nil)) { hide() }
    }

    var isOpen: Bool { !isHidden }

    func show(newTab: Bool, text: String = "") {
        newTabMode = newTab
        isHidden = false
        field.stringValue = text
        refresh()
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    func hide() {
        isHidden = true
        window?.makeFirstResponder(browser.activeTab?.webView)
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): select(selected + 1); return true
        case #selector(NSResponder.moveUp(_:)): select(selected - 1); return true
        case #selector(NSResponder.cancelOperation(_:)): hide(); return true
        case #selector(NSResponder.insertNewline(_:)):
            if items.indices.contains(selected) { let it = items[selected]; hide(); it.run() }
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
                out.append(Item(title: tab.displayTitle, subtitle: "Switch to tab · \(space.spec.emoji) \(space.spec.name)", symbol: "square.on.square") { [weak browser] in
                    browser?.switchSpace(to: si); browser?.select(tab)
                })
            }
        }
        // Commands.
        for c in browser.commands() where lq.isEmpty || c.title.lowercased().contains(lq) {
            out.append(c)
        }
        items = Array(out.prefix(8))
        selected = 0
        renderRows()
        needsLayout = true
    }

    private func renderRows() {
        results.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, it) in items.enumerated() {
            let row = CommandRow(item: it, selected: i == selected, accent: browser.theme.accent) { [weak self] in
                self?.hide(); it.run()
            }
            results.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: results.widthAnchor).isActive = true
        }
    }
}

private final class CommandRow: NSView {
    private let run: () -> Void
    init(item: CommandBar.Item, selected: Bool, accent: NSColor, run: @escaping () -> Void) {
        self.run = run
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = selected ? accent.withAlphaComponent(0.35).cgColor : nil
        heightAnchor.constraint(equalToConstant: 34).isActive = true
        let icon = NSImageView(image: NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil) ?? NSImage())
        let t = NSTextField(labelWithString: item.title)
        t.font = .systemFont(ofSize: 14)
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let s = NSTextField(labelWithString: item.subtitle)
        s.font = .systemFont(ofSize: 12)
        s.textColor = .secondaryLabelColor
        s.lineBreakMode = .byTruncatingTail
        for v in [icon, t, s] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            t.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            t.centerYAnchor.constraint(equalTo: centerYAnchor),
            s.leadingAnchor.constraint(greaterThanOrEqualTo: t.trailingAnchor, constant: 10),
            s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            s.centerYAnchor.constraint(equalTo: centerYAnchor),
            s.widthAnchor.constraint(lessThanOrEqualToConstant: 220),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) { run() }
}
