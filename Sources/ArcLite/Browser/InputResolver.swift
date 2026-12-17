import Foundation

/// Turns what was typed in the address bar or command bar into a URL to open, or a search URL.
/// Pure (no config or UI), so it is unit tested.
enum InputResolver {
    static let defaultEngine = "https://www.google.com/search?q={query}"

    /// Sites searched by typing their name first ("youtube lofi", "amazon usb c cable"). A name on its
    /// own opens the site. `search-engine` keywords take precedence. No one-letter names, so ordinary
    /// searches that happen to start with a short word still go to the default engine.
    struct Site { let names: [String]; let title: String; let template: String; let home: String }
    static let sites: [Site] = [
        Site(names: ["youtube", "yt"], title: "YouTube", template: "https://www.youtube.com/results?search_query={query}", home: "https://www.youtube.com/"),
        Site(names: ["google"], title: "Google", template: "https://www.google.com/search?q={query}", home: "https://www.google.com/"),
        Site(names: ["images"], title: "Google Images", template: "https://www.google.com/search?tbm=isch&q={query}", home: "https://images.google.com/"),
        Site(names: ["maps"], title: "Google Maps", template: "https://www.google.com/maps/search/{query}", home: "https://www.google.com/maps"),
        Site(names: ["gmail"], title: "Gmail", template: "https://mail.google.com/mail/u/0/#search/{query}", home: "https://mail.google.com/"),
        Site(names: ["gdrive"], title: "Google Drive", template: "https://drive.google.com/drive/search?q={query}", home: "https://drive.google.com/"),
        Site(names: ["translate"], title: "Google Translate", template: "https://translate.google.com/?sl=auto&text={query}", home: "https://translate.google.com/"),
        Site(names: ["duckduckgo", "ddg"], title: "DuckDuckGo", template: "https://duckduckgo.com/?q={query}", home: "https://duckduckgo.com/"),
        Site(names: ["github", "gh"], title: "GitHub", template: "https://github.com/search?q={query}", home: "https://github.com/"),
        Site(names: ["wikipedia", "wiki"], title: "Wikipedia", template: "https://en.wikipedia.org/w/index.php?search={query}", home: "https://en.wikipedia.org/"),
        Site(names: ["amazon"], title: "Amazon", template: "https://www.amazon.com/s?k={query}", home: "https://www.amazon.com/"),
        Site(names: ["ebay"], title: "eBay", template: "https://www.ebay.com/sch/i.html?_nkw={query}", home: "https://www.ebay.com/"),
        Site(names: ["reddit"], title: "Reddit", template: "https://www.reddit.com/search/?q={query}", home: "https://www.reddit.com/"),
        Site(names: ["twitter"], title: "X", template: "https://x.com/search?q={query}", home: "https://x.com/"),
        Site(names: ["spotify"], title: "Spotify", template: "https://open.spotify.com/search/{query}", home: "https://open.spotify.com/"),
        Site(names: ["netflix"], title: "Netflix", template: "https://www.netflix.com/search?q={query}", home: "https://www.netflix.com/"),
        Site(names: ["linkedin"], title: "LinkedIn", template: "https://www.linkedin.com/search/results/all/?keywords={query}", home: "https://www.linkedin.com/"),
        Site(names: ["indeed"], title: "Indeed", template: "https://www.indeed.com/jobs?q={query}", home: "https://www.indeed.com/"),
        Site(names: ["stackoverflow"], title: "Stack Overflow", template: "https://stackoverflow.com/search?q={query}", home: "https://stackoverflow.com/"),
        Site(names: ["npm"], title: "npm", template: "https://www.npmjs.com/search?q={query}", home: "https://www.npmjs.com/"),
        Site(names: ["mdn"], title: "MDN", template: "https://developer.mozilla.org/en-US/search?q={query}", home: "https://developer.mozilla.org/"),
        Site(names: ["claude"], title: "Claude", template: "https://claude.ai/new?q={query}", home: "https://claude.ai/"),
        Site(names: ["chatgpt"], title: "ChatGPT", template: "https://chatgpt.com/?q={query}", home: "https://chatgpt.com/"),
        Site(names: ["perplexity"], title: "Perplexity", template: "https://www.perplexity.ai/search?q={query}", home: "https://www.perplexity.ai/"),
    ]

    /// The site a leading name picks, and the rest of the text as the query ("" when only the name
    /// was typed). User keywords from `search-engine` win over built-in names.
    static func siteSearch(_ text: String, engines: [String] = [], siteNames: Bool = true) -> (title: String, template: String, home: String?, query: String)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let sp = t.firstIndex(of: " ")
        let word = (sp.map { String(t[..<$0]) } ?? t).lowercased()
        let query = sp.map { String(t[t.index(after: $0)...]).trimmingCharacters(in: .whitespaces) } ?? ""
        for e in engines {
            let p = e.split(separator: ",", maxSplits: 1).map(String.init)
            if p.count == 2, !e.hasPrefix("http"), p[0].lowercased() == word {
                let builtin = sites.first { $0.template == p[1] }
                let host = URL(string: p[1]).flatMap { u in u.host.map { "\(u.scheme ?? "https")://\($0)/" } }
                return (builtin?.title ?? URL(string: p[1])?.host ?? word, p[1], builtin?.home ?? host, query)
            }
        }
        guard siteNames, let s = sites.first(where: { $0.names.contains(word) }) else { return nil }
        return (s.title, s.template, s.home, query)
    }

    /// `engines` are `search-engine` values: a bare template is the default engine (the first one wins),
    /// `keyword,template` is a keyword engine ("gh swift").
    static func resolve(_ text: String, engines: [String] = [], home: String = NSHomeDirectory(),
                        siteNames: Bool = true) -> (url: URL?, isSearch: Bool) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let u = directURL(t, home: home) { return (u, false) }

        let engine = engines.first { $0.split(separator: ",", maxSplits: 1).count != 2 || $0.hasPrefix("http") }
        var tmpl = engine ?? defaultEngine, q = t
        if let site = siteSearch(t, engines: engines, siteNames: siteNames) {
            if site.query.isEmpty {
                // Just the name: open the site (a user keyword without a home searches for the word).
                if let h = site.home, let u = URL(string: h) { return (u, false) }
            } else { tmpl = site.template; q = site.query }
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
