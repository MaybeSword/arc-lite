import AppKit
import WebKit

// Arc's Split View: two to four tabs side by side in one window. The focused pane is the window's
// selected tab, so the address bar, Back, Reload and shortcuts follow it. A split shows as one
// item in the sidebar and is saved with the session.

/// Tabs shown side by side, left to right, with the width share of each.
final class SplitGroup {
    static let maxPanes = 4
    let id = UUID()
    var tabIDs: [UUID]
    var fractions: [CGFloat]

    init(tabIDs: [UUID], fractions: [CGFloat]? = nil) {
        self.tabIDs = tabIDs
        self.fractions = SplitLayout.normalized(fractions ?? [], count: tabIDs.count)
    }
}

/// Pure split arithmetic (unit tested).
enum SplitLayout {
    /// The narrowest a pane may be dragged, as a share of the width.
    static let minFraction: CGFloat = 0.12

    /// Shares that add up to 1, one per pane; equal shares if `f` doesn't fit `count`.
    static func normalized(_ f: [CGFloat], count: Int) -> [CGFloat] {
        guard count > 0 else { return [] }
        let equal = Array(repeating: 1 / CGFloat(count), count: count)
        guard f.count == count, f.allSatisfy({ $0.isFinite && $0 > 0 }) else { return equal }
        let sum = f.reduce(0, +)
        return f.map { $0 / sum }
    }

    /// Horizontal pane frames in a width, with `gap` between panes.
    static func frames(width: CGFloat, height: CGFloat, fractions: [CGFloat], gap: CGFloat) -> [CGRect] {
        let n = fractions.count
        guard n > 0 else { return [] }
        let usable = max(0, width - gap * CGFloat(n - 1))
        var x: CGFloat = 0
        return fractions.enumerated().map { i, f in
            let w = i == n - 1 ? max(0, width - x) : (usable * f).rounded()
            defer { x += w + gap }
            return CGRect(x: x, y: 0, width: w, height: height)
        }
    }

    /// Moves divider `i` (between pane i and i+1) to `position` (0...1 of the usable width). Only the
    /// two neighbouring panes change, and neither gets narrower than `minFraction`.
    static func drag(_ f: [CGFloat], divider i: Int, to position: CGFloat, minFraction m: CGFloat = minFraction) -> [CGFloat] {
        guard f.indices.contains(i), f.indices.contains(i + 1) else { return f }
        let start = f[..<i].reduce(0, +)
        let pair = f[i] + f[i + 1]
        let left = min(max(position - start, m), pair - m)
        guard left > 0, pair - left > 0 else { return f }
        var out = f
        out[i] = left
        out[i + 1] = pair - left
        return out
    }

    /// Fractions after removing pane `i`: its share goes to the others in proportion.
    static func removing(_ f: [CGFloat], at i: Int) -> [CGFloat] {
        guard f.indices.contains(i) else { return f }
        var out = f
        out.remove(at: i)
        return normalized(out, count: out.count)
    }
}

extension Space {
    /// The split holding tab `id`.
    func split(containing id: UUID?) -> SplitGroup? {
        guard let id else { return nil }
        return splits.first { $0.tabIDs.contains(id) }
    }

    /// Drops tabs that no longer exist (closed, archived, moved) and splits left with one pane.
    func pruneSplits() {
        let alive = Set(allTabs.map(\.id))
        for g in splits {
            for (i, id) in g.tabIDs.enumerated().reversed() where !alive.contains(id) {
                g.tabIDs.remove(at: i)
                g.fractions = SplitLayout.removing(g.fractions, at: i)
            }
        }
        splits.removeAll { $0.tabIDs.count < 2 }
    }

    /// Puts `new` in a split right of `next` (making a split if `next` has none). False when
    /// the split is full or `new` is already split.
    @discardableResult
    func addToSplit(_ new: UUID, nextTo next: UUID) -> Bool {
        guard new != next, split(containing: new) == nil else { return false }
        if let g = split(containing: next) {
            guard g.tabIDs.count < SplitGroup.maxPanes, let i = g.tabIDs.firstIndex(of: next) else { return false }
            g.tabIDs.insert(new, at: i + 1)
            g.fractions = SplitLayout.normalized([], count: g.tabIDs.count)
        } else {
            splits.append(SplitGroup(tabIDs: [next, new]))
        }
        return true
    }

