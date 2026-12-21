import AppKit

/// Parsing helpers for typed values. Shared by validation and the typed accessors.
enum ConfigValue {
    static func bool(_ v: String) -> Bool? {
        switch v.lowercased() {
        case "true", "yes", "on", "1": return true
        case "false", "no", "off", "0": return false
        default: return nil
        }
    }

    /// Seconds. "90s", "15m", "1h30m", "2d", "0".
    static func duration(_ v: String) -> TimeInterval? {
        let s = v.lowercased().replacingOccurrences(of: " ", with: "")
        if s == "0" { return 0 }
        // Negative, NaN and infinite times make no sense and would break timers.
        if let plain = Double(s) { return plain.isFinite && plain >= 0 ? plain : nil }
        var total: TimeInterval = 0, num = "", any = false
        for ch in s {
            if ch.isNumber || ch == "." { num.append(ch); continue }
            guard let n = Double(num) else { return nil }
            switch ch {
            case "s": total += n
            case "m": total += n * 60
            case "h": total += n * 3600
            case "d": total += n * 86400
            default: return nil
            }
            num = ""; any = true
        }
        return any && num.isEmpty && total.isFinite ? total : nil
    }

    /// Bytes. "512MB", "2GB", "1.5TB", "0". A bare number means MB, not bytes.
    static func bytes(_ v: String) -> UInt64? {
        let s = v.lowercased().replacingOccurrences(of: " ", with: "")
        if s == "0" { return 0 }
        let units: [(String, Double)] = [("tb", 1e12), ("gb", 1e9), ("mb", 1e6), ("kb", 1e3), ("b", 1)]
        let parsed: Double?
        if let (suffix, scale) = units.first(where: { s.hasSuffix($0.0) }) {
            parsed = Double(s.dropLast(suffix.count)).map { $0 * scale }
        } else {
            parsed = Double(s).map { $0 * 1e6 }
        }
        guard let n = parsed, n.isFinite, n >= 0, n < 0x1p64 else { return nil }
        return UInt64(n)
    }

    /// Smallest non-zero memory budget allowed: below this, background tabs would be unloaded on
    /// nearly every tick since the app's own footprint already exceeds it.
    static let minMemoryBudget: UInt64 = 512 * 1_000_000

    /// `memory-budget`, clamped up to `minMemoryBudget` when set but below it (0 stays off).
    static func memoryBudget(_ v: String) -> UInt64 {
        guard let raw = bytes(v), raw > 0 else { return 0 }
        if raw < minMemoryBudget {
            Log.write("memory-budget: \(v) is below the \(minMemoryBudget / 1_000_000)MB minimum; using that instead")
            return minMemoryBudget
        }
        return raw
    }

    static func rgba(_ v: String) -> (CGFloat, CGFloat, CGFloat, CGFloat)? {
        var h = v.trimmingCharacters(in: .whitespaces)
        guard h.hasPrefix("#") else { return nil }
        h.removeFirst()
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6 || h.count == 8, let n = UInt64(h, radix: 16) else { return nil }
        let c = h.count == 6 ? (n << 8) | 0xff : n
        return (CGFloat((c >> 24) & 0xff) / 255, CGFloat((c >> 16) & 0xff) / 255,
                CGFloat((c >> 8) & 0xff) / 255, CGFloat(c & 0xff) / 255)
    }

    static func color(_ v: String) -> NSColor? {
        rgba(v).map { NSColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: $0.3) }
    }

    static func expandPath(_ p: String, relativeTo base: URL? = nil) -> URL {
        let expanded = (p as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded) }
        return (base ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).appendingPathComponent(expanded)
    }
}

