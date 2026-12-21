import Foundation

/// Per-site behavior rules, configured as:
///   site = <domain>: space=<name>, reader, mute, dark, nojs, block=HH-HH
/// Any subset of the attributes can be given, in any order, separated by commas. `block=HH-HH` names
/// local hours (0-23) the site is blocked; a range that wraps past midnight (e.g. 22-6) is allowed.
///
/// Pure parsing and matching lives here so it can be unit tested; `BrowserController` and friends own
/// the WebKit side (space routing, reader mode, mute, the dark filter, disabling JavaScript, and the
/// focus-hours block page).
enum SiteRules {
    struct Rule: Equatable {
        var domain: String
        var space: String?
        var reader = false
        var mute = false
        var dark = false
        var nojs = false
        /// Local hours the site is blocked, start and end both 0...23. nil = never blocked.
        var blockStart: Int?
        var blockEnd: Int?
    }

    /// `host` is `domain` or one of its subdomains (case-insensitive; a leading `www.` is ignored).
    static func normalizeDomain(_ raw: String) -> String {
        var d = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = d.range(of: "://") { d = String(d[r.upperBound...]) }
        if let i = d.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { d = String(d[..<i]) }
        if let i = d.firstIndex(of: ":") { d = String(d[..<i]) }
        while d.hasPrefix(".") { d.removeFirst() }
        while d.hasSuffix(".") { d.removeLast() }
        if d.hasPrefix("www.") && d.count > 4 { d.removeFirst(4) }
        return d
    }

    static func matches(host: String, domain: String) -> Bool {
        var h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        let d = normalizeDomain(domain)
        guard !h.isEmpty, !d.isEmpty else { return false }
        return h == d || h.hasSuffix("." + d)
    }

    /// Parses one `site` config value: `domain: attr, attr=value, ...`. Returns nil when the domain
    /// or an attribute is malformed; `validate(_:)` reports why.
    static func parse(_ value: String) -> Rule? {
        var v = Substring(value)
        // A domain may be given as a full URL ("https://example.com"); skip past the scheme's own
        // colon so the domain/attributes separator colon is the next one found.
        if let r = v.range(of: "://") { v = v[r.upperBound...] }
        guard let colon = v.firstIndex(of: ":") else { return nil }
        let d = normalizeDomain(String(v[..<colon]))
        guard !d.isEmpty else { return nil }
        var rule = Rule(domain: d)
        let attrs = v[v.index(after: colon)...].split(separator: ",", omittingEmptySubsequences: true)
        for raw in attrs {
            let attr = raw.trimmingCharacters(in: .whitespaces)
            guard !attr.isEmpty else { continue }
            let kv = attr.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            switch kv[0] {
            case "space":
                guard kv.count == 2, !kv[1].isEmpty else { return nil }
                rule.space = kv[1]
            case "reader": guard kv.count == 1 else { return nil }; rule.reader = true
            case "mute": guard kv.count == 1 else { return nil }; rule.mute = true
            case "dark": guard kv.count == 1 else { return nil }; rule.dark = true
            case "nojs": guard kv.count == 1 else { return nil }; rule.nojs = true
            case "block":
                guard kv.count == 2, let (s, e) = parseHourRange(kv[1]) else { return nil }
                rule.blockStart = s
                rule.blockEnd = e
            default: return nil
            }
        }
        return rule
    }

    /// `"9-17"` -> `(9, 17)`. Both ends must be 0...23.
    static func parseHourRange(_ v: String) -> (Int, Int)? {
        let p = v.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard p.count == 2, let s = Int(p[0]), let e = Int(p[1]), (0...23).contains(s), (0...23).contains(e) else { return nil }
        return (s, e)
    }

    /// An error message for a `site` config value, or nil when it's valid.
    static func validate(_ value: String) -> String? {
        parse(value) != nil ? nil : "site takes domain: space=name, reader, mute, dark, nojs, block=HH-HH"
    }

    /// The rule for `host`: the last matching `site` line wins, so a later, more specific line can
    /// override an earlier one (same order config generally uses for repeatable, overriding keys).
    static func rule(for host: String, in rules: [Rule]) -> Rule? {
        rules.last { matches(host: host, domain: $0.domain) }
    }

    /// Whether `hour` (0...23, local time) falls in the rule's block range. A range that wraps past
    /// midnight (start > end, e.g. 22-6) covers the night on both sides of midnight.
    static func isBlocked(_ rule: Rule, atHour hour: Int) -> Bool {
        guard let s = rule.blockStart, let e = rule.blockEnd else { return false }
        if s == e { return true }
        return s < e ? (hour >= s && hour < e) : (hour >= s || hour < e)
    }

    /// CSS applied for `dark`: inverts the page then re-inverts media so photos and video look normal,
    /// the common "fake dark mode" filter trick.
    static let darkCSS = """
    html{filter:invert(1) hue-rotate(180deg)!important;background:#fff!important}
    img,video,picture,canvas,svg,iframe,[style*="background-image"]{filter:invert(1) hue-rotate(180deg)!important}
    """

    /// User script that applies `darkCSS` using the same last-match-wins semantics as `rule(for:in:)`.
    /// Returns `nil` when no rule enables `dark`.
    static func darkFilterJS(for rules: [Rule]) -> String? {
        guard rules.contains(where: \.dark) else { return nil }
        let entries = rules.map { "[\(UserCSS.jsString($0.domain)),\($0.dark ? "true" : "false")]" }.joined(separator: ",")
        let css = UserCSS.jsString(darkCSS)
        return """
        (function(){var h=String(location.hostname||'').toLowerCase().replace(/\\.+$/,'');if(!h)return;\
        var r=[\(entries)],dark=false;\
        for(var i=r.length-1;i>=0;i--){var d=r[i][0];if(h===d||h.slice(-(d.length+1))==='.'+d){dark=r[i][1];break;}}\
        if(!dark)return;var css=\(css);function put(){var e=document.getElementById('arclite-site-rules-dark');\
        if(!e){e=document.createElement('style');e.id='arclite-site-rules-dark';(document.head||document.documentElement).appendChild(e);}\
        e.textContent=css;}if(document.documentElement)put();else document.addEventListener('DOMContentLoaded',put);})();
        """
    }
}

extension SiteRules {
    /// A discarded tab has only its saved address. WebKit also reports about:blank
    /// while displaying the local focus notice, which keeps that address intact.
    static func shouldBlockTab(liveURL: URL?, savedURL: URL?, rules: [Rule], hour: Int) -> Bool {
        let url = liveURL?.absoluteString == "about:blank" ? savedURL : liveURL ?? savedURL
        guard let host = url?.host, let match = rule(for: host, in: rules) else { return false }
        return isBlocked(match, atHour: hour)
    }
}