    /// Takes a tab out of its split. Returns the pane that should be focused instead (its left
    /// neighbour, or the new first pane), or nil if it was not split.
    @discardableResult
    func removeFromSplit(_ id: UUID) -> UUID? {
        guard let g = split(containing: id), let i = g.tabIDs.firstIndex(of: id) else { return nil }
        g.tabIDs.remove(at: i)
        g.fractions = SplitLayout.removing(g.fractions, at: i)
        let next = g.tabIDs[max(0, i - 1)]
        if g.tabIDs.count < 2 { splits.removeAll { $0 === g } }
        return next
    }
}

extension SavedState {
    /// Splits of a Space as indices into its tabs (pinned then Today, as activeIndex).
    static func savedSplits(_ s: Space) -> [SavedSplit]? {
        let all = s.allTabs
        let out = s.splits.compactMap { g -> SavedSplit? in
            let idx = g.tabIDs.compactMap { id in all.firstIndex { $0.id == id } }
            return idx.count >= 2 ? SavedSplit(tabs: idx, fractions: g.fractions.map(Double.init)) : nil
        }
        return out.isEmpty ? nil : out
    }

    /// Rebuilds splits from saved indices. Indices that no longer point at a tab (Today tabs not
    /// restored, a hand-edited file) are skipped; a tab is in at most one split.
    static func restoreSplits(_ saved: [SavedSplit]?, tabs: [Tab]) -> [SplitGroup] {
        var used = Set<Int>()
        return (saved ?? []).compactMap { s in
            let idx = s.tabs.filter { tabs.indices.contains($0) && used.insert($0).inserted }.prefix(SplitGroup.maxPanes)
            guard idx.count >= 2 else { return nil }
            let fr = idx.count == s.tabs.count ? s.fractions?.map { CGFloat($0) } : nil
            return SplitGroup(tabIDs: idx.map { tabs[$0].id }, fractions: fr)
        }
    }
}

// MARK: - Panes

/// The panes of one split in a window, with draggable dividers between them.
final class SplitContainerView: NSView {
    let group: SplitGroup
    private(set) var panes: [(id: UUID, view: NSView)] = []
    var onFocus: ((UUID) -> Void)?
    var onResized: (() -> Void)?
    private var focused: UUID?
    private var accent: NSColor = .controlAccentColor
    private var dragging: Int?
    static let gap: CGFloat = 6

