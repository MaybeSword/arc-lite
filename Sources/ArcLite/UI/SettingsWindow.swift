import AppKit

/// The few settings people change often, plus memory per Space. Everything else is in the config
/// file, and this window writes to that same file, so the two never disagree.
final class SettingsWindow: NSWindowController, NSWindowDelegate {
    private weak var browser: BrowserController?
    private let suspendPopup = NSPopUpButton()
    private let pinnedCheck = NSButton(checkboxWithTitle: "Suspend pinned tabs too", target: nil, action: nil)
    private let blockingCheck = NSButton(checkboxWithTitle: "Block ads and trackers", target: nil, action: nil)
    private let memoryGrid = NSGridView()
    private let totalLabel = NSTextField(labelWithString: "")
    private let defaultButton = NSButton(title: "Make ArcLite the Default Browser", target: nil, action: nil)
    private let defaultLabel = NSTextField(labelWithString: "")
    private var timer: Timer?

    private static let choices: [(String, String)] = [
        ("0", "Never"), ("5m", "5 minutes"), ("15m", "15 minutes"), ("30m", "30 minutes"),
        ("1h", "1 hour"), ("2h", "2 hours"), ("4h", "4 hours"),
    ]

    init(browser: BrowserController) {
        self.browser = browser
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
                         styleMask: [.titled, .closable], backing: .buffered, defer: true)
        w.title = "Settings"
        w.isReleasedWhenClosed = false
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        super.init(window: w)
        w.delegate = self
        build()
        refreshControls()
        ConfigManager.shared.observe { [weak self] _, changed in
            if !changed.isDisjoint(with: ["tab-discard-timeout", "tab-discard-pinned", "content-blocking"]) { self?.refreshControls() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func heading(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        return l
    }

    private func note(_ s: String) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        l.textColor = .secondaryLabelColor
        l.preferredMaxLayoutWidth = 392
        return l
    }

    @objc private func importArc() {
        window?.close()
        browser?.window.makeKeyAndOrderFront(nil)
        browser?.perform("import-arc")
    }

    private func build() {
        suspendPopup.target = self
        suspendPopup.action = #selector(suspendChanged)
        pinnedCheck.target = self
        pinnedCheck.action = #selector(pinnedChanged)
        blockingCheck.target = self
        blockingCheck.action = #selector(blockingChanged)

        let suspendRow = NSStackView(views: [NSTextField(labelWithString: "Suspend background tabs after"), suspendPopup])
        suspendRow.spacing = 8

        memoryGrid.columnSpacing = 10
        memoryGrid.rowSpacing = 6
        totalLabel.textColor = .secondaryLabelColor
        totalLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        defaultButton.target = self
        defaultButton.action = #selector(makeDefault)
        defaultLabel.textColor = .secondaryLabelColor
        let defaultRow = NSStackView(views: [defaultButton, defaultLabel])
        defaultRow.spacing = 8

        let openConfig = NSButton(title: "Open Config File", target: self, action: #selector(openConfig))
        let footer = NSStackView(views: [note("Everything else is in the config file."), openConfig])
        footer.spacing = 12

        let stack = NSStackView(views: [
            heading("Tabs"), suspendRow, pinnedCheck,
            note("Suspended tabs are unloaded from memory and reload when you select them. Tabs playing sound or using the camera or microphone are never suspended."),
            heading("Privacy"), blockingCheck,
            note("Uses the EasyList and EasyPrivacy lists. Pages also load faster and use less memory. Reload open pages after changing this."),
            heading("Memory"), memoryGrid, totalLabel,
            heading("Default Browser"), defaultRow,
            NSButton(title: "Import from Arc…", target: self, action: #selector(importArc)),
            footer,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(22, after: stack.views[3])
        stack.setCustomSpacing(22, after: stack.views[6])
        stack.setCustomSpacing(22, after: totalLabel)
        stack.setCustomSpacing(22, after: defaultRow)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: 440),
        ])
        window?.contentView = content
    }

    private func refreshControls() {
        let c = ConfigManager.shared.config
        let current = c.duration("tab-discard-timeout")
        suspendPopup.removeAllItems()
        var choices = Self.choices
        if !choices.contains(where: { (ConfigValue.duration($0.0) ?? -1) == current }) {
            choices.append((c.string("tab-discard-timeout"), "\(c.string("tab-discard-timeout")) (from config)"))
        }
        for (value, title) in choices {
            suspendPopup.addItem(withTitle: title)
            suspendPopup.lastItem?.representedObject = value
            if (ConfigValue.duration(value) ?? -1) == current { suspendPopup.select(suspendPopup.lastItem) }
        }
        pinnedCheck.state = c.bool("tab-discard-pinned") ? .on : .off
        blockingCheck.state = c.bool("content-blocking") ? .on : .off
        refreshDefault()
    }

    private func refreshDefault() {
        let isDefault = DefaultBrowser.isDefault
        defaultButton.isHidden = isDefault
        defaultButton.isEnabled = DefaultBrowser.canSet
        defaultLabel.stringValue = isDefault ? "ArcLite is your default browser." : DefaultBrowser.canSet ? "" : "Run ArcLite.app to set this."
    }

    /// One row per Space plus the app's own row. Rebuilt only when the Spaces change; the 2 second
    /// refresh just updates the text.
    private var rowSpaces: [ObjectIdentifier] = []
    private var rowLabels: [(tabs: NSTextField, mb: NSTextField)] = []
    private let appMB = NSTextField(labelWithString: "")

    private func number() -> NSTextField {
        let l = NSTextField(labelWithString: "")
        l.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        l.alignment = .right
        return l
    }

    private func rebuildRows(for spaces: [Space]) {
        for v in memoryGrid.subviews { v.removeFromSuperview() }
        while memoryGrid.numberOfRows > 0 { memoryGrid.removeRow(at: 0) }
        rowLabels = []
        for s in spaces {
            let icon = NSImageView(image: SpaceIcon.image(for: s.spec, size: 14, color: .secondaryLabelColor))
            let tabs = NSTextField(labelWithString: "")
            tabs.textColor = .secondaryLabelColor
            let mb = number()
            memoryGrid.addRow(with: [icon, NSTextField(labelWithString: s.spec.name), tabs, mb])
            rowLabels.append((tabs, mb))
        }
        appMB.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        appMB.alignment = .right
        memoryGrid.addRow(with: [NSGridCell.emptyContentView, NSTextField(labelWithString: "ArcLite itself"),
                                 NSGridCell.emptyContentView, appMB])
        memoryGrid.column(at: 0).width = 16
        memoryGrid.column(at: 1).width = 150
        memoryGrid.column(at: 2).width = 120
        memoryGrid.column(at: 3).width = 70
        memoryGrid.column(at: 3).xPlacement = .trailing
        rowSpaces = spaces.map(ObjectIdentifier.init)
    }

    private func refreshMemory() {
        guard let browser else { return }
        if browser.spaces.map(ObjectIdentifier.init) != rowSpaces { rebuildRows(for: browser.spaces) }
        let usage = MemoryStats.usage(of: browser.spaces)
        for (u, labels) in zip(usage, rowLabels) {
            labels.tabs.stringValue = u.loadedTabs == 1 ? "1 tab loaded" : "\(u.loadedTabs) tabs loaded"
            labels.mb.stringValue = MemoryStats.format(u.bytes)
        }
        let app = MemoryStats.appFootprint
        appMB.stringValue = MemoryStats.format(app)
        let total = usage.reduce(app) { $0 + $1.bytes }
        totalLabel.stringValue = "\(MemoryStats.format(total)) in all. WebKit's network and graphics helpers add a little more."
    }

    func show() {
        refreshControls()
        refreshMemory()
        window?.layoutIfNeeded()
        if window?.isVisible == false { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refreshMemory() }
        timer?.tolerance = 0.5
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }

    @objc private func suspendChanged() {
        guard let v = suspendPopup.selectedItem?.representedObject as? String else { return }
        ConfigManager.shared.set("tab-discard-timeout", v)
    }

    @objc private func pinnedChanged() {
        ConfigManager.shared.set("tab-discard-pinned", pinnedCheck.state == .on ? "true" : "false")
    }

    @objc private func blockingChanged() {
        ConfigManager.shared.set("content-blocking", blockingCheck.state == .on ? "true" : "false")
    }

    @objc private func openConfig() { ConfigManager.shared.openInEditor() }

    @objc private func makeDefault() {
        DefaultBrowser.userRequestedMakeDefault { [weak self] in self?.refreshDefault() }
    }
}
