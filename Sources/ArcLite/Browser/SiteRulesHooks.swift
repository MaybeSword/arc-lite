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

    /// Turns Reader Mode on for a tab that wants it by default, once an article loads. Tried again on
    /// the next navigation if no article was found (e.g. the first load was a redirect or login page).
    func applyReaderDefaultIfNeeded(_ tab: Tab) {
        guard tab.wantsReaderMode, let w = tab.webView else { return }
        tab.wantsReaderMode = false
        w.evaluateJavaScript(Self.readerScript, in: nil, in: .defaultClient) { [weak tab] r in
            if case .success(let v) = r, v as? String == "none" { tab?.wantsReaderMode = true }
        }
    }

    // MARK: Dark filter

    /// Injected in every page; looks up its own hostname against all rules in reverse order (last
    /// match wins, matching `SiteRules.rule(for:in:)`), so a later rule without `dark` turns it off.
    func installSiteRulesDarkFilter(_ cfg: WKWebViewConfiguration) {
        guard let source = SiteRules.darkFilterJS(for: siteRules) else { return }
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
