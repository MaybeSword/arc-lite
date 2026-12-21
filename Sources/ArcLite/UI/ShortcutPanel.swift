import AppKit
import SwiftUI

enum ShortcutList {
    struct Row: Identifiable {
        let id: KeyCombo
        let title: String
        let keys: String
    }

    struct Group: Identifiable {
        let id: String
        let rows: [Row]
    }

    private static func category(_ action: String) -> String {
        switch action.split(separator: ":").first {
        case "new-tab", "close-tab", "reopen-closed-tab", "next-tab", "previous-tab", "goto-tab",
             "last-tab", "pin-tab", "duplicate-tab", "close-other-tabs", "clear-today", "new-folder":
            return "Tabs"
        case "new-window", "new-private-window", "reopen-closed-window", "keep-little-window",
             "next-space", "previous-space", "goto-space", "split-view", "toggle-sidebar":
            return "Windows & Spaces"
        case "back", "forward", "reload", "hard-reload", "focus-address", "command-bar", "downloads":
            return "Navigation"
        case "volume-up", "volume-down", "volume-reset", "mute-tab", "picture-in-picture":
            return "Media"
        case "open-settings", "open-config", "reload-config", "import-arc", "stop-remote-control":
            return "ArcLite"
        case "web-inspector", "view-source": return "Developer"
        default: return "Page"
        }
    }

    static func groups(_ table: [KeyCombo: String], query: String) -> [Group] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let combos = terms.filter { $0.contains("+") }.compactMap { KeyCombo.parse($0).combo }
        let words = terms.filter { !$0.contains("+") || KeyCombo.parse($0).combo == nil }
        var sections: [String: [Row]] = [:]
        for (combo, action) in table where combos.allSatisfy({ $0 == combo }) {
            let section = category(action)
            let title = action.replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: ":", with: " ").capitalized
                .replacingOccurrences(of: "Goto ", with: "Go to ")
                .replacingOccurrences(of: "Url", with: "URL")
            let flags = NSEvent.ModifierFlags(rawValue: combo.modifiers)
            let modifiers: [(NSEvent.ModifierFlags, String, String)] = [
                (.control, "⌃", "ctrl control"), (.option, "⌥", "alt opt option"),
                (.shift, "⇧", "shift"), (.command, "⌘", "cmd command")
            ]
            let active = modifiers.filter { flags.contains($0.0) }
            let key = combo.key == " " ? "Space" : combo.key.capitalized
            let keys = active.map { $0.1 }.joined() + key
            let names = active.map { $0.2 }.joined(separator: " ")
            let search = "\(section) \(action) \(title) \(keys) \(names)".lowercased()
            guard words.allSatisfy({ search.contains($0) }) else { continue }
            sections[section, default: []].append(Row(id: combo, title: title, keys: keys))
        }
        return sections.map { section, rows in
            Group(id: section, rows: rows.sorted { ($0.title, $0.id.sortKey) < ($1.title, $1.id.sortKey) })
        }.sorted { $0.id < $1.id }
    }
}

private struct ShortcutView: View {
    @State private var query = ""
    @FocusState private var searching: Bool
    let table: [KeyCombo: String]

    var body: some View {
        let groups = ShortcutList.groups(table, query: query)
        VStack(spacing: 0) {
            TextField("Search actions, categories or keys", text: $query)
                .textFieldStyle(.roundedBorder).focused($searching).padding()
            Divider()
            List {
                ForEach(groups) { group in
                    Section(group.id) {
                        ForEach(group.rows) { row in
                            HStack {
                                Text(row.title)
                                Spacer()
                                Text(row.keys).fontWeight(.medium)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                            }
                        }
                    }
                }
            }
            .overlay {
                if groups.isEmpty {
                    Text(table.isEmpty ? "No active shortcuts" : "No matching shortcuts").foregroundStyle(.secondary)
                }
            }
        }
        .frame(minWidth: 340, minHeight: 260)
        .onAppear { searching = true }
    }
}

final class ShortcutPanel: NSPanel {
    static let shared: ShortcutPanel = {
        let panel = ShortcutPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 540),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "Keyboard Shortcuts"
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 340, height: 260)
        panel.center()
        ConfigManager.shared.observe { [weak panel] config, changed in
            guard changed.contains("keybind"), let host = panel?.contentView as? NSHostingView<ShortcutView> else { return }
            host.rootView = ShortcutView(table: Keybinds.table(from: config))
        }
        return panel
    }()

    func showShortcuts() {
        contentView = NSHostingView(rootView: ShortcutView(table: Keybinds.table(from: ConfigManager.shared.config)))
        makeKeyAndOrderFront(nil)
    }

    override func cancelOperation(_ sender: Any?) { close() }
}