    init(group: SplitGroup) {
        self.group = group
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    var tabIDs: [UUID] { panes.map(\.id) }

    /// Puts the tabs' web views in panes (moving them from wherever they were).
    func show(_ tabs: [Tab], focused id: UUID, accent: NSColor, radius: CGFloat) {
        self.accent = accent
        if panes.map(\.id) != tabs.map(\.id) {
            panes.forEach { $0.view.removeFromSuperview() }
            panes = tabs.map { t in
                let v = NSView()
                v.wantsLayer = true
                v.layer?.masksToBounds = true
                v.layer?.cornerCurve = .continuous
                addSubview(v)
                return (t.id, v)
            }
        }
        for (p, t) in zip(panes, tabs) {
            p.view.layer?.cornerRadius = radius
            if let w = t.webView, w.superview !== p.view {
                w.removeFromSuperview()
                p.view.addSubview(w)
            }
            t.webView?.autoresizingMask = [.width, .height]
        }
        setFocus(id)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func setFocus(_ id: UUID) {
        focused = id
        for p in panes {
            p.view.layer?.borderWidth = p.id == id ? 2 : 0.5
            p.view.layer?.borderColor = (p.id == id ? accent : NSColor.separatorColor).cgColor
        }
    }

    func pane(at p: NSPoint) -> UUID? { panes.first { $0.view.frame.contains(p) }?.id }

    override func layout() {
        super.layout()
        group.fractions = SplitLayout.normalized(group.fractions, count: panes.count)
        for (p, f) in zip(panes, SplitLayout.frames(width: bounds.width, height: bounds.height, fractions: group.fractions, gap: Self.gap)) {
            p.view.frame = f
            p.view.subviews.forEach { $0.frame = p.view.bounds }
        }
        window?.invalidateCursorRects(for: self)
    }

    private func dividerRects() -> [NSRect] {
        panes.dropLast().map { NSRect(x: $0.view.frame.maxX - 2, y: 0, width: Self.gap + 4, height: bounds.height) }
    }

    override func resetCursorRects() {
        for r in dividerRects() { addCursorRect(r, cursor: .resizeLeftRight) }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        dragging = dividerRects().firstIndex { $0.contains(p) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let i = dragging else { return }
        let p = convert(event.locationInWindow, from: nil)
        let usable = max(1, bounds.width - Self.gap * CGFloat(panes.count - 1))
        // Pane i ends where the divider is, less the gaps before it.
        let pos = (p.x - Self.gap * (CGFloat(i) + 0.5)) / usable
        group.fractions = SplitLayout.drag(group.fractions, divider: i, to: pos)
        needsLayout = true
    }

    override func mouseUp(with event: NSEvent) {
        if dragging != nil { onResized?() }
        dragging = nil
    }
}

// MARK: - Window

extension BrowserWindow {
    /// True if this window has `t` on screen (selected, or a pane of the split it shows).
    func isShowing(_ t: Tab) -> Bool {
        if activeTab === t { return true }
        guard let c = splitContainer, c.superview === content else { return false }
        return c.tabIDs.contains(t.id)
    }

    /// Shows the split holding `t`, if there is one with two or more tabs. Returns false otherwise
    /// (the caller shows the tab on its own).
    func showSplit(for t: Tab, steal: Bool) -> Bool {
        let sp = activeSpace
        sp.pruneSplits()
        guard let g = sp.split(containing: t.id) else { splitContainer = nil; return false }
        let tabs = g.tabIDs.compactMap { id in sp.allTabs.first { $0.id == id } }
        guard tabs.count >= 2 else { splitContainer = nil; return false }
        for x in tabs { browser.ensureLoaded(x, in: sp) }
        let views = tabs.compactMap(\.webView)
        let owners = browser.windows.filter { o in o !== self && views.contains { $0.isDescendant(of: o.content) } }
        if !owners.isEmpty && !steal {
            content.subviews.forEach { if $0 !== elsewhere { $0.removeFromSuperview() } }
            splitContainer = nil
            elsewhere.frame = content.bounds
            elsewhere.update(title: tabs.map(\.displayTitle).joined(separator: " | "), style: UIStyle.current)
            content.addSubview(elsewhere)
            window.title = t.displayTitle
            sidebar.rebuild()
            return true
        }
        let c = splitContainer?.group === g ? splitContainer! : SplitContainerView(group: g)
        splitContainer = c
        content.subviews.forEach { if $0 !== c { $0.removeFromSuperview() } }
        c.onFocus = { [weak self] id in self?.focusPane(id) }
        c.onResized = { [weak self] in self?.browser.scheduleSave() }
        c.frame = content.bounds
        c.autoresizingMask = [.width, .height]
        if c.superview !== content { content.addSubview(c) }
        c.show(tabs, focused: t.id, accent: browser.theme.spaceColor(spaceIndex), radius: max(4, config.cgFloat("page-corner-radius") - 2))
        for o in owners { o.showActiveTab() }
        if !commandBar.isOpen && sidebar.address.currentEditor() == nil && peek == nil, let w = t.webView { window.makeFirstResponder(w) }
        window.title = t.displayTitle
        sidebar.rebuild()
        BrowserWindow.installSplitFocusMonitor()
        return true
    }

    /// A click in another pane makes it the selected tab without rebuilding the panes, so the
    /// click still reaches the page.
    func focusPane(_ id: UUID) {
        let sp = activeSpace
        guard let t = sp.allTabs.first(where: { $0.id == id }), activeTab !== t else { return }
        setSelected(id, in: sp)
        sp.activeTabID = id
        t.lastActive = Date()
        splitContainer?.setFocus(id)
        window.title = t.displayTitle
        browser.rebuildSidebars()
        browser.scheduleSave()
    }

    private static var focusMonitor: Any?

    static func installSplitFocusMonitor() {
        guard focusMonitor == nil else { return }
        focusMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { e in
            guard let ctrl = (NSApp.delegate as? AppDelegate)?.browserController,
                  let w = ctrl.windows.first(where: { $0.window === e.window }),
                  let c = w.splitContainer, c.superview === w.content, w.peek == nil else { return e }
            if let id = c.pane(at: c.convert(e.locationInWindow, from: nil)) { w.focusPane(id) }
            return e
        }
    }
}

// MARK: - Browser

extension BrowserController {
    func spaceOf(_ tab: Tab) -> Space? { spaces.first { $0.allTabs.contains { $0 === tab } } }

    /// Ctrl-Shift-= (Arc): a new pane right of the current tab, with the command bar to pick its page.
    func addSplitView() {
        guard let t = activeTab else { commandBar.show(newTab: true); return }
        let sp = activeSpace
        if let g = sp.split(containing: t.id), g.tabIDs.count >= SplitGroup.maxPanes {
            showNotice("A split view holds up to \(SplitGroup.maxPanes) tabs"); return
        }
        let new = Tab(url: nil)
        sp.today.append(new)
        sp.addToSplit(new.id, nextTo: t.id)
        select(new)
        commandBar.show(newTab: false)
    }

    /// Context menu "Add to Split View": `other` joins the split of the current tab (or a new one).
    func splitActive(with other: Tab) {
        guard let sp = spaceOf(other), let cur = current.selectedID(in: sp).flatMap({ id in sp.allTabs.first { $0.id == id } }),
              cur !== other else { return }
        if sp.split(containing: other.id) != nil { sp.removeFromSplit(other.id) }
        guard sp.addToSplit(other.id, nextTo: cur.id) else {
            showNotice("A split view holds up to \(SplitGroup.maxPanes) tabs"); return
        }
        select(other)
    }

    /// Ends a split; its tabs stay open as ordinary tabs.
    func unsplit(_ g: SplitGroup) {
        for sp in spaces { sp.splits.removeAll { $0 === g } }
        refreshAllWindows()
        scheduleSave()
    }

    /// Closes every tab of a split.
    func closeSplit(_ g: SplitGroup) {
        guard let sp = spaces.first(where: { $0.splits.contains { $0 === g } }) else { return }
        let tabs = g.tabIDs.compactMap { id in sp.allTabs.first { $0.id == id } }
        sp.splits.removeAll { $0 === g }
        for t in tabs { close(t) }
    }

    /// Takes a tab out of its split (it closes or moves). Returns the pane to select instead.
    func leaveSplit(_ tab: Tab, in sp: Space) -> UUID? { sp.removeFromSplit(tab.id) }

    func refreshAllWindows() { for w in windows { w.showActiveTab() } }
}

// MARK: - Sidebar

extension SidebarView {
    /// Replaces the rows of split tabs with one row per split, where its first tab was.
    func groupingSplits(_ views: [NSView], theme: ResolvedTheme, accent: NSColor, selected: UUID?, style: UIStyle) -> [NSView] {
        let space = self.space
        space.pruneSplits()
        guard !space.splits.isEmpty else { return views }
        var seen = Set<ObjectIdentifier>()
        var out: [NSView] = []
        for v in views {
            guard let r = v as? TabRow, let g = space.split(containing: r.tab.id) else { out.append(v); continue }
            guard seen.insert(ObjectIdentifier(g)).inserted else { continue }
            let tabs = g.tabIDs.compactMap { id in space.allTabs.first { $0.id == id } }
            out.append(SplitRow(group: g, tabs: tabs, host: host, style: style, theme: theme, accent: accent, selected: selected))
        }
        return out
    }
}

/// A split in the sidebar: its tabs side by side in one row. Click a part to focus that pane.
final class SplitRow: NSView {
    let group: SplitGroup
    private unowned let host: BrowserWindow
    private let tabs: [Tab]
    private var browser: BrowserController { host.browser }

    init(group: SplitGroup, tabs: [Tab], host: BrowserWindow, style: UIStyle, theme: ResolvedTheme, accent: NSColor, selected: UUID?) {
        self.group = group
        self.tabs = tabs
        self.host = host
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = style.rowRadius
        layer?.cornerCurve = .continuous
        let active = tabs.contains { $0.id == selected }
        if active {
            layer?.backgroundColor = (style.tabStyle == .card
                ? (theme.dark ? NSColor(white: 1, alpha: 0.15) : NSColor(white: 1, alpha: 0.85))
                : accent.withAlphaComponent(theme.dark ? 0.32 : 0.24)).cgColor
        } else {
            layer?.backgroundColor = theme.foreground.withAlphaComponent(theme.dark ? 0.05 : 0.04).cgColor
        }
        heightAnchor.constraint(equalToConstant: style.rowHeight).isActive = true
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let inset = ((style.rowHeight - style.iconSize) / 2).rounded()
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        for (i, t) in tabs.enumerated() {
            let seg = SplitSegment(tab: t, style: style, theme: theme, focused: t.id == selected, divider: i > 0) { [weak self] in
                guard let self else { return }
                self.browser.select(t, in: self.host)
            }
            stack.addArrangedSubview(seg)
        }
        toolTip = tabs.map(\.displayTitle).joined(separator: " | ")
        setAccessibilityLabel("Split View: " + (toolTip ?? ""))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: "Separate Split View", action: #selector(separate), keyEquivalent: "").target = self
        for t in tabs {
            let it = m.addItem(withTitle: "Remove “\(t.displayTitle.prefix(40))” from Split", action: #selector(removeOne(_:)), keyEquivalent: "")
            it.representedObject = t.id; it.target = self
        }
        m.addItem(.separator())
        m.addItem(withTitle: "Close Split View", action: #selector(closeAll), keyEquivalent: "").target = self
        return m
    }

    @objc private func separate() { browser.unsplit(group) }
    @objc private func closeAll() { browser.closeSplit(group) }
    @objc private func removeOne(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let t = tabs.first(where: { $0.id == id }), let sp = browser.spaceOf(t) else { return }
        sp.removeFromSplit(id)
        browser.refreshAllWindows()
        browser.scheduleSave()
    }
}

/// One tab inside a SplitRow.
private final class SplitSegment: NSView {
    private let action: () -> Void

    init(tab: Tab, style: UIStyle, theme: ResolvedTheme, focused: Bool, divider: Bool, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        let icon = NSImageView(image: (style.favicons ? tab.favicon : nil) ?? Icon.image("globe", size: style.iconSize))
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = theme.secondaryForeground
        let label = NSTextField(labelWithString: tab.displayTitle)
        label.lineBreakMode = .byTruncatingTail
        label.font = focused ? style.font.withWeight(.medium) : style.font
        label.textColor = tab.webView == nil && !focused ? theme.secondaryForeground : theme.foreground
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [icon, label] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        let lead: CGFloat = divider ? 8 : 2
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: lead),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: style.iconSize),
            icon.heightAnchor.constraint(equalToConstant: style.iconSize),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        if divider {
            let line = NSView()
            line.wantsLayer = true
            line.layer?.backgroundColor = theme.foreground.withAlphaComponent(0.18).cgColor
            line.translatesAutoresizingMaskIntoConstraints = false
            addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: leadingAnchor),
                line.widthAnchor.constraint(equalToConstant: 1),
                line.topAnchor.constraint(equalTo: topAnchor, constant: 7),
                line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            ])
        }
        toolTip = tab.url?.absoluteString
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseUp(with event: NSEvent) { if event.clickCount == 1 { action() } }
    override func mouseDown(with event: NSEvent) {}
}
