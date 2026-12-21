import AppKit

/// Sidebar: toolbar buttons next to the window buttons, address field, Space title,
/// pinned and Today tabs, Space switcher. Metrics follow the Safari and Finder sidebars.
final class SidebarView: NSView {
    unowned let host: BrowserWindow
    var browser: BrowserController { host.browser }
    let glass = GlassView()
    let addressBar = AddressBar()
    /// The address text field (BrowserController checks whether it is being edited).
    var address: NSTextField { addressBar.field }
    private let spaceTitle = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let list = FlippedStack()
    private let switcher = NSStackView()
    /// The background tab playing audio (see MiniPlayer); hidden when there is none.
    let miniPlayer: MiniPlayerRow
    /// Scrolls the switcher sideways when there are more Spaces than fit.
    private let switcherScroll = NSScrollView()
    private var sidebarButton: ToolbarButton!
    private var backButton: ToolbarButton!
    private var forwardButton: ToolbarButton!
    private var reloadButton: ToolbarButton!
    private var leftGroup: ToolbarGroup!
    private var navGroup: ToolbarGroup!
    private var rows: [UUID: TabRow] = [:]
    private var folderRows: [UUID: FolderRow] = [:]
    private var favoritesRow: FavoritesGridRow?
    private var style = UIStyle.current
    /// The "Pinned" label and the "New Tab" row, which are also drop targets.
    private var pinnedHeader: NSView?
    private var newTabRow: NSView?
    /// True while something is dragged over the sidebar: the Pinned section shows even when empty.
    private var dragActive = false
    private let dropLine = NSView()
    private weak var dropFolder: FolderRow?

    /// Set by the browser on layout: height of the title bar and right edge of the window buttons
    /// (0 when there are none, e.g. full screen or sidebar on the right).
    var titlebarHeight: CGFloat = 52 { didSet { if titlebarHeight != oldValue { needsLayout = true } } }
    var trafficLightsMaxX: CGFloat = 0 { didSet { if trafficLightsMaxX != oldValue { needsLayout = true } } }

    /// The Space this sidebar shows.
    var space: Space { host.activeSpace }

    init(host: BrowserWindow) {
        self.host = host
        self.miniPlayer = MiniPlayerRow(host: host)
        super.init(frame: .zero)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)

