import Foundation

/// Changes one setting in the text of a config file and leaves every other line alone,
/// so comments and the user's own layout survive edits made from the Settings window.
enum ConfigEditor {
    static func set(_ key: String, to value: String, in text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        func keyOf(_ line: String, commented: Bool) -> String? {
            var t = line.trimmingCharacters(in: .whitespaces)
            if commented {
                guard t.hasPrefix("#") else { return nil }
                t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if t.hasPrefix("#") {
                return nil
            }
            guard let eq = t.firstIndex(of: "=") else { return nil }
            return t[..<eq].trimmingCharacters(in: .whitespaces)
        }
        let newLine = "\(key) = \(value)"
        // The last live line wins when the parser reads the file, so that's the one to change.
        if let i = lines.lastIndex(where: { keyOf($0, commented: false) == key }) {
            lines[i] = newLine
        } else if let i = lines.lastIndex(where: { keyOf($0, commented: true) == key }) {
            // The default file lists every option commented out; put the value right under its entry.
            lines.insert(newLine, at: i + 1)
        } else {
            if let last = lines.last, last.isEmpty { lines.removeLast() }
            lines.append(newLine)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}