struct Diagnostic: CustomStringConvertible {
    let file: URL?
    let line: Int
    let message: String
    var description: String {
        let name = file.map { $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") } ?? "config"
        return line > 0 ? "\(name):\(line): \(message)" : "\(name): \(message)"
    }
}

/// One `key = value` the user wrote, with where it came from.
struct Entry {
    let key: String
    let value: String
    let file: URL
    let line: Int
}

/// Whether the top-level config file itself was read. A reload that can't read it keeps the last good config.
enum RootStatus: Equatable { case ok, missing, unreadable }

enum ConfigParser {
    /// Reads `file` and everything it includes with `config-file`, in order.
    static func parse(file: URL) -> (entries: [Entry], diagnostics: [Diagnostic], files: [URL], root: RootStatus) {
        var entries: [Entry] = [], diags: [Diagnostic] = [], files: [URL] = []
        var visiting = Set<String>()
        var root = RootStatus.ok
        var loads = 0, totalBytes = 0, limitReported = false

        func load(_ url: URL, optional: Bool, from: (URL, Int)?, depth: Int) {
            let path = url.standardizedFileURL.path
            let isRoot = from == nil
            // Includes are bounded in depth, count and total size, so a long or branching chain can't
            // exhaust the stack or stall launch even though each file is under maxFileSize.
            if depth > maxIncludeDepth || loads >= maxIncludedFiles || totalBytes > maxTotalBytes {
                if !limitReported {
                    limitReported = true
                    diags.append(Diagnostic(file: from?.0, line: from?.1 ?? 0,
                                            message: "config-file \(path): too many or too deeply nested includes (at most \(maxIncludeDepth) deep, \(maxIncludedFiles) files); skipped"))
                }
                return
            }
            loads += 1
            files.append(url.standardizedFileURL)
            if visiting.contains(path) {
                diags.append(Diagnostic(file: from?.0, line: from?.1 ?? 0, message: "config-file \(path) includes itself; skipped"))
                return
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            if size > maxFileSize {
                diags.append(Diagnostic(file: url, line: 0, message: "file is larger than \(maxFileSize / 1_048_576) MB; ignored"))
                if isRoot { root = .unreadable }
                return
            }
            guard let data = try? Data(contentsOf: url) else {
                if isRoot {
                    root = FileManager.default.fileExists(atPath: url.path) ? .unreadable : .missing
                    if root == .unreadable { diags.append(Diagnostic(file: url, line: 0, message: "could not be read")) }
                }
                if !optional && from != nil {
                    diags.append(Diagnostic(file: from?.0, line: from?.1 ?? 0, message: "config-file \(path) could not be read"))
                }
                return
            }
            totalBytes += data.count
            visiting.insert(path)
            defer { visiting.remove(path) }
            for (i, lineText) in lines(of: data).enumerated() {
                guard let rawLine = lineText else {
                    diags.append(Diagnostic(file: url, line: i + 1, message: "line is not valid UTF-8; skipped"))
                    continue
                }
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") { continue }
                guard let eq = line.firstIndex(of: "=") else {
                    diags.append(Diagnostic(file: url, line: i + 1, message: "expected key = value, got \"\(line.prefix(64))\""))
                    continue
                }
                let key = line[..<eq].trimmingCharacters(in: .whitespaces)
                var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") { value = String(value.dropFirst().dropLast()) }
                guard let def = Schema.byKey[key] else {
                    // Suggestions cost an edit distance per option; only work them out for problems that get shown.
                    let hint = diags.count < maxDiagnostics ? suggestion(for: key) : ""
                    diags.append(Diagnostic(file: url, line: i + 1, message: key.isEmpty ? "missing key before =" : "unknown key \"\(key.prefix(64))\"" + hint))
                    continue
                }
                if def.key == "config-file" {
                    if value.isEmpty { continue }
                    let opt = value.hasPrefix("?")
                    let p = opt ? String(value.dropFirst()) : value
                    load(ConfigValue.expandPath(p, relativeTo: url.deletingLastPathComponent()), optional: opt, from: (url, i + 1), depth: depth + 1)
                    continue
                }
                entries.append(Entry(key: key, value: value, file: url, line: i + 1))
            }
        }
        load(file, optional: true, from: nil, depth: 0)
        return (entries, diags, files, root)
    }

    static let maxIncludeDepth = 16
    static let maxIncludedFiles = 64
    static let maxTotalBytes = 16 * 1_048_576

    /// Config files are small; anything bigger is a mistake (or not a config) and would stall the reload.
    static let maxFileSize = 4 * 1_048_576
    /// More problems than this are counted, not listed, so a junk file can't flood the log.
    static let maxDiagnostics = 100

    /// Parser and value problems in file order (include order, then line), at most `maxDiagnostics`
    /// plus one line counting the rest. Everything that shows or logs problems goes through this.
    static func report(_ diags: [Diagnostic], files: [URL]) -> [Diagnostic] {
        var rank: [String: Int] = [:]
        for (i, f) in files.enumerated() where rank[f.standardizedFileURL.path] == nil { rank[f.standardizedFileURL.path] = i }
        // Each file's rank is looked up once per file, not once per comparison.
        var fileRank: [URL: Int] = [:]
        let keyed = diags.enumerated().map { i, d -> (rank: Int, line: Int, i: Int, d: Diagnostic) in
            let r = d.file.map { f in
                if let r = fileRank[f] { return r }
                let r = rank[f.standardizedFileURL.path] ?? Int.max
                fileRank[f] = r
                return r
            } ?? Int.max
            return (r, d.line, i, d)
        }
        let sorted = keyed.sorted { ($0.rank, $0.line, $0.i) < ($1.rank, $1.line, $1.i) }.map(\.d)
        guard sorted.count > maxDiagnostics else { return sorted }
        return Array(sorted.prefix(maxDiagnostics))
            + [Diagnostic(file: files.first, line: 0, message: "\(sorted.count - maxDiagnostics) more problem(s) not shown")]
    }

    /// Splits raw bytes into lines. Accepts LF, CRLF and lone CR endings and a leading UTF-8 BOM
    /// (files edited on Windows). A line that is not valid UTF-8 is nil, so it can be reported by number.
    static func lines(of data: Data) -> [String?] {
        var bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        var out: [String?] = []
        var start = 0, i = 0
        func emit(_ end: Int) {
            let slice = bytes[start..<end]
            out.append(String(bytes: slice, encoding: .utf8))
        }
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x0A || b == 0x0D {
                emit(i)
                if b == 0x0D, i + 1 < bytes.count, bytes[i + 1] == 0x0A { i += 1 }
                start = i + 1
            }
            i += 1
        }
        if start < bytes.count { emit(bytes.count) }
        return out
    }