        sidebarButton = ToolbarButton(icon: "sidebar-left", label: "Toggle Sidebar", target: self, action: #selector(toggleSidebar))
        backButton = ToolbarButton(icon: "back", label: "Back", target: self, action: #selector(goBack))
        forwardButton = ToolbarButton(icon: "forward", label: "Forward", target: self, action: #selector(goForward))
        reloadButton = ToolbarButton(icon: "reload", label: "Reload", target: self, action: #selector(reload))
        leftGroup = ToolbarGroup([sidebarButton])
        navGroup = ToolbarGroup([backButton, forwardButton, reloadButton])

        addressBar.onSubmit = { [weak self] text in
            guard let self else { return }
            // Cmd-Enter opens a new tab.
            self.browser.navigate(text, newTab: self.host.activeTab == nil || CommandBar.commandHeld)
            self.host.restoreContentFocus()
        }
        addressBar.onEndEditing = { [weak self] in self?.updateAddress() }
        addressBar.onCancel = { [weak self] in self?.host.restoreContentFocus() }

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
        dropLine.wantsLayer = true
        dropLine.layer?.cornerRadius = 1
        dropLine.isHidden = true

        switcher.orientation = .horizontal
        switcher.spacing = 6
        switcherScroll.drawsBackground = false
        switcherScroll.hasHorizontalScroller = false
        switcherScroll.hasVerticalScroller = false
        switcherScroll.verticalScrollElasticity = .none
        switcherScroll.automaticallyAdjustsContentInsets = false
        switcherScroll.documentView = switcher

        miniPlayer.isHidden = true
        for v in [leftGroup!, navGroup!, addressBar, spaceTitle, scroll, miniPlayer, switcherScroll] as [NSView] { addSubview(v) }
        list.addSubview(dropLine)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        registerForDraggedTypes([.sidebarItem, .URL])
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
        let vw = min(sw, max(0, w - pad))
        switcherScroll.frame = NSRect(x: ((w - vw) / 2).rounded(), y: bottom, width: vw, height: h)
        switcher.frame = NSRect(x: 0, y: 0, width: sw, height: h)
        if sw > vw, let b = switcher.arrangedSubviews.first(where: { ($0 as? SpaceButton)?.tag == host.spaceIndex }) {
            switcher.layoutSubtreeIfNeeded()
            b.scrollToVisible(b.bounds.insetBy(dx: -8, dy: 0))
        }
        // The mini-player sits between the tab list and the Space switcher while a background tab plays.
        var listBottom = bottom - pad / 2
        if miniPlayer.isHidden {
            miniPlayer.frame = .zero
        } else {
            let ph = miniPlayer.preferredHeight
            miniPlayer.frame = NSRect(x: pad, y: bottom - pad / 2 - ph, width: w - 2 * pad, height: ph)
            listBottom = miniPlayer.frame.minY - (pad / 3).rounded()
        }
        scroll.frame = NSRect(x: pad / 2, y: y, width: w - pad, height: max(0, listBottom - y))
    }

    @objc private func toggleSidebar() { browser.perform("toggle-sidebar") }
    @objc private func goBack() { browser.perform("back") }
    @objc private func goForward() { browser.perform("forward") }
    @objc private func reload() { browser.perform("reload") }

    func focusAddress() { addressBar.focus() }

    func updateAddress() {
        addressBar.show(url: host.activeTab?.url)
        backButton.isEnabled = host.activeTab?.webView?.canGoBack ?? false
        forwardButton.isEnabled = host.activeTab?.webView?.canGoForward ?? false
    }

    var uiFont: NSFont { style.font }

    /// Brings everything up to date with the browser state. Rows are reused per tab and folder, so
    /// hover state and a folder rename in progress survive title and favicon updates.
    func rebuild() {
        style = UIStyle.current
        let theme = browser.theme
        let c = browser.config
        let space = self.space
        let spaceColor = host.spaceColor
        let selected = host.selectedID(in: space)

        glass.apply(config: c, theme: theme, spaceColor: spaceColor)
        addressBar.apply(style: style, theme: theme)
        let right = c.string("sidebar-position") == "right"
        sidebarButton.icon = right ? "sidebar-right" : "sidebar-left"
        leftGroup.apply(style: style, theme: theme)
        navGroup.apply(style: style, theme: theme)
        dropLine.layer?.backgroundColor = spaceColor.cgColor

        let titleColor = Contrast.ensure(spaceColor, on: theme.background, ratio: c.cgFloat("min-text-contrast"))
        let titleFont = style.spaceTitleFont
        let mark = NSTextAttachment()
        let markSize = (titleFont.pointSize * 1.1).rounded()
        mark.image = SpaceIcon.image(for: space.spec, size: markSize, color: titleColor)
        mark.bounds = NSRect(x: 0, y: (titleFont.capHeight - markSize) / 2, width: markSize, height: markSize)
        let title = NSMutableAttributedString(attachment: mark)
        title.append(NSAttributedString(string: "  " + space.spec.name, attributes: [.font: titleFont, .foregroundColor: titleColor]))
        spaceTitle.attributedStringValue = title
        spaceTitle.setAccessibilityLabel(space.spec.name)

        // Rows, reused by tab and folder id.
        let alive = Set(space.allTabs.map(\.id))
        rows = rows.filter { alive.contains($0.key) }
        let aliveFolders = Set(space.root.folders.map(\.id))
        folderRows = folderRows.filter { aliveFolders.contains($0.key) }
        func row(_ tab: Tab, depth: Int) -> TabRow {
            let r = rows[tab.id] ?? TabRow(tab: tab, host: host)
            rows[tab.id] = r
            r.update(style: style, theme: theme, active: tab.id == selected, accent: spaceColor, depth: depth)
            return r
        }
        var views: [NSView] = []
        let favorites = space.isPrivate ? [] : FavoritesStore.shared.favorites(for: space.spec.name)
        if favorites.isEmpty {
            favoritesRow = nil
        } else {
            let grid = FavoritesGridRow(host: host, favorites: favorites, style: style, theme: theme)
            favoritesRow = grid
            views.append(grid)
        }
        // A collapsed folder still shows its selected tab, like Arc.
        func addPinned(_ folder: Folder, depth: Int, hidden: Bool) {
            for item in folder.items {
                switch item {
                case .tab(let t):
                    if !hidden || t.id == selected { views.append(row(t, depth: depth)) }
                case .folder(let f):
                    if !hidden {
                        let r = folderRows[f.id] ?? FolderRow(folder: f, host: host)
                        folderRows[f.id] = r
                        r.update(style: style, theme: theme, depth: depth)
                        views.append(r)
                    }
                    addPinned(f, depth: depth + 1, hidden: hidden || f.collapsed)
                }
            }
        }
        pinnedHeader = nil
        if !space.root.items.isEmpty || (dragActive && !space.isPrivate) {
            let header = sectionLabel("Pinned", theme: theme)
            pinnedHeader = header
            views.append(header)
            addPinned(space.root, depth: 0, hidden: false)
            views.append(SeparatorRow(color: theme.foreground.withAlphaComponent(theme.dark ? 0.14 : 0.10), inset: style.sidebarPadding))
        }
        let newTab = ActionRow(title: "New Tab", icon: "plus", style: style, color: theme.secondaryForeground) { [weak browser] in
            browser?.perform("new-tab")
        }
        newTabRow = newTab
        views.append(newTab)
        views += space.today.reversed().map { row($0, depth: 0) }

        // Tab and folder rows are reused; the small decoration rows are rebuilt so their colors follow the theme.
        // Rows that stay keep their place in the stack, so a folder being renamed keeps its editor
        // when another tab opens or closes.
        let keep = Set(views.map(ObjectIdentifier.init))
        list.arrangedSubviews.filter { !($0 is TabRow || $0 is FolderRow) || !keep.contains(ObjectIdentifier($0)) }
            .forEach { $0.removeFromSuperview() }
        for (i, v) in views.enumerated() {
            if v.superview === list, list.arrangedSubviews.firstIndex(of: v) == i { continue }
            v.removeFromSuperview()
            list.insertArrangedSubview(v, at: min(i, list.arrangedSubviews.count))
            v.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }

        switcher.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if space.isPrivate {
            // A Private window shows one indicator instead of the Space switcher: it cannot switch.
            switcher.addArrangedSubview(SpaceButton(space: space, index: -1, active: true, color: spaceColor,
                                                    theme: theme, style: style, host: host))
        } else {
            for (i, s) in browser.spaces.enumerated() {
                let b = SpaceButton(space: s, index: i, active: i == host.spaceIndex, color: theme.spaceColor(i),
                                    theme: theme, style: style, host: host)
                switcher.addArrangedSubview(b)
            }
        }
        let playing = browser.miniPlayerTab(for: host)
        miniPlayer.isHidden = playing == nil
        if let playing { miniPlayer.update(tab: playing, playing: browser.miniPlayerIsPlaying, style: style, theme: theme, accent: spaceColor) }
        updateAddress()
        needsLayout = true
    }

    /// Starts editing a folder's name in place (a new folder, or Rename Folder).
    func beginRename(_ folder: Folder) {
        // Open the folders around it so its row is on screen.
        var cur = folder.id
        while let (p, _) = space.root.parent(of: cur), p !== space.root { p.collapsed = false; cur = p.id }
        rebuild()
        layoutSubtreeIfNeeded()
        guard let r = folderRows[folder.id] else { return }
        r.scrollToVisible(r.bounds)
        r.beginRename()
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

    // MARK: Menu (empty area)

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: "New Tab", action: #selector(newTabFromMenu), keyEquivalent: "").target = self
        if !space.isPrivate { m.addItem(withTitle: "New Folder", action: #selector(newFolderFromMenu), keyEquivalent: "").target = self }
        return m
    }

    @objc private func newTabFromMenu() { browser.perform("new-tab") }
    @objc private func newFolderFromMenu() { guard !space.isPrivate else { return }; browser.newFolder(in: space) }

    // MARK: Drop target

    /// Where a drop at `p` (list coordinates) lands, where to draw the insertion line, and which
    /// folder row to highlight. nil = not a valid place for that item.
    private func dropTarget(at p: NSPoint, item: UUID?) -> (place: DropPlace, lineY: CGFloat?, depth: Int, folder: FolderRow?)? {
        let space = self.space
        let draggedFolder = item.flatMap { space.root.folder($0) }.flatMap { $0 === space.root ? nil : $0 }
        func pinnedSpot(beside id: UUID, after: Bool, y: CGFloat) -> (DropPlace, CGFloat?, Int, FolderRow?)? {
            guard let (f, i) = space.root.parent(of: id) else { return nil }
            if let d = draggedFolder, d.folder(f.id) != nil { return nil }
            return (.pinned(folder: f === space.root ? nil : f.id, index: after ? i + 1 : i), y, space.depth(of: id), nil)
        }
        let views = list.arrangedSubviews
        guard let v = views.first(where: { p.y < $0.frame.maxY }) else {
            return draggedFolder == nil ? (.today(index: space.today.count), views.last?.frame.maxY, 0, nil) : nil
        }
        let f = v.frame
        let after = p.y > f.midY
        switch v {
        case let r as TabRow where r.tab.pinned:
            return pinnedSpot(beside: r.tab.id, after: after, y: after ? f.maxY : f.minY)
        case let r as TabRow:
            guard draggedFolder == nil, let i = Array(space.today.reversed()).firstIndex(where: { $0 === r.tab }) else { return nil }
            return (.today(index: after ? i + 1 : i), after ? f.maxY : f.minY, 0, nil)
        case let r as FolderRow:
            let folder = r.folder
            if let d = draggedFolder, d.folder(folder.id) != nil { return nil }
            let rel = (p.y - f.minY) / max(f.height, 1)
            if rel < 0.25 { return pinnedSpot(beside: folder.id, after: false, y: f.minY) }
            if rel > 0.75 && (folder.collapsed || folder.items.isEmpty) { return pinnedSpot(beside: folder.id, after: true, y: f.maxY) }
            if rel > 0.75 { return (.pinned(folder: folder.id, index: 0), f.maxY, r.depth + 1, nil) }
            return (.pinned(folder: folder.id, index: folder.items.count), nil, 0, r)
        default:
            if v === pinnedHeader { return (.pinned(folder: nil, index: 0), f.maxY, 0, nil) }
            if v === newTabRow || pinnedHeader == nil || v.frame.minY > (newTabRow?.frame.minY ?? 0) {
                return draggedFolder == nil ? (.today(index: 0), f.maxY, 0, nil) : nil
            }
            // The separator under the pinned tabs: the end of the pinned root.
            return (.pinned(folder: nil, index: space.root.items.count), f.minY, 0, nil)
        }
    }

    private func draggedItem(_ info: NSDraggingInfo) -> UUID? {
        info.draggingPasteboard.string(forType: .sidebarItem).flatMap(UUID.init(uuidString:))
    }

    /// Drops land in the tab list only; the toolbar, address field and Space buttons above and below
    /// it are not places in the list.
    private func overList(_ info: NSDraggingInfo) -> Bool {
        scroll.frame.contains(convert(info.draggingLocation, from: nil))
    }

    private func updateDrop(_ info: NSDraggingInfo) -> NSDragOperation {
        guard overList(info) else {
            dropLine.isHidden = true
            dropFolder?.dropHighlight = false
            dropFolder = nil
            return []
        }
        if !dragActive { dragActive = true; rebuild(); layoutSubtreeIfNeeded() }
        autoscroll(info)
        let p = list.convert(info.draggingLocation, from: nil)
        let item = draggedItem(info)
        let target = dropTarget(at: p, item: item)
        dropFolder?.dropHighlight = false
        dropFolder = target?.folder
        dropFolder?.dropHighlight = true
        if let t = target, let y = t.lineY {
            let x = style.sidebarPadding / 2 + CGFloat(min(t.depth, 4)) * (style.iconSize + 4)
            dropLine.frame = NSRect(x: x, y: y - 1, width: max(0, list.bounds.width - x - style.sidebarPadding / 2), height: 2)
            dropLine.isHidden = false
        } else {
            dropLine.isHidden = true
        }
        guard target != nil else { return [] }
        return item != nil ? .move : .copy
    }

    /// Scrolls the tab list when a drag nears its top or bottom edge.
    private func autoscroll(_ info: NSDraggingInfo) {
        let p = scroll.convert(info.draggingLocation, from: nil)
        let edge: CGFloat = 24
        let clip = scroll.contentView
        var origin = clip.bounds.origin
        if p.y < edge { origin.y -= 8 } else if p.y > scroll.bounds.height - edge { origin.y += 8 } else { return }
        origin.y = min(max(0, origin.y), max(0, list.frame.height - clip.bounds.height))
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }

    private func endDrag() {
        dropLine.isHidden = true
        dropFolder?.dropHighlight = false
        dropFolder = nil
        if dragActive { dragActive = false; rebuild() }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrop(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrop(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { endDrag() }
    override func draggingEnded(_ sender: NSDraggingInfo) { endDrag() }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let p = list.convert(sender.draggingLocation, from: nil)
        let item = draggedItem(sender)
        guard overList(sender), let target = dropTarget(at: p, item: item) else { endDrag(); return false }
        let space = self.space
        endDrag()
        if let item {
            browser.moveItem(item, to: target.place, in: space)
        } else if let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
            // Links dragged in from a page or another app open where they were dropped.
            for u in urls.reversed() where ["http", "https", "file"].contains(u.scheme?.lowercased() ?? "") {
                browser.openTab(url: u, at: target.place, in: space)
            }
        } else {
            return false
        }
        return true
    }
}

extension NSPasteboard.PasteboardType {
    /// A tab or folder dragged in the sidebar: its id.
    static let sidebarItem = NSPasteboard.PasteboardType("dev.arclite.sidebar-item")
}

/// Space switcher button: the Space icon in a circle filled with the Space color when active.
/// A tab dropped on it moves to that Space.
final class SpaceButton: NSButton {
    private unowned let host: BrowserWindow
    private var browser: BrowserController { host.browser }
    private var hovering = false { didSet { update() } }
    private let active: Bool
    private let color: NSColor
    private let theme: ResolvedTheme

    init(space: Space, index: Int, active: Bool, color: NSColor, theme: ResolvedTheme, style: UIStyle, host: BrowserWindow) {
        self.host = host
        self.active = active
        self.color = color
        self.theme = theme
        super.init(frame: .zero)
        title = ""
        image = SpaceIcon.image(for: space.spec, size: (style.font.pointSize + 3).rounded(), color: theme.foreground)
        imagePosition = .imageOnly
        tag = index
        toolTip = index < 0 ? space.spec.name : "\(space.spec.name) (⌃\(index + 1))"
        target = self
        action = #selector(clicked)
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
        registerForDraggedTypes([.sidebarItem, .URL])
        update()
    }

    @objc private func clicked() { guard tag >= 0 else { return }; browser.switchSpace(to: tag, in: host) }

    private func droppedTab(_ info: NSDraggingInfo) -> Tab? {
        guard let id = info.draggingPasteboard.string(forType: .sidebarItem).flatMap(UUID.init(uuidString:)) else { return nil }
        return browser.allSpaces.flatMap(\.allTabs).first { $0.id == id }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // The Private indicator (tag -1) is not a drop target.
        guard tag >= 0 else { return [] }
        let tab = droppedTab(sender)
        // A Private tab never moves into a normal Space.
        if let tab, browser.spaceOf(tab)?.isPrivate == true { return [] }
        let isURL = tab == nil && sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self])
        // Folders and tabs already in this Space have nothing to do here.
        guard isURL || (tab != nil && browser.spaces.firstIndex(where: { $0.allTabs.contains { $0 === tab } }) != tag) else { return [] }
        hovering = true
        return tab != nil ? .move : .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { hovering = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        hovering = false
        guard tag >= 0 else { return false }
        if let t = droppedTab(sender) { browser.move(t, toSpace: tag); return true }
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty else { return false }
        for u in urls where ["http", "https", "file"].contains(u.scheme?.lowercased() ?? "") {
            browser.openTab(url: u, in: browser.spaces[tag], select: false)
        }
        return true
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

/// A sidebar row that can be dragged (a tab or a folder). Click actions run on mouse up, so a drag
/// never selects or toggles anything.
class DraggableRow: NSView, NSDraggingSource {
    unowned let host: BrowserWindow
    var browser: BrowserController { host.browser }
    private var downPoint: NSPoint?
    private var dragging = false

    init(host: BrowserWindow) {
        self.host = host
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The tab or folder id written to the pasteboard.
    var dragID: UUID { fatalError("subclass") }
    /// Also written, so a tab dropped in another app is its link.
    var dragURL: URL? { nil }
    func clicked(count: Int) {}

    override var mouseDownCanMoveWindow: Bool { false }

    /// Clicks on the icon and title belong to the row; the close button and a name being edited keep theirs.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let v = super.hitTest(point) else { return nil }
        return v is NSButton || v is NSTextView || (v as? NSTextField)?.isEditable == true ? v : self
    }

    override func mouseDown(with event: NSEvent) {
        downPoint = event.locationInWindow
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragging, let d = downPoint, hypot(event.locationInWindow.x - d.x, event.locationInWindow.y - d.y) > 4 else { return }
        dragging = true
        let item = NSPasteboardItem()
        item.setString(dragID.uuidString, forType: .sidebarItem)
        if let u = dragURL {
            item.setString(u.absoluteString, forType: .URL)
            item.setString(u.absoluteString, forType: .string)
        }
        let di = NSDraggingItem(pasteboardWriter: item)
        di.setDraggingFrame(bounds, contents: snapshot())
        beginDraggingSession(with: [di], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { downPoint = nil }
        if !dragging && downPoint != nil { clicked(count: event.clickCount) }
    }

    private func snapshot() -> NSImage {
        let img = NSImage(size: bounds.size)
        if let rep = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: rep)
            img.addRepresentation(rep)
        }
        return img
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
        downPoint = nil
    }
}

/// One tab in the sidebar. Card style: the selected tab is a raised card (Safari, Arc).
/// List style: a flat tinted highlight (Finder).
final class TabRow: DraggableRow {
    let tab: Tab
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let close = ToolbarButton(icon: "close", label: "Close Tab", target: nil, action: #selector(closeTab))
    /// Shown while the tab plays sound or is muted; a click mutes or unmutes it.
    private let audio = ToolbarButton(icon: "speaker", label: "Mute Tab", target: nil, action: #selector(toggleMute))
    private var active = false
    private var theme: ResolvedTheme?
    private var accent: NSColor = .controlAccentColor
    private var style = UIStyle.current
    private var hovering = false { didSet { if hovering != oldValue { updateBackground() } } }
    private var heightConstraint: NSLayoutConstraint!
    private var sizeConstraints: [NSLayoutConstraint] = []

    init(tab: Tab, host: BrowserWindow) {
        self.tab = tab
        super.init(host: host)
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
        audio.target = self
        audio.action = #selector(toggleMute)

        for v in [icon, label, audio, close] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: audio.leadingAnchor, constant: -4),
            audio.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -2),
            audio.centerYAnchor.constraint(equalTo: centerYAnchor),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    private var audioShown: Bool { tab.muted || (tab.webView != nil && !tab.playingFrames.isEmpty) }

    override var dragID: UUID { tab.id }
    override var dragURL: URL? { tab.url }

    func update(style: UIStyle, theme: ResolvedTheme, active: Bool, accent: NSColor, depth: Int) {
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
                                                         constant: inset + 2 + CGFloat(min(depth, 4)) * (style.iconSize + 4)),
                           audio.widthAnchor.constraint(equalToConstant: audioShown ? closeSize : 0),
                           audio.heightAnchor.constraint(equalToConstant: closeSize),
                           close.widthAnchor.constraint(equalToConstant: closeSize),
                           close.heightAnchor.constraint(equalToConstant: closeSize),
                           close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -((style.rowHeight - closeSize) / 2).rounded())]
        NSLayoutConstraint.activate(sizeConstraints)

        icon.image = (style.favicons ? tab.favicon : nil) ?? Icon.image("globe", size: style.iconSize)
        icon.contentTintColor = theme.secondaryForeground
        label.stringValue = tab.displayTitle
        label.font = active ? style.font.withWeight(.medium) : style.font
        // Unloaded tabs are dimmed, like Safari's suspended tabs; sleeping ones (unloaded or frozen)
        // fade their icon too, so you can see what isn't using memory.
        label.textColor = tab.webView == nil && !active ? theme.secondaryForeground : theme.foreground
        icon.alphaValue = (tab.webView == nil || tab.frozen) && !active ? 0.45 : 1
        audio.isHidden = !audioShown
        audio.apply(style: style, color: theme.secondaryForeground)
        audio.iconScale = 0.8
        audio.alphaValue = tab.muted ? 0.45 : 1
        audio.toolTip = tab.muted ? "Unmute Tab" : "Mute Tab"
        audio.layer?.cornerRadius = closeSize / 2
        close.apply(style: style, color: theme.secondaryForeground)
        close.toolTip = tab.pinned ? "Unload (back to pinned URL)" : "Close Tab"
        close.iconScale = 0.75
        close.icon = tab.pinned ? "minus" : "close"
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
    override func clicked(count: Int) { if count == 1 { browser.select(tab, in: host) } }
    // Middle-click closes; other extra buttons (Back, Forward on a mouse) must not.
    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else { super.otherMouseUp(with: event); return }
        browser.close(tab)
    }
    @objc private func closeTab() { browser.close(tab) }
    @objc private func toggleMute() { browser.setMuted(tab, !tab.muted) }
    @objc private func openSplit() { browser.split(with: tab) }

    @objc private func renameTab() {
        let alert = NSAlert()
        alert.messageText = "Rename Tab"
        alert.informativeText = "Leave blank to use the page title."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = tab.displayTitle
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: host.window) { [tab, browser] response in
            guard response == .alertFirstButtonReturn else { return }
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            tab.customTitle = value.isEmpty ? nil : value
            for window in browser.windows where window.activeTab === tab { window.window.title = tab.displayTitle }
            browser.rebuildSidebars()
            browser.scheduleSave()
        }
    }

    private var space: Space? { browser.spaceOf(tab) }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        let isPrivate = host.activeSpace.isPrivate || space?.isPrivate == true
        m.addItem(withTitle: "Rename Tab…", action: #selector(renameTab), keyEquivalent: "").target = self
        if !isPrivate {
            m.addItem(withTitle: tab.pinned ? "Unpin" : "Pin", action: #selector(togglePin), keyEquivalent: "").target = self
        }
        m.addItem(withTitle: "Copy Link", action: #selector(copyLink), keyEquivalent: "").target = self
        if !isPrivate, tab.url != nil {
            m.addItem(withTitle: "Add to Favorites", action: #selector(addToFavorites), keyEquivalent: "").target = self
        }
        if tab.url != nil { m.addItem(withTitle: "Duplicate", action: #selector(duplicate), keyEquivalent: "").target = self }
        if tab.webView != nil {
            m.addItem(withTitle: "Unload from Memory", action: #selector(unload), keyEquivalent: "").target = self
        }
        if tab !== host.activeTab {
            m.addItem(withTitle: "Open in Split View", action: #selector(openSplit), keyEquivalent: "").target = self
        }
        if tab.muted || !tab.playingFrames.isEmpty {
            m.addItem(withTitle: tab.muted ? "Unmute Tab" : "Mute Tab", action: #selector(toggleMute), keyEquivalent: "").target = self
        }
        m.addItem(.separator())
        if !isPrivate { m.addItem(withTitle: "Add to New Folder", action: #selector(addToNewFolder), keyEquivalent: "").target = self }
        if let space, !isPrivate {
            let move = NSMenuItem(title: "Move to Folder", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let top = sub.addItem(withTitle: "Pinned (no folder)", action: #selector(moveToFolder(_:)), keyEquivalent: "")
            top.target = self
            top.isEnabled = !(tab.pinned && space.depth(of: tab.id) == 0)
            for f in space.root.folders {
                let it = sub.addItem(withTitle: space.path(of: f), action: #selector(moveToFolder(_:)), keyEquivalent: "")
                it.representedObject = f.id; it.target = self
                it.isEnabled = space.root.parent(of: tab.id)?.folder !== f
            }
            move.submenu = sub
            m.addItem(move)
        }
        if !isPrivate {
            let move = NSMenuItem(title: "Move to Space", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (i, s) in browser.spaces.enumerated() where i != host.spaceIndex {
                let it = sub.addItem(withTitle: s.spec.name, action: #selector(moveTo(_:)), keyEquivalent: "")
                it.tag = i; it.target = self
                it.image = SpaceIcon.image(for: s.spec, size: 14, color: .labelColor)
            }
            move.submenu = sub
            m.addItem(move)
        }
        m.addItem(.separator())
        m.addItem(withTitle: "Close", action: #selector(closeTab), keyEquivalent: "").target = self
        return m
    }

    @objc private func togglePin() { browser.togglePin(tab) }
    @objc private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tab.url?.absoluteString ?? "", forType: .string)
    }
    @objc private func addToFavorites() {
        guard let url = tab.url, let space else { return }
        FavoritesStore.shared.add(Favorite(title: tab.displayTitle, url: url), to: space.spec.name)
        browser.rebuildSidebars()
    }
    @objc private func unload() { browser.discard(tab) }
    @objc private func duplicate() { if let space, let u = tab.url { browser.openTab(url: u, in: space) } }
    @objc private func addToNewFolder() { if let space { browser.newFolder(in: space, holding: tab.id) } }
    @objc private func moveToFolder(_ sender: NSMenuItem) {
        guard let space else { return }
        let f = (sender.representedObject as? UUID).flatMap { space.root.folder($0) } ?? space.root
        browser.moveItem(tab.id, to: .pinned(folder: f === space.root ? nil : f.id, index: f.items.count), in: space)
    }
    @objc private func moveTo(_ sender: NSMenuItem) { browser.move(tab, toSpace: sender.tag) }
}

/// A pinned folder: folder icon, name and disclosure chevron. Click to fold, double-click or the
/// menu to rename in place.
final class FolderRow: DraggableRow, NSTextFieldDelegate {
    let folder: Folder
    private(set) var depth = 0
    private let chevron = NSImageView()
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var style = UIStyle.current
    private var hoverColor: NSColor = .labelColor
    private var accent: NSColor = .controlAccentColor
    private var indent: NSLayoutConstraint!
    private var height: NSLayoutConstraint!
    private var trail: NSLayoutConstraint!
    private var renaming = false
    private var hovering = false { didSet { updateBackground() } }
    /// Set while a dragged tab would drop into this folder.
    var dropHighlight = false { didSet { if dropHighlight != oldValue { updateBackground() } } }

    init(folder: Folder, host: BrowserWindow) {
        self.folder = folder
        super.init(host: host)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        label.lineBreakMode = .byTruncatingTail
        label.delegate = self
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [chevron, icon, label] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        indent = icon.leadingAnchor.constraint(equalTo: leadingAnchor)
        height = heightAnchor.constraint(equalToConstant: 30)
        trail = chevron.trailingAnchor.constraint(equalTo: trailingAnchor)
        NSLayoutConstraint.activate([
            indent, height, trail,
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 6),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityRole(.disclosureTriangle)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var dragID: UUID { folder.id }

    func update(style: UIStyle, theme: ResolvedTheme, depth: Int) {
        self.style = style
        self.depth = depth
        hoverColor = theme.foreground
        accent = theme.accent
        layer?.cornerRadius = style.rowRadius
        height.constant = style.rowHeight
        let inset = ((style.rowHeight - style.iconSize) / 2).rounded()
        indent.constant = inset + 2 + CGFloat(min(depth, 4)) * (style.iconSize + 4)
        let open = !folder.collapsed
        chevron.image = Icon.image(open ? "chevron-down" : "chevron-right", size: max(style.font.pointSize - 1, 10))
        chevron.contentTintColor = theme.secondaryForeground
        icon.image = Icon.image(open ? "folder-open" : "folder", size: style.iconSize)
        icon.contentTintColor = theme.secondaryForeground
        trail.constant = -inset - 2
        label.font = style.font
        label.textColor = theme.foreground
        if !renaming { label.stringValue = folder.name }
        setAccessibilityLabel(folder.name)
        setAccessibilityExpanded(open)
        updateBackground()
    }

    private func updateBackground() {
        let bg: NSColor? = dropHighlight ? accent.withAlphaComponent(0.28)
            : hovering ? hoverColor.withAlphaComponent(0.08) : nil
        style.animate { [self] in layer?.backgroundColor = bg?.cgColor }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func clicked(count: Int) {
        guard !renaming else { return }
        // The first click of a double-click folded the folder; the second unfolds it again and renames.
        if count == 2 { browser.toggleFolder(folder); beginRename() } else if count == 1 { browser.toggleFolder(folder) }
    }

    // MARK: Rename

    func beginRename() {
        guard !renaming, let w = window else { return }
        renaming = true
        label.isEditable = true
        label.isSelectable = true
        label.focusRingType = .none
        w.makeFirstResponder(label)
        label.currentEditor()?.selectAll(nil)
    }

    private func finishRename(commit: Bool) {
        guard renaming else { return }
        renaming = false
        label.isEditable = false
        label.isSelectable = false
        let name = label.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if commit && !name.isEmpty && name != folder.name { browser.renameFolder(folder, to: name) }
        else { label.stringValue = folder.name }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) {
            finishRename(commit: false)
            host.restoreContentFocus()
            return true
        }
        if sel == #selector(NSResponder.insertNewline(_:)) {
            finishRename(commit: true)
            host.restoreContentFocus()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { finishRename(commit: true) }

    // MARK: Menu

    private var space: Space? { browser.spaces.first { $0.root.folder(folder.id) != nil } }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: "Rename Folder", action: #selector(renameFromMenu), keyEquivalent: "").target = self
        m.addItem(withTitle: "New Folder Inside", action: #selector(newInside), keyEquivalent: "").target = self
        m.addItem(withTitle: folder.collapsed ? "Expand" : "Collapse", action: #selector(toggle), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Delete Folder (Keep Tabs)", action: #selector(deleteFolder), keyEquivalent: "").target = self
        m.addItem(withTitle: "Delete Folder and Tabs…", action: #selector(deleteFolderAndTabs), keyEquivalent: "").target = self
        return m
    }

    @objc private func renameFromMenu() { beginRename() }
    @objc private func newInside() {
        guard let space else { return }
        folder.collapsed = false
        browser.newFolder(in: space, parent: folder.id)
    }
    @objc private func toggle() { browser.toggleFolder(folder) }
    @objc private func deleteFolder() { if let space { browser.deleteFolder(folder, in: space) } }
    @objc private func deleteFolderAndTabs() { if let space { browser.deleteFolderAndTabs(folder, in: space) } }
}

/// "New Tab" row above the Today tabs.
final class ActionRow: NSView {
    private let action: () -> Void
    private let color: NSColor
    private let style: UIStyle
    private var hovering = false {
        didSet { style.animate { [self] in layer?.backgroundColor = hovering ? color.withAlphaComponent(0.10).cgColor : nil } }
    }

    init(title: String, icon iconName: String, style: UIStyle, color: NSColor, action: @escaping () -> Void) {
        self.action = action
        self.color = color
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = style.rowRadius
        layer?.cornerCurve = .continuous
        heightAnchor.constraint(equalToConstant: style.rowHeight).isActive = true
        let icon = NSImageView(image: Icon.image(iconName, size: style.iconSize))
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
