import Foundation

/// Changes one setting in the text of a config file and leaves every other line alone,
/// so comments and the user's own layout survive edits made from the Settings window.
enum ConfigEditor {
    static func set(_ key: String, to value: String, in text: String) -> String {
        // A leading BOM would hide the first line's key; edit without it and put it back.
        if text.unicodeScalars.first == "\u{FEFF}" {
            return "\u{FEFF}" + set(key, to: value, in: String(text.unicodeScalars.dropFirst()))
        }
        // Same line endings as the parser (LF, CRLF, lone CR); the file keeps the style it had.
        let newline = lineEnding(of: text)
        var lines = splitLines(text)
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
        return lines.joined(separator: newline)
    }

    /// The file's first line break: "\r\n", "\r" or "\n" (the default for a file with none).
    static func lineEnding(of text: String) -> String {
        let u = Array(text.unicodeScalars)
        guard let i = u.firstIndex(where: { $0 == "\n" || $0 == "\r" }) else { return "\n" }
        if u[i] == "\n" { return "\n" }
        return i + 1 < u.count && u[i + 1] == "\n" ? "\r\n" : "\r"
    }

    /// Splits on CRLF, LF or a lone CR. Unlike components(separatedBy:), "\r\n" is one break, not two.
    static func splitLines(_ text: String) -> [String] {
        var out: [String] = [], cur = ""
        var it = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = nil
        while let c = pending ?? it.next() {
            pending = nil
            if c == "\n" { out.append(cur); cur = ""; continue }
            if c == "\r" {
                out.append(cur); cur = ""
                if let n = it.next(), n != "\n" { pending = n }
                continue
            }
            cur.unicodeScalars.append(c)
        }
        out.append(cur)
        return out
    }
}