    private static func suggestion(for key: String) -> String {
        // Edit distance is O(n·m); a long junk key would stall the reload.
        guard key.count <= 64 else { return "" }
        let best = Schema.options.map { ($0.key, distance($0.key, key)) }.min { $0.1 < $1.1 }
        if let best, best.1 <= 3 { return " (did you mean \(best.0)?)" }
        return ""
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var prev = row[0]; row[0] = i
            for j in 1...max(b.count, 1) where !b.isEmpty {
                let tmp = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = tmp
            }
        }
        return row[b.count]
    }
}

/// The effective configuration: defaults overlaid with valid user values.
struct Config: Equatable {
    /// key -> values. Single-valued keys have zero or one value.
    private(set) var values: [String: [String]]

    static let defaults = Config(values: Dictionary(uniqueKeysWithValues: Schema.options.map { ($0.key, $0.defaults) }))

    /// Builds a config from parsed entries. Invalid values keep `previous`'s value (the last good one).
    static func build(entries: [Entry], previous: Config) -> (Config, [Diagnostic]) {
        var cfg = Config.defaults
        var diags: [Diagnostic] = []
        var touchedRepeatable = Set<String>()
        // Repeatable keys with at least one accepted line (or an explicit clear), and the last rejected
        // line of keys that had none: those keep `previous`'s list instead of ending up empty.
        var acceptedRepeatable = Set<String>()
        var rejectedRepeatable: [String: Entry] = [:]
        // Keys set by an earlier valid line of this load: a later bad line keeps that value, not `previous`.
        var setHere = Set<String>()
        for e in entries {
            guard let def = Schema.byKey[e.key] else { continue }
            if def.repeatable {
                if !touchedRepeatable.contains(e.key) {
                    touchedRepeatable.insert(e.key)
                    if !def.appendsToDefaults { cfg.values[e.key] = [] }
                }
                if e.value.isEmpty || e.value == "clear" { cfg.values[e.key] = []; acceptedRepeatable.insert(e.key); continue }
                if let err = def.kind.validate(e.value) {
                    // A broken "Work,..." line keeps the last good "Work,..." line, so a typo in one Space
                    // doesn't make it vanish (and unload its tabs).
                    if !def.appendsToDefaults, let id = identity(e.value),
                       cfg.values[e.key]?.contains(where: { identity($0) == id }) != true,
                       let prev = previous.values[e.key]?.first(where: { identity($0) == id }) {
                        diags.append(Diagnostic(file: e.file, line: e.line, message: "\(e.key): \(err); keeping \(prev)"))
                        cfg.values[e.key, default: []].append(prev)
                        acceptedRepeatable.insert(e.key)
                    } else {
                        diags.append(Diagnostic(file: e.file, line: e.line, message: "\(e.key): \(err); ignored"))
                        rejectedRepeatable[e.key] = e
                    }
                    continue
                }
                if def.appendsToDefaults, let i = cfg.values[e.key]?.firstIndex(of: e.value) {
                    // Uncommenting a default keybind must not list it twice, but it moves to the end: order
                    // matters ("cmd+t=unbind" then "cmd+t=new-tab" must end with cmd+t bound).
                    cfg.values[e.key]?.remove(at: i)
                }
                cfg.values[e.key, default: []].append(e.value)
                acceptedRepeatable.insert(e.key)
            } else {
                if e.value.isEmpty { cfg.values[e.key] = def.defaults; setHere.insert(e.key); continue }
                if let err = def.kind.validate(e.value) {
                    let good = setHere.contains(e.key) ? cfg.values[e.key] : previous.values[e.key]
                    let kept = good?.first ?? "(default)"
                    diags.append(Diagnostic(file: e.file, line: e.line, message: "\(e.key): \(err); keeping \(kept)"))
                    cfg.values[e.key] = good ?? def.defaults
                    continue
                }
                cfg.values[e.key] = [e.value]
                setHere.insert(e.key)
            }
        }
        for (key, e) in rejectedRepeatable where !acceptedRepeatable.contains(key) {
            guard let def = Schema.byKey[key], !def.appendsToDefaults else { continue }
            let kept = previous.values[key] ?? def.defaults
            cfg.values[key] = kept
            diags.append(Diagnostic(file: e.file, line: e.line, message: "\(key): no valid lines; keeping the previous \(kept.count)"))
        }
        return (cfg, diags)
    }

