import AppKit

/// Shown once, the first time ArcLite opens. Four lines about what's different, and a way to
/// bring Spaces and pinned tabs over from Arc.
final class WelcomeWindow: NSWindowController {
    private weak var browser: BrowserController?

    static var marker: URL { SavedState.directory.appendingPathComponent("welcome-shown") }

    /// Not for measurement runs, and only once per profile.
    static var shouldShow: Bool {
        CLI.openURLsFile == nil && !FileManager.default.fileExists(atPath: marker.path)
    }

    init(browser: BrowserController) {
        self.browser = browser
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 380),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.titlebarSeparatorStyle = .none
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        super.init(window: w)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 72).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 72).isActive = true

        let title = NSTextField(labelWithString: "Welcome to ArcLite")
        title.font = .systemFont(ofSize: 22, weight: .semibold)

        func line(_ iconName: String, _ text: String) -> NSView {
            let i = NSImageView(image: Icon.image(iconName, size: 18))
            i.contentTintColor = .controlAccentColor
            i.widthAnchor.constraint(equalToConstant: 18).isActive = true
            let t = NSTextField(wrappingLabelWithString: text)
            t.preferredMaxLayoutWidth = 300
            let row = NSStackView(views: [i, t])
            row.alignment = .top
            row.spacing = 12
            return row
        }

        let lines = NSStackView(views: [
            line("spaces", "Each Space keeps its own tabs and logins. Switch with ⌃1, ⌃2 and so on."),
            line("search", "⌘K finds open tabs, history and commands."),
            line("pin", "Pinned tabs stay. Other tabs are archived after 12 hours, like in Arc."),
            line("settings", "⌘, has the basics. Everything else is in one text file."),
        ])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = 14

        let start = NSButton(title: "Start Browsing", target: self, action: #selector(done))
        start.keyEquivalent = "\r"
        start.controlSize = .large
        var buttons: [NSView] = [start]
        if let arc = browser?.config.path("arc-import-path"), FileManager.default.fileExists(atPath: arc.path) {
            let importButton = NSButton(title: "Import from Arc", target: self, action: #selector(importArc))
            importButton.controlSize = .large
            buttons.insert(importButton, at: 0)
        }
        let buttonRow = NSStackView(views: buttons)
        buttonRow.spacing = 10

        let stack = NSStackView(views: [icon, title, lines, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 18
        stack.setCustomSpacing(10, after: icon)
        stack.setCustomSpacing(26, after: lines)
        stack.edgeInsets = NSEdgeInsets(top: 40, left: 36, bottom: 28, right: 36)
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: glass.topAnchor),
            stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            glass.widthAnchor.constraint(equalToConstant: 420),
        ])
        window?.contentView = glass
    }

    func show(over parent: NSWindow?) {
        guard let w = window else { return }
        w.layoutIfNeeded()
        if let p = parent {
            w.setFrameOrigin(NSPoint(x: p.frame.midX - w.frame.width / 2, y: p.frame.midY - w.frame.height / 2 + 40))
        } else {
            w.center()
        }
        // A first launch has no tabs, so the command bar is already up; it waits until this is closed.
        browser?.commandBar.hide()
        w.makeKeyAndOrderFront(nil)
        try? Data().write(to: Self.marker)
    }

    @objc private func done() {
        close()
        if browser?.activeTab == nil { browser?.commandBar.show(newTab: true) }
    }

    @objc private func importArc() {
        close()
        browser?.perform("import-arc")
    }
}
