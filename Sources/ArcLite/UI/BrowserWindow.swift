import AppKit
import WebKit

final class RootView: NSView {
    var onLayout: (() -> Void)?
    override func layout() { super.layout(); onLayout?() }
}

/// One browser window. Windows share the Spaces and their tabs; each shows one Space and remembers
/// its own selected tab per Space. A page can be on screen in one window at a time: another window
/// selecting the same tab shows a placeholder with a button to bring it over.
/// A window that doesn't beep for keys nobody handled. A web page hands back every key it didn't use
/// (arrows at the end of a page, letters with no text field focused) and AppKit beeps for each one;
/// Safari stays quiet, and so does this. Menus and shortcuts are unaffected.
class QuietWindow: NSWindow {
    override func noResponder(for eventSelector: Selector) {
        if eventSelector == #selector(NSResponder.keyDown(with:)) { return }
        super.noResponder(for: eventSelector)
    }
}

final class BrowserWindow: NSObject {
    unowned let browser: BrowserController
    let window: NSWindow
    let root = RootView()
    let glass = GlassView()
    let content = NSView()
    let notice = NoticeView()
    private(set) var sidebar: SidebarView!
    private(set) var commandBar: CommandBar!
    /// Split view: the tab shown to the right of the active one (split-view).
    var splitTabID: UUID?
    /// The tab shown last, so selecting the right-hand tab swaps the two instead of ending the split.
    private var lastShownID: UUID?
    var splitTab: Tab? {
        guard let id = splitTabID else { return nil }
        return activeSpace.allTabs.first { $0.id == id && $0 !== activeTab }
    }
    private let elsewhere = ElsewhereView()
    private(set) var peek: PeekView?
    /// Index into browser.spaces of the Space this window shows.
    var spaceIndex = 0
    /// A Private window's own Space (see PrivateWindow.swift). nil for normal windows.
    var privateSpace: Space?
    var isPrivate: Bool { privateSpace != nil }
    /// The Space tint: Private windows use indigo so they stand out from normal windows.
    var spaceColor: NSColor { activeSpace.isPrivate ? .systemIndigo : browser.theme.spaceColor(spaceIndex) }
    var sidebarShown = true
    /// Selected tab per Space in this window. No entry = the Space's last selection anywhere.
    private var selection: [ObjectIdentifier: UUID?] = [:]

    init(browser: BrowserController, autosave: Bool) {
        self.browser = browser
        window = QuietWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()

        // The browser owns this window. AppKit's default for code-made windows releases them on
        // close, which leaves `window` dangling and crashes on the next use (Dock reopen, a config reload).
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 600, height: 400)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingMode = .disallowed
        if autosave {
            window.setFrameAutosaveName("ArcLiteMain")
            if !window.setFrameUsingName("ArcLiteMain") { window.center() }
        }

