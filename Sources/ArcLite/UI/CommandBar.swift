import AppKit

/// Spotlight style command bar: open URLs, search, switch tabs and run commands.
final class CommandBar: NSView, NSTextFieldDelegate {
    struct Item {
        let title: String
        let subtitle: String
        let icon: String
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
    private let resultsScroll = NSScrollView()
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
        searchIcon.image = Icon.image("search")
        searchIcon.contentTintColor = .secondaryLabelColor
        divider.wantsLayer = true
        results.orientation = .vertical
        results.alignment = .leading
        results.spacing = 0
        resultsScroll.drawsBackground = false
        resultsScroll.hasVerticalScroller = true
        resultsScroll.autohidesScrollers = true
        resultsScroll.scrollerStyle = .overlay
        resultsScroll.automaticallyAdjustsContentInsets = false
        resultsScroll.documentView = results
        for v in [searchIcon, field, divider, resultsScroll] as [NSView] { surface.content.addSubview(v) }
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private var fieldHeight: CGFloat { (style.font.pointSize * 4.3).rounded() }
    private var rowHeight: CGFloat { (style.font.pointSize * 3.1).rounded() }

    override func layout() {
        super.layout()
        let w = min(style.commandBarWidth, bounds.width - 40)
        let rowsH = items.isEmpty ? 0 : CGFloat(items.count) * rowHeight + 13
        // Spotlight sits a little above the vertical middle; in a short window the results scroll.
        let top = bounds.height * 0.2
        let h = max(fieldHeight, min(fieldHeight + rowsH, bounds.height - top - 16))
        panel.frame = NSRect(x: ((bounds.width - w) / 2).rounded(), y: (bounds.height - top - h).rounded(), width: w, height: h)
        surface.frame = panel.bounds
        // Lay out for the panel's new size. The glass view resizes its content view later (by
        // constraints), so reading content.bounds here gives the old size: when the bar grew with more
        // results, the field and rows were placed for the short bar and ended up hidden.
        let c = NSRect(origin: .zero, size: panel.bounds.size)
        if surface.content.frame.size != c.size { surface.content.setFrameSize(c.size) }
        let iconSize = (style.font.pointSize * 1.6).rounded()
        let pad = (fieldHeight - iconSize) / 2
        searchIcon.frame = NSRect(x: pad, y: c.height - fieldHeight / 2 - iconSize / 2, width: iconSize, height: iconSize)
        let fh = field.intrinsicContentSize.height
        field.frame = NSRect(x: searchIcon.frame.maxX + pad * 0.55, y: c.height - fieldHeight / 2 - fh / 2,
                             width: c.width - searchIcon.frame.maxX - pad * 1.3, height: fh)
        divider.frame = NSRect(x: 0, y: c.height - fieldHeight, width: c.width, height: 1)
        divider.isHidden = items.isEmpty
        resultsScroll.frame = NSRect(x: 6, y: 6, width: c.width - 12, height: max(0, c.height - fieldHeight - 7))
        results.frame = NSRect(x: 0, y: 0, width: resultsScroll.contentSize.width, height: CGFloat(items.count) * rowHeight)
        scrollSelectionIntoView()
    }

    // Click outside the panel closes the bar.
    override func mouseDown(with event: NSEvent) {
        if !panel.frame.contains(convert(event.locationInWindow, from: nil)) { hide() }
    }