    /// The part of a repeatable value that names it ("Work" in "Work,auto,briefcase"), if it has one.
    private static func identity(_ v: String) -> String? {
        guard let comma = v.firstIndex(of: ",") else { return nil }
        let id = v[..<comma].trimmingCharacters(in: .whitespaces)
        return id.isEmpty ? nil : id
    }

    mutating func set(_ key: String, _ value: String) { values[key] = [value] }

    // MARK: typed accessors (values are already validated)

    func all(_ key: String) -> [String] { values[key] ?? [] }
    func string(_ key: String) -> String { values[key]?.first ?? "" }
    func bool(_ key: String) -> Bool { ConfigValue.bool(string(key)) ?? false }
    func int(_ key: String) -> Int { Int(string(key)) ?? 0 }
    func double(_ key: String) -> Double { Double(string(key)) ?? 0 }
    func cgFloat(_ key: String) -> CGFloat { CGFloat(double(key)) }
    func duration(_ key: String) -> TimeInterval { ConfigValue.duration(string(key)) ?? 0 }
    func bytes(_ key: String) -> UInt64 { ConfigValue.memoryBudget(string(key)) }
    func color(_ key: String) -> NSColor? { ConfigValue.color(string(key)) }
    func path(_ key: String) -> URL? {
        let s = string(key)
        return s.isEmpty ? nil : ConfigValue.expandPath(s, relativeTo: ConfigManager.configDirectory)
    }

    /// Keys whose effective value differs between two configs.
    func changedKeys(from other: Config) -> Set<String> {
        Set(Schema.options.map(\.key).filter { values[$0] != other.values[$0] })
    }

    // MARK: generated text