        root.wantsLayer = true
        window.contentView = root
        glass.frame = root.bounds
        glass.autoresizingMask = [.width, .height]
        root.addSubview(glass)
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        root.addSubview(content)
        sidebar = SidebarView(host: self)
        root.addSubview(sidebar)
        root.addSubview(notice)
        commandBar = CommandBar(host: self)
        root.addSubview(commandBar)
        root.onLayout = { [weak self] in self?.layoutViews() }
        elsewhere.autoresizingMask = [.width, .height]
        elsewhere.onShowHere = { [weak self] in
            guard let self, let t = self.activeTab else { return }
            self.browser.select(t, in: self)
        }
    }

    var config: Config { browser.config }
    var activeSpace: Space { privateSpace ?? browser.spaces[min(spaceIndex, browser.spaces.count - 1)] }

    func selectedID(in s: Space) -> UUID? {
        if let v = selection[ObjectIdentifier(s)] { return v }
        return s.activeTabID
    }

    func setSelected(_ id: UUID?, in s: Space) { selection[ObjectIdentifier(s)] = .some(id) }

    var activeTab: Tab? {
        let s = activeSpace
        guard let id = selectedID(in: s) else { return nil }
        return s.allTabs.first { $0.id == id }
    }

    // MARK: Showing tabs

    /// Puts the selected tab's page in this window. `steal` takes it from another window that shows
    /// it (an explicit selection); otherwise that case shows a placeholder.
    func showActiveTab(steal: Bool = false) {
        let t = activeTab
        // Split view lasts while you move between its two tabs; any other tab ends it.
        if let id = splitTabID, let t {
            if t.id == id { splitTabID = lastShownID }
            else if t.id != lastShownID { splitTabID = nil }
        }
        if splitTabID != nil && splitTab == nil { splitTabID = nil }
        let split = splitTab
        if let split { browser.ensureLoaded(split, in: activeSpace) }
        content.subviews.forEach { if $0 !== t?.webView && $0 !== split?.webView { $0.removeFromSuperview() } }
        if let t {
            browser.ensureLoaded(t, in: activeSpace)
            if let w = t.webView {
                let owner = browser.windows.first { $0 !== self && w.isDescendant(of: $0.content) }
                if let owner, !steal {
                    elsewhere.frame = content.bounds
                    elsewhere.update(title: t.displayTitle, style: UIStyle.current)
                    content.addSubview(elsewhere)
                } else if let sw = split?.webView {
                    let gap: CGFloat = 6, b = content.bounds
                    let left = ((b.width - gap) / 2).rounded()
                    w.frame = NSRect(x: 0, y: 0, width: left, height: b.height)
                    w.autoresizingMask = [.width, .height, .maxXMargin]
                    sw.frame = NSRect(x: left + gap, y: 0, width: b.width - left - gap, height: b.height)
                    sw.autoresizingMask = [.width, .height, .minXMargin]
                    for v in [w, sw] {
                        v.wantsLayer = true
                        v.layer?.cornerRadius = content.layer?.cornerRadius ?? 0
                        v.layer?.masksToBounds = true
                        if v.superview !== content { content.addSubview(v) }
                    }
                    content.layer?.backgroundColor = NSColor.clear.cgColor
                    if !commandBar.isOpen && sidebar.address.currentEditor() == nil && peek == nil { window.makeFirstResponder(w) }
                } else {
                    w.frame = content.bounds
                    w.autoresizingMask = [.width, .height]
                    w.layer?.cornerRadius = 0
                    content.addSubview(w)
                    owner?.showActiveTab()
                    if !commandBar.isOpen && sidebar.address.currentEditor() == nil && peek == nil { window.makeFirstResponder(w) }
                }
            }
        }
        lastShownID = t?.id
        window.title = t?.displayTitle ?? (isPrivate ? PrivateBrowsing.spec.name : "ArcLite")
        sidebar.rebuild()
    }

    func switchSpace(to i: Int) {
        // A Private window stays on its own Private Space.
        guard !isPrivate, browser.spaces.indices.contains(i), i != spaceIndex else { return }
        browser.closePeek(in: self)
        spaceIndex = i
        activeTab?.lastActive = Date()
        glass.apply(config: config, theme: browser.theme, spaceColor: spaceColor)
        showActiveTab()
    }

    // MARK: Look and layout

    func applyTheme(_ theme: ResolvedTheme) {
        window.appearance = NSAppearance(named: theme.dark ? .darkAqua : .aqua)
        applyWindowChrome(style: UIStyle(config: config))
        glass.apply(config: config, theme: theme, spaceColor: spaceColor)
        content.layer?.cornerRadius = config.cgFloat("page-corner-radius")
        sidebar.rebuild()
        root.needsLayout = true
    }

    func layoutViews() {
        let b = root.bounds
        let c = config
        let inset = c.cgFloat("page-inset")
        let sw = CGFloat(c.int("sidebar-width"))
        let right = c.string("sidebar-position") == "right"
        let autoHide = c.bool("sidebar-auto-hide")
        let chrome = windowChromeMetrics()
        // Without a docked left sidebar the page starts below the window buttons.
        let trafficLightRoom: CGFloat = (right || autoHide) && !chrome.fullScreen ? max(0, chrome.titlebarHeight - inset) : 0
        let docked = !autoHide

        var contentFrame = b
        contentFrame.size.height -= trafficLightRoom
        if docked {
            contentFrame.size.width -= sw
            if !right { contentFrame.origin.x += sw }
        }
        contentFrame = contentFrame.insetBy(dx: inset, dy: inset)
        if docked && inset > 0 {
            // No double gap next to the sidebar.
            contentFrame.size.width += inset / 2
            if !right { contentFrame.origin.x -= inset / 2 }
        }
        content.frame = contentFrame
        peek?.frame = contentFrame

        let sx: CGFloat
        if docked || sidebarShown { sx = right ? b.width - sw : 0 } else { sx = right ? b.width : -sw }
        sidebar.frame = NSRect(x: sx, y: 0, width: sw, height: b.height)
        sidebar.titlebarHeight = chrome.titlebarHeight
        sidebar.trafficLightsMaxX = right || chrome.fullScreen ? 0 : max(0, chrome.trafficLightsMaxX - sx)
        sidebar.glass.isHidden = docked
        sidebar.layer?.shadowOpacity = docked ? 0 : 0.3

        commandBar.frame = b
        let nw = min(notice.preferredWidth, contentFrame.width - 2 * inset)
        let nh = notice.preferredHeight
        notice.frame = NSRect(x: (contentFrame.midX - nw / 2).rounded(), y: contentFrame.minY + nh / 2, width: nw, height: nh)
    }

    /// Auto-hide sidebar: slides in at the window edge, out when the pointer leaves it.
    func mouseMoved(_ e: NSEvent) {
        guard config.bool("sidebar-auto-hide") else { return }
        let x = e.locationInWindow.x, w = root.bounds.width, sw = CGFloat(config.int("sidebar-width"))
        let right = config.string("sidebar-position") == "right"
        let edge = CGFloat(config.int("sidebar-auto-hide-trigger-width"))
        let atEdge = right ? x >= w - edge : x <= edge
        let inside = right ? x >= w - sw : x <= sw
        if atEdge && !sidebarShown { setSidebar(shown: true) }
        else if !inside && sidebarShown && sidebar.address.currentEditor() == nil { setSidebar(shown: false) }
    }

    func setSidebar(shown: Bool) {
        sidebarShown = shown
        let style = UIStyle(config: config)
        // The sidebar slides in and out; with Reduce motion it just appears.
        if style.moves { style.animate { [self] in layoutViews() } } else { layoutViews() }
    }

    func showNotice(_ text: String, onOpen: (() -> Void)? = nil) {
        notice.show(text, duration: config.duration("notice-duration"), onOpen: onOpen)
        root.needsLayout = true
    }

    // MARK: Peek

    /// Shows a page in a floating card over this window's page.
    func showPeek(_ w: WKWebView) {
        browser.closePeek(in: self)
        let p = PeekView(webView: w, browser: browser)
        p.frame = content.frame
        root.addSubview(p, positioned: .below, relativeTo: notice)
        peek = p
        p.appear()
        window.makeFirstResponder(w)
    }

    /// Removes the Peek card and returns its web view, for the browser to tear down or keep as a tab.
    func detachPeek() -> WKWebView? {
        guard let p = peek else { return nil }
        peek = nil
        p.disappear()
        if !commandBar.isOpen { restoreContentFocus() }
        return p.webView
    }

    /// Gives the keyboard back to the page this window shows: the Peek card if one is up, else the
    /// active tab's page if it is in this window (not one shown in another window).
    func restoreContentFocus() {
        if let p = peek { window.makeFirstResponder(p.webView); return }
        if let w = activeTab?.webView, w.window === window { window.makeFirstResponder(w) }
        else { window.makeFirstResponder(nil) }
    }
}

