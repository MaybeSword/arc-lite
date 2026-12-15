import Foundation

/// Turns what was typed in the address bar or command bar into a URL to open, or a search URL.
/// Pure (no config or UI), so it is unit tested.
enum InputResolver {
    static let defaultEngine = "https://www.google.com/search?q={query}"

    /// `engines` are `search-engine` values: a bare template is the default engine (the first one wins),
    /// `keyword,template` is a keyword engine ("gh swift").
    static func resolve(_ text: String, engines: [String] = [], home: String = NSHomeDirectory()) -> (url: URL?, isSearch: Bool) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let u = directURL(t, home: home) { return (u, false) }

        var keywords: [String: String] = [:]
        var engine: String?
        for e in engines {
            let p = e.split(separator: ",", maxSplits: 1).map(String.init)
            if p.count == 2 && !e.hasPrefix("http") { keywords[p[0].lowercased()] = p[1] }
            else if engine == nil { engine = e }
        }
        var tmpl = engine ?? defaultEngine, q = t
        if let sp = t.firstIndex(of: " "), let e = keywords[t[..<sp].lowercased()] {
            tmpl = e; q = String(t[t.index(after: sp)...]).trimmingCharacters(in: .whitespaces)
        }
        let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#")))
        return (URL(string: tmpl.replacingOccurrences(of: "{query}", with: enc ?? q)), true)
    }

    /// The URL `t` means, or nil if it should be searched for.
    static func directURL(_ t: String, home: String = NSHomeDirectory()) -> URL? {
        guard !t.isEmpty else { return nil }
        // Quoted text is always a search ("\"swift.org\"").
        if t.hasPrefix("\"") || t.hasPrefix("'") { return nil }
        // Local files: /path, ~/path, file://.
        if t.hasPrefix("/") || t.hasPrefix("~/") {
            let path = t.hasPrefix("~/") ? home + t.dropFirst(1) : t
            return URL(fileURLWithPath: path)
        }
        if let u = URL(string: t), let s = u.scheme?.lowercased(),
           ["http", "https", "file", "about", "data", "mailto"].contains(s) {
            // "http:foo" without slashes is not a usable URL.
            if (s == "http" || s == "https") && u.host == nil { return nil }
            return u
        }
        guard !t.contains(where: \.isWhitespace) else { return nil }
        let lower = t.lowercased()
        // localhost, localhost:3000, localhost/x, foo.localhost, IPv4 and [IPv6] go over http.
        if lower.range(of: #"^([a-z0-9-]+\.)*localhost(:\d+)?([/?#].*)?$"#, options: .regularExpression) != nil
            || lower.range(of: #"^\d{1,3}(\.\d{1,3}){3}(:\d+)?([/?#].*)?$"#, options: .regularExpression) != nil
            || lower.range(of: #"^\[[0-9a-f:.]+\](:\d+)?([/?#].*)?$"#, options: .regularExpression) != nil {
            return URL(string: "http://" + t)
        }
        // host.tld[:port][/path]: a dotted name whose last label is letters (foo.dev, example.co.uk).
        // An @ before the host ("me@example.com") is an email address, so it is searched.
        if lower.range(of: #"^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\.[a-z]{2,63}\.?(:\d+)?([/?#].*)?$"#,
                       options: .regularExpression) != nil {
            return URL(string: "https://" + t)
        }
        return nil
    }
}