    /// `--show-config`
    func render() -> String {
        var out: [String] = []
        for def in Schema.options where def.key != "config-file" {
            let vs = all(def.key)
            if vs.isEmpty { out.append("\(def.key) =") }
            for v in vs { out.append("\(def.key) = \(v)") }
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// The file written on first launch: every option present and commented out.
    static func defaultFileText() -> String {
        var out = """
        # ArcLite configuration
        #
        # One "key = value" per line. Lines starting with # are comments.
        # Every option is listed below, commented out, with its default value.
        # Uncomment a line and change it; the browser applies it as soon as you save.
        # Some keys (keybind, space, search-engine, site-css, tab-freeze-exclude) can repeat.
        # An empty value resets a key to its default. Run `ArcLite --list-options` for help.
        # Full docs: docs/config.md in the ArcLite repo.

        """
        for cat in Schema.categories {
            out += "\n# ─── \(cat) " + String(repeating: "─", count: max(0, 60 - cat.count)) + "\n"
            for def in Schema.options where def.category == cat {
                out += "\n# \(def.description)\n"
                out += "# Type: \(def.kind.typeName)" + (def.needsRestart ? " · needs restart" : "") + "\n"
                if def.defaults.isEmpty { out += "# \(def.key) =\n" }
                for v in def.defaults { out += "# \(def.key) = \(v)\n" }
            }
        }
        return out
    }

    /// `--list-options`
    static func optionList() -> String {
        Schema.options.map { def in
            var s = "\(def.key)  [\(def.kind.typeName)]" + (def.repeatable ? " repeatable" : "") + (def.needsRestart ? " (restart)" : "")
            s += "\n    \(def.description)"
            s += "\n    default: " + (def.defaults.isEmpty ? "(unset)" : def.defaults.joined(separator: " | "))
            return s
        }.joined(separator: "\n\n") + "\n"
    }

    /// docs/config.md
    static func markdownDocs() -> String {
        var out = """
        # ArcLite configuration

        > Generated from `Sources/ArcLite/Config/Schema.swift` by `ArcLite --gen-docs`. Do not edit by hand.

        ArcLite reads one plain text file, `~/.config/arclite/config` (or `$XDG_CONFIG_HOME/arclite/config`).
        It is created on first launch with every option commented out. A missing or empty file gives a fully working browser.

        ## Syntax

        - One `key = value` per line. Lines starting with `#` are comments; blank lines are ignored.
        - Values may be wrapped in double quotes. An empty value (`key =`) resets the key to its default.
        - `config-file = path` includes another file at that point. Relative paths are relative to the including file. `?path` makes it optional.
        - Repeatable keys (`keybind`, `space`, `search-engine`, `site-css`, `tab-freeze-exclude`):
          - `keybind` **adds** to the default bindings. `keybind = cmd+t=unbind` removes one; `keybind = clear` removes all.
          - The others **replace** their defaults as soon as you write one line. `key =` (empty) clears the list.
        - Later lines win over earlier lines; included files act as if pasted at the include point.

        ## Reloading and errors

        - The file and all included files are watched (FSEvents). Saving applies changes live.
        - The `reload-config` action (default `cmd+shift+,`) and the command bar entry **Reload Config** reload by hand.
        - A bad line never crashes the browser. Unknown keys are skipped; bad values keep the last good value.
          A small notice at the bottom of the window names the file, line and problem, and the same text goes to the log file.
        - Options marked **restart** take effect on the next launch; the notice says so when you change one.

        ## Command line

        | Flag | Does |
        |---|---|
        | `--show-config` | Print the effective config (defaults + your file) |
        | `--validate-config` | Check the file. Exit 0 if valid, 1 with `file:line: problem` lines if not |
        | `--list-options` | Print every key with its type, default and description |
        | `--default-config` | Print the commented default file |
        | `--gen-docs` | Print this document |
        | `--config PATH` | Use another config file |

        ## Priority rules

        Highest wins:

        1. **Explicit keys** in your config: `accent-color`, `foreground-color`, `window-tint-color`, a Space's own `#color`.
        2. **Theme file** (`theme = name` → `~/.config/arclite/themes/name`), which may set `accent-color`, `foreground-color`, `window-tint-color`, `wallpaper-theme-mode`.
        3. **Wallpaper palette** (`theme = wallpaper`): dominant color → window tint; accents → accent color and `auto` Space colors (Space *n* takes accent *n*).
        4. **System**: macOS accent color and light/dark setting.

        Light or dark: `wallpaper-theme-mode = light|dark` forces it; `auto` uses the theme file, then wallpaper brightness, then the system.

        Text readability always wins over color choice: any text color (including a manual `foreground-color` or an accent used for text) is lightened or darkened until it reaches `min-text-contrast` against the computed sidebar background.

        Tabs: `tab-freeze-exclude` beats both timeouts. On battery power `battery-freeze-after` (when set) replaces `tab-freeze-timeout` as the freeze threshold, so background tabs pause sooner; it never changes discarding or archiving. The active tab is never frozen or discarded. Pinned tabs are frozen and discarded like others but never archived.

        ## Options

        """
        for cat in Schema.categories {
            out += "\n### \(cat)\n\n| Key | Type | Default | Description |\n|---|---|---|---|\n"
            for def in Schema.options where def.category == cat {
                let d = def.defaults.isEmpty ? "*(unset)*" : def.defaults.map { "`\($0)`" }.joined(separator: "<br>")
                var desc = def.description.replacingOccurrences(of: "|", with: "\\|")
                if def.repeatable { desc += " *Repeatable.*" }
                if def.needsRestart { desc += " **Restart.**" }
                out += "| `\(def.key)` | \(def.kind.typeName.replacingOccurrences(of: "|", with: "\\|")) | \(d) | \(desc) |\n"
            }
        }
        return out
    }
}
