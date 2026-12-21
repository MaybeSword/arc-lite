import AppKit
import WebKit

/// Wires `SiteRules` (parsed from `site` config lines) into the browser: routing new tabs to a Space,
/// reader mode and mute as defaults for a site, a dark-mode CSS filter, turning off JavaScript, and
/// blocking a site during its focus hours. The parsing and matching is pure and tested in
/// `SiteRules.swift`; this file is the WebKit/UI side.
extension BrowserController {
    var siteRules: [SiteRules.Rule] { config.all("site").compactMap(SiteRules.parse) }

    func siteRule(forHost host: String?) -> SiteRules.Rule? {
        guard let host, !host.isEmpty else { return nil }
        return SiteRules.rule(for: host, in: siteRules)
    }

    func siteRule(for url: URL?) -> SiteRules.Rule? { siteRule(forHost: url?.host) }

    /// The Space a fresh tab for `url` should open in, per its `site` rule. `nil` means "no opinion,
    /// use the caller's default".
    func siteRuleSpace(for url: URL?) -> Space? {
        guard let name = siteRule(for: url)?.space else { return nil }
        return spaces.first { $0.spec.name == name }
    }

    /// Applies a new tab's `reader` and `mute` defaults from its site rule, once, right after it's created.
    func applySiteRuleDefaults(to tab: Tab, url: URL?) {
        guard let rule = siteRule(for: url) else { return }
        if rule.mute { tab.muted = true }
        if rule.reader { tab.wantsReaderMode = true }
    }

    /// Turns Reader Mode on for a tab that wants it by default, once its page has a title (an article
    /// loaded enough for the reader script to find content). Tried again on the next navigation if it
    /// didn't find an article (e.g. the first load was a redirect or login page).
    func applyReaderDefaultIfNeeded(_ tab: Tab) {
        guard tab.wantsReaderMode, tab === activeTab else { return }
        tab.wantsReaderMode = false
        perform("reader-mode")
    }

    // MARK: Dark filter

    /// Injected in every page; looks up its own hostname against the dark-site list at runtime, the
    /// same way `UserCSS` matches site CSS, so one script (not rebuilt per navigation) covers every
    /// `site = domain: dark` rule.
    func installSiteRulesDarkFilter(_ cfg: WKWebViewConfiguration) {
        let domains = siteRules.filter(\.dark).map(\.domain)
        guard !domains.isEmpty else { return }
        let list = domains.map { UserCSS.jsString($0) }.joined(separator: ",")
        let css = UserCSS.jsString(SiteRules.darkCSS)
        let source = """
        (function(){var h=String(location.hostname||'').toLowerCase().replace(/\\.+$/,''),d=[\(list)],hit=false;\
        for(var i=0;i<d.length;i++){if(h===d[i]||h.slice(-(d[i].length+1))==='.'+d[i]){hit=true;break;}}\
        if(!hit)return;var css=\(css);function put(){var e=document.getElementById('arclite-site-rules-dark');\
        if(!e){e=document.createElement('style');e.id='arclite-site-rules-dark';(document.head||document.documentElement).appendChild(e);}\
        e.textContent=css;}if(document.documentElement)put();else document.addEventListener('DOMContentLoaded',put);})();
        """
        cfg.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                                             forMainFrameOnly: false, in: .defaultClient))
    }

    // MARK: Focus hours

    /// The local hour (0...23) `block=HH-HH` ranges are compared against. A `Date`-returning closure
    /// so tests can fake the clock; production calls it with `Date()`.
    func currentLocalHour(_ now: Date = Date()) -> Int { Calendar.current.component(.hour, from: now) }

    /// Whether a main-frame navigation to `url` should be blocked right now for focus hours.
    func isBlockedByFocusHours(_ url: URL) -> Bool {
        guard let rule = siteRule(for: url) else { return false }
        return SiteRules.isBlocked(rule, atHour: currentLocalHour())
    }
}
