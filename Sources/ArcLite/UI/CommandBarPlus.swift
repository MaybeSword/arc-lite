import AppKit

/// Command bar additions: calculator, unit and time-zone conversion, and Run Shortcut.
extension CommandBar {
    func shortcutItems(_ name: String, names: [String], limit: Int) -> [Item] {
        let found = ShortcutRunner.matches(names, query: name)
        var out: [Item] = []
        if !found.isEmpty {
            for shortcut in found.prefix(limit) {
                out.append(Item(title: shortcut, subtitle: "Run Shortcut", icon: "code") { [weak browser] in
                    ShortcutRunner.run(shortcut)
                    browser?.showNotice("Running shortcut “\(shortcut)”")
                })
            }
        } else if name.isEmpty {
            out.append(Item(title: names.isEmpty ? "No shortcuts found" : "Type a shortcut name",
                            subtitle: names.isEmpty ? "Create shortcuts in the Shortcuts app" : "\(names.count) shortcut(s)",
                            icon: "code") {})
        } else if names.isEmpty {
            out.append(Item(title: "Run Shortcut “\(name)”", subtitle: "Press Enter to run", icon: "code") { [weak browser] in
                ShortcutRunner.run(name)
                browser?.showNotice("Running shortcut “\(name)”")
            })
        } else {
            out.append(Item(title: "No shortcuts match “\(name)”", subtitle: "\(names.count) shortcut(s) available", icon: "help") {})
        }
        return out
    }

    /// Calculator, unit conversion and time-zone conversion rows for a plain query.
    func smartItems(_ q: String) -> [Item] {
        let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let expression = text.hasPrefix("=") ? String(text.dropFirst()) : text
        if text.contains(where: { $0.isNumber }), (text.hasPrefix("=") || !Calculator.isPlainNumber(text)),
           let calc = Calculator.result(for: expression) {
            return [Item(title: "= \(calc)", subtitle: "Calculator · Enter copies", icon: "plus") { [weak browser] in
                Self.copyToPasteboard(calc, notice: "Copied \(calc)", browser: browser)
            }]
        }
        if let conv = UnitConverter.convert(text) {
            return [Item(title: "= \(conv.formatted)", subtitle: "Convert · \(conv.summary)", icon: "reload") { [weak browser] in
                Self.copyToPasteboard(conv.formatted, notice: "Copied \(conv.formatted)", browser: browser)
            }]
        }
        if let tz = TimeZoneConverter.convert(text) {
            return [Item(title: "= \(tz.text)", subtitle: "Time · \(tz.sourceZone) → \(tz.targetZone)", icon: "clock") { [weak browser] in
                Self.copyToPasteboard(tz.text, notice: "Copied \(tz.text)", browser: browser)
            }]
        }
        return []
    }

    private static func copyToPasteboard(_ value: String, notice: String, browser: BrowserController?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        browser?.showNotice(notice)
    }
}