    /// Open as far as the user is concerned; false as soon as hide() starts, before the fade ends,
    /// so the page a command shows takes the keyboard.
    private(set) var isOpen = false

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
        isOpen = true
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
            if style.moves { panel.layer?.transform = CATransform3DMakeTranslation(0, 10, 0) }
            style.animate { [self] in
                panel.animator().alphaValue = 1
                panel.layer?.transform = CATransform3DIdentity
            }
        }
    }

    /// Opens the bar and types `text` a character at a time, like a person (--type-in-command-bar).
    func debugType(_ text: String) {
        show(newTab: true)
        if text.hasSuffix("\n") {
            // A trailing newline presses Enter after typing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08 * Double(text.count + 3)) { [self] in
                if items.indices.contains(selected) { let it = items[selected]; hide(); it.run() }
            }
        }
        let text = text.trimmingCharacters(in: .newlines)
        for (i, _) in text.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08 * Double(i + 1)) { [self] in
                field.stringValue = String(text.prefix(i + 1))
                refresh()
            }
        }
    }

    func hide() {
        guard isOpen else { return }
        isOpen = false
        host.restoreContentFocus()
        let gen = generation
        style.animate({ [self] in panel.animator().alphaValue = 0 }) { [weak self] in
            guard let self, self.generation == gen else { return }
            self.isHidden = true
            self.panel.alphaValue = 1
            // Drop the results so closed tabs are not kept alive by a hidden bar.
            self.items = []
            self.results.arrangedSubviews.forEach { $0.removeFromSuperview() }
        }
    }

    private func applyStyle() {
        let theme = browser.theme
        let r = style.liquid ? fieldHeight / 2 : style.panelRadius
        surface.configure(style: style, radius: r, material: .popover)
        appearance = NSAppearance(named: theme.dark ? .darkAqua : .aqua)
        field.font = .systemFont(ofSize: (style.font.pointSize * 1.7).rounded(), weight: .regular)
        field.textColor = .labelColor
        searchIcon.image = Icon.image("search", size: (style.font.pointSize * 1.45).rounded() + 3)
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
        scrollSelectionIntoView()
    }

    private func scrollSelectionIntoView() {
        guard results.arrangedSubviews.indices.contains(selected) else { return }
        let r = NSRect(x: 0, y: CGFloat(selected) * rowHeight, width: 1, height: rowHeight)
        results.scrollToVisible(r)
    }

    private var loadingShortcuts = false

    private func refresh(shortcutLoadFailed: Bool = false) {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        let lq = q.lowercased()
        var out: [Item] = []
        let newTab = newTabMode
        if findMode {
            if !q.isEmpty {
                out.append(Item(title: "Find “\(q)” in page", subtitle: "Enter again for the next match", icon: "find") { [weak self, weak browser] in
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
        // "Run Shortcut <name>" lists matching macOS Shortcuts.
        if let name = ShortcutRunner.query(from: q) {
            let shortcuts: [Item]
            if shortcutLoadFailed {
                shortcuts = [Item(title: "Couldn’t load shortcuts", subtitle: "Edit your query to retry", icon: "help") {}]
            } else if !loadingShortcuts, let names = ShortcutRunner.list(completion: { [weak self] success in
                guard let self else { return }
                self.loadingShortcuts = false
                guard !self.isHidden, !self.findMode, ShortcutRunner.query(from: self.field.stringValue) != nil else { return }
                self.refresh(shortcutLoadFailed: !success)
            }) {
                shortcuts = shortcutItems(name, names: names, limit: style.commandBarMaxResults)
            } else {
                loadingShortcuts = true
                shortcuts = [Item(title: "Loading shortcuts…", subtitle: "", icon: "code") {}]
            }
            items = shortcuts
            selected = 0
            renderRows()
            needsLayout = true
            return
        }
        // "history:" and "archive:" list only those, newest or best first.
        for (prefix, archiveOnly) in [("history:", false), ("archive:", true)] where lq.hasPrefix(prefix) {
            let rest = String(q.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            out = archiveOnly ? archiveItems(rest, limit: style.commandBarMaxResults).items
                : historyItems(rest, limit: style.commandBarMaxResults, newTab: newTab, skipOpen: false).items
            if out.isEmpty {
                out.append(Item(title: archiveOnly ? "Nothing in the archive matches" : "No history matches", subtitle: "", icon: "help") {})
            }
            items = out
            selected = 0
            renderRows()
            needsLayout = true
            return
        }
        // "> query" lists only commands.
        if lq.hasPrefix(">") {
            let rest = String(lq.dropFirst()).trimmingCharacters(in: .whitespaces)
            out = browser.commands().filter { rest.isEmpty || $0.title.lowercased().contains(rest) }
            out.sort { Self.startsWord($0.title, rest) && !Self.startsWord($1.title, rest) }
            items = Array(out.prefix(style.commandBarMaxResults))
            selected = 0
            renderRows()
            needsLayout = true
            return
        }
        // Enter opens or searches what was typed, unless it names a command exactly. Commands with a
        // word that starts the query come right after, so "reload c", Down, Enter runs Reload Config.
        let commands = browser.commands().filter { lq.isEmpty || $0.title.lowercased().contains(lq) }
        let exact = commands.filter { $0.title.lowercased() == lq }
        let promoted = lq.count >= 2 ? commands.filter { Self.startsWord($0.title, lq) && $0.title.lowercased() != lq } : []
        out += exact
        if !q.isEmpty {
            let (url, isSearch) = browser.resolveInput(q)
            let site = browser.searchSite(q)
            let title: String
            if let site, isSearch, !site.query.isEmpty { title = "Search \(site.title) for “\(site.query)”" }
            else if let site, !isSearch, site.query.isEmpty, url?.isFileURL == false { title = "Open \(site.title)" }
            else { title = isSearch ? "Search for “\(q)”" : "Open \(url?.absoluteString ?? q)" }
            let navigation = Item(title: title,
                            subtitle: isSearch ? (url?.host ?? "") : (site != nil ? (url?.host ?? "") : ""),
                            icon: isSearch ? "search" : "globe") { [weak browser] in
                browser?.navigate(q, newTab: newTab || Self.commandHeld)
            }
            out += CommandBarOrdering.rows(for: q, navigation: navigation, smart: smartItems(q))
        }
        out += promoted
        // Open tabs across all Spaces.
        var shownURLs = Set<String>()
        for (si, space) in browser.spaces.enumerated() {
            for tab in space.allTabs where !lq.isEmpty && (tab.displayTitle.lowercased().contains(lq) || (tab.url?.absoluteString.lowercased().contains(lq) ?? false)) {
                if let u = tab.url?.absoluteString { shownURLs.insert(u) }
                out.append(Item(title: tab.displayTitle, subtitle: "Switch to tab in \(space.spec.name)", icon: "tabs") { [weak browser] in
                    browser?.switchSpace(to: si); browser?.select(tab)
                })
            }
        }
        // History, then closed tabs.
        if !lq.isEmpty {
            let n = browser.config.int("command-bar-history-results")
            let h = historyItems(q, limit: n, newTab: newTab, skipOpen: true)
            out += h.items
            shownURLs.formUnion(h.urls)
            let a = archiveItems(q, limit: n - h.items.count)
            out += a.items
            shownURLs.formUnion(a.urls)
            out += pageIndexItems(q, excluding: shownURLs, limit: n, newTab: newTab)
        }
        // Commands.
        for c in commands where !exact.contains(where: { $0.title == c.title }) && !promoted.contains(where: { $0.title == c.title }) {
            out.append(c)
        }
        items = Array(out.prefix(style.commandBarMaxResults))
        selected = 0
        renderRows()
        needsLayout = true
    }

    /// Cmd-Enter (or Cmd-click) opens the result in a new tab.
    static var commandHeld: Bool { NSEvent.modifierFlags.contains(.command) }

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

    /// History rows. `skipOpen` leaves out pages already open as tabs (they show as Switch to Tab).
    private func historyItems(_ q: String, limit: Int, newTab: Bool, skipOpen: Bool) -> (items: [Item], urls: Set<String>) {
        guard limit > 0 else { return ([], []) }
        let open = skipOpen ? Set(browser.spaces.flatMap(\.allTabs).compactMap { $0.url?.absoluteString }) : []
        let found = q.isEmpty ? browser.history.recent(limit: limit) : browser.history.search(q, limit: limit + open.count)
        var seen = Set<String>()
        let rows = Array(found.filter { !open.contains($0.url) && seen.insert($0.url).inserted }.prefix(limit))
        let items = rows.map { e in
            Item(title: e.title.isEmpty ? e.url : e.title,
                 subtitle: "History · \(e.space) · \(Self.ago.localizedString(for: e.lastVisit, relativeTo: Date()))",
                 icon: "clock") { [weak browser] in browser?.navigate(e.url, newTab: newTab || Self.commandHeld) }
        }
        return (items, Set(rows.map(\.url)))
    }

    /// Archived tab rows; choosing one reopens it in its Space.
    private func archiveItems(_ q: String, limit: Int) -> (items: [Item], urls: Set<String>) {
        guard limit > 0 else { return ([], []) }
        let rows = browser.archive.search(q, limit: limit)
        let items = rows.map { a in
            Item(title: a.title.isEmpty ? a.url : a.title,
                 subtitle: "\(a.auto ? "Archived" : "Closed") · \(a.space) · \(Self.ago.localizedString(for: a.closedAt, relativeTo: Date()))",
                 icon: "archive") { [weak browser] in browser?.reopen(a) }
        }
        return (items, Set(rows.map(\.url)))
    }

    /// On-device page-index matches: full-text hits with a snippet, ranked and deduped by
    /// PageSearchRanking so pages already shown as tabs/history/archive rows aren't repeated.
    private func pageIndexItems(_ q: String, excluding shown: Set<String>, limit: Int, newTab: Bool) -> [Item] {
        guard limit > 0 else { return [] }
        let matches = browser.pageIndex.search(q, limit: limit + shown.count)
        let rows = PageSearchRanking.merge(matches: matches, excluding: shown, limit: limit)
        return rows.map { row in
            Item(title: row.title, subtitle: row.snippet, icon: "clock") { [weak browser] in
                browser?.navigate(row.url, newTab: newTab || Self.commandHeld)
            }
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
        let icon = NSImageView(image: Icon.image(item.icon, size: size + 5))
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

