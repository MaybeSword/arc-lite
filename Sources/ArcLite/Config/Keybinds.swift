import AppKit

struct KeyCombo: Hashable {
    let modifiers: NSEvent.ModifierFlags.RawValue
    let key: String

    static let relevant: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    /// Named keys → the character `charactersIgnoringModifiers` reports (or a keyCode name).
    static let named: [String: String] = [
        "comma": ",", "period": ".", "slash": "/", "backslash": "\\", "semicolon": ";", "quote": "'",
        "minus": "-", "equal": "=", "plus": "=", "grave": "`", "bracketleft": "[", "bracketright": "]",
        "space": " ", "tab": "tab", "enter": "enter", "return": "enter", "escape": "escape", "esc": "escape",
        "left": "left", "right": "right", "up": "up", "down": "down", "delete": "delete", "backspace": "delete",
        "home": "home", "end": "end", "pageup": "pageup", "pagedown": "pagedown",
    ]

    static func parse(_ s: String) -> (combo: KeyCombo?, error: String?) {
        let parts = s.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.last, !last.isEmpty else { return (nil, "keybind \"\(s)\" has no key") }
        var mods: NSEvent.ModifierFlags = []
        for m in parts.dropLast() {
            switch m {
            case "cmd", "command", "super": mods.insert(.command)
            case "ctrl", "control": mods.insert(.control)
            case "alt", "opt", "option": mods.insert(.option)
            case "shift": mods.insert(.shift)
            default: return (nil, "unknown modifier \"\(m)\"")
            }
        }
        let key: String
        if let n = named[last] { key = n }
        else if last.count == 1 { key = last }
        else if last.hasPrefix("f"), let n = Int(last.dropFirst()), (1...20).contains(n) { key = last }
        else { return (nil, "unknown key \"\(last)\"") }
        return (KeyCombo(modifiers: mods.rawValue, key: key), nil)
    }

    init(modifiers: NSEvent.ModifierFlags.RawValue, key: String) {
        self.modifiers = modifiers
        self.key = key
    }

    init?(event: NSEvent) {
        let mods = event.modifierFlags.intersection(Self.relevant)
        let special: [UInt16: String] = [48: "tab", 36: "enter", 76: "enter", 53: "escape", 123: "left", 124: "right",
                                         125: "down", 126: "up", 51: "delete", 115: "home", 119: "end",
                                         116: "pageup", 121: "pagedown", 49: " ",
                                         122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6",
                                         98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12",
                                         105: "f13", 107: "f14", 113: "f15", 106: "f16", 64: "f17",
                                         79: "f18", 80: "f19", 90: "f20"]
        var key: String
        if let s = special[event.keyCode] { key = s }
        else {
            // With shift, charactersIgnoringModifiers gives the shifted symbol on some layouts; use the unshifted one.
            guard let c = event.charactersIgnoringModifiers?.lowercased(), !c.isEmpty else { return nil }
            key = c
            if mods.contains(.shift), let base = Self.unshifted[c] { key = base }
        }
        self.init(modifiers: mods.rawValue, key: key)
    }

    /// The menu key equivalent for this combo (shown in menus; nil for keys menus can't show).
    var menuEquivalent: (key: String, modifiers: NSEvent.ModifierFlags)? {
        let special: [String: Int] = ["left": NSLeftArrowFunctionKey, "right": NSRightArrowFunctionKey,
                                      "up": NSUpArrowFunctionKey, "down": NSDownArrowFunctionKey,
                                      "home": NSHomeFunctionKey, "end": NSEndFunctionKey,
                                      "pageup": NSPageUpFunctionKey, "pagedown": NSPageDownFunctionKey]
        let text: [String: String] = ["tab": "\t", "enter": "\r", "escape": "\u{1b}", "delete": "\u{8}"]
        let s: String
        if let c = special[key], let u = UnicodeScalar(c) { s = String(Character(u)) }
        else if let t = text[key] { s = t }
        else if key.count > 1, key.hasPrefix("f"), let n = Int(key.dropFirst()), let u = UnicodeScalar(NSF1FunctionKey + n - 1) { s = String(Character(u)) }
        else if key.count == 1 { s = key }
        else { return nil }
        return (s, NSEvent.ModifierFlags(rawValue: modifiers))
    }

    /// Orders combos so a menu shows the same one each time: fewer modifiers first.
    var sortKey: String { "\(NSEvent.ModifierFlags(rawValue: modifiers).intersection(Self.relevant).rawValue.nonzeroBitCount)\(modifiers)\(key)" }

    static let unshifted: [String: String] = ["<": ",", ">": ".", "?": "/", "|": "\\", ":": ";", "\"": "'",
                                              "_": "-", "+": "=", "~": "`", "{": "[", "}": "]",
                                              "!": "1", "@": "2", "#": "3", "$": "4", "%": "5",
                                              "^": "6", "&": "7", "*": "8", "(": "9", ")": "0"]
}

enum Keybinds {
    /// Builds the binding table from the config's `keybind` values (defaults + user additions).
    static func table(from config: Config) -> [KeyCombo: String] {
        var t: [KeyCombo: String] = [:]
        for v in config.all("keybind") {
            if v == "clear" { t.removeAll(); continue }
            guard let eq = v.lastIndex(of: "=") else { continue }
            let action = String(v[v.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            guard let combo = KeyCombo.parse(String(v[..<eq])).combo else { continue }
            if action == "unbind" { t.removeValue(forKey: combo) } else { t[combo] = action }
        }
        return t
    }
}