/// Window title bar setup: a unified (Safari, Finder) or compact title bar, and where the
/// window buttons ended up, so the sidebar can line its own buttons up with them.
extension BrowserWindow {
    struct ChromeMetrics {
        var titlebarHeight: CGFloat
        /// Right edge of the zoom button in window coordinates; 0 when hidden.
        var trafficLightsMaxX: CGFloat
        var fullScreen: Bool
    }

    func applyWindowChrome(style: UIStyle) {
        if style.unifiedTitlebar {
            if window.toolbar == nil {
                // An empty toolbar gives the tall macOS 26 title bar with the window buttons
                // centered in it, like Safari. It draws nothing because the title bar is transparent.
                let tb = NSToolbar(identifier: "ArcLiteMain")
                tb.displayMode = .iconOnly
                tb.allowsUserCustomization = false
                window.toolbar = tb
            }
            window.toolbarStyle = .unified
        } else {
            window.toolbar = nil
            window.toolbarStyle = .automatic
        }
        window.titlebarSeparatorStyle = .none
    }

    func windowChromeMetrics() -> ChromeMetrics {
        let fullScreen = window.styleMask.contains(.fullScreen)
        var h = window.frame.height - window.contentLayoutRect.height
        if fullScreen || h <= 0 { h = window.toolbar == nil ? 28 : 52 }
        var maxX: CGFloat = 0
        if !fullScreen, let zoom = window.standardWindowButton(.zoomButton), let sv = zoom.superview {
            maxX = sv.convert(zoom.frame, to: nil).maxX
        }
        return ChromeMetrics(titlebarHeight: h.rounded(), trafficLightsMaxX: maxX, fullScreen: fullScreen)
    }
}

/// Shown instead of a page that is on screen in another window.
final class ElsewhereView: NSView {
    var onShowHere: (() -> Void)?
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "This tab is open in another window.")
    private let button = NSButton(title: "Show Here", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.image = Icon.image("new-window", size: 40)
        icon.contentTintColor = .tertiaryLabelColor
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.alignment = .center
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        button.bezelStyle = .push
        button.target = self
        button.action = #selector(showHere)
        button.keyEquivalent = "\r"
        let stack = NSStackView(views: [icon, title, detail, button])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(16, after: detail)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -40),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(title t: String, style: UIStyle) {
        title.stringValue = t
        title.font = .systemFont(ofSize: style.font.pointSize + 4, weight: .semibold)
        detail.font = style.font
        icon.image = icon.image?.withSymbolConfiguration(.init(pointSize: style.font.pointSize * 3, weight: .light))
    }

    @objc private func showHere() { onShowHere?() }
}

/// Arc's Peek: a page in a floating glass card over the current one. Escape or a click outside
/// closes it; the expand button keeps it as a tab.
final class PeekView: NSView {
    let webView: WKWebView
    private unowned let browser: BrowserController
    private let backdrop = NSView()
    private let card = NSView()
    private let bar = GlassSurface()
    private let host = NSTextField(labelWithString: "")
    private var observation: NSKeyValueObservation?
    private var style = UIStyle.current

    init(webView: WKWebView, browser: BrowserController) {
        self.webView = webView
        self.browser = browser
        super.init(frame: .zero)
        wantsLayer = true
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor
        backdrop.autoresizingMask = [.width, .height]
        addSubview(backdrop)

        card.wantsLayer = true
        card.layer?.cornerRadius = style.panelRadius
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = true
        card.layer?.borderWidth = 0.5
        card.layer?.borderColor = NSColor.separatorColor.cgColor
        let shadowHost = NSView()
        shadowHost.wantsLayer = true
        shadowHost.shadow = NSShadow()
        shadowHost.layer?.shadowColor = NSColor.black.cgColor
        shadowHost.layer?.shadowOpacity = 0.3
        shadowHost.layer?.shadowRadius = 24
        shadowHost.layer?.shadowOffset = CGSize(width: 0, height: -8)
        addSubview(shadowHost)
        shadowHost.addSubview(card)
        card.addSubview(webView)

        let close = ToolbarButton(icon: "close", label: "Close Peek (Esc)", target: nil, action: #selector(closeClicked))
        close.target = self
        let expand = ToolbarButton(icon: "expand", label: "Open as Tab", target: nil, action: #selector(expandClicked))
        expand.target = self
        host.lineBreakMode = .byTruncatingMiddle
        host.textColor = .secondaryLabelColor
        host.font = .systemFont(ofSize: style.font.pointSize, weight: .medium)
        let stack = NSStackView(views: [close, host, expand])
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.configure(style: style, radius: style.controlHeight / 2 + 4, material: .popover)
        bar.content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bar.content.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: bar.content.trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: bar.content.centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: style.controlHeight),
            close.heightAnchor.constraint(equalToConstant: style.controlHeight),
            expand.widthAnchor.constraint(equalToConstant: style.controlHeight),
            expand.heightAnchor.constraint(equalToConstant: style.controlHeight),
        ])
        for b in [close, expand] { b.apply(style: style, color: .secondaryLabelColor) }
        addSubview(bar)
        observation = webView.observe(\.url, options: [.initial, .new]) { [weak self] w, _ in
            self?.host.stringValue = w.url?.host ?? ""
            self?.needsLayout = true
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private var shadowHost: NSView { card.superview! }

    override func layout() {
        super.layout()
        let b = bounds
        let barH = style.controlHeight + 8
        let w = min(b.width - 48, max(b.width * 0.86, 480)), h = b.height - barH - 40
        let cardFrame = NSRect(x: ((b.width - w) / 2).rounded(), y: 16, width: w, height: max(0, h))
        shadowHost.frame = cardFrame
        card.frame = shadowHost.bounds
        webView.frame = card.bounds
        webView.autoresizingMask = [.width, .height]
        let bw = min(w, max(220, host.intrinsicContentSize.width + 2 * style.controlHeight + 40))
        bar.frame = NSRect(x: (cardFrame.midX - bw / 2).rounded(), y: cardFrame.maxY + 8, width: bw, height: barH)
    }

    func appear() {
        alphaValue = 0
        if style.moves { shadowHost.layer?.transform = CATransform3DMakeTranslation(0, -16, 0) }
        style.animate { [self] in
            animator().alphaValue = 1
            shadowHost.layer?.transform = CATransform3DIdentity
        }
    }

    func disappear() {
        observation = nil
        style.animate({ [self] in animator().alphaValue = 0 }) { [weak self] in self?.removeFromSuperview() }
    }

    // A click on the dimmed page around the card closes Peek.
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !shadowHost.frame.contains(p) && !bar.frame.contains(p) { browser.closePeek() }
    }
    override var mouseDownCanMoveWindow: Bool { false }

    @objc private func closeClicked() { browser.closePeek() }
    @objc private func expandClicked() { browser.openPeekAsTab() }
}
