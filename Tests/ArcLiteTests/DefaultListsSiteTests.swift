import XCTest
@testable import ArcLite

/// The default filter lists must not break the sites people sign in to every day. Runs only when
/// FILTER_LIST_DIR points at downloaded copies of the lists (easylist.txt, easyprivacy.txt):
///   FILTER_LIST_DIR=/path/to/lists swift test --filter DefaultListsSiteTests
/// Matching imitates WebKit's triggers (url-filter, if/unless-domain, load-type, resource-type,
/// ignore-previous-rules); it is close, not exact.
final class DefaultListsSiteTests: XCTestCase {
    private struct Rule {
        let regex: NSRegularExpression
        let ifDomain: [String]?, unlessDomain: [String]?
        let loadType: String?, types: [String]?, frameOnly: Bool
        let exception: Bool
        let text: String
    }

    /// (page host, request URL, resource type). Requests these sites need to sign in or play.
    static let mustLoad: [(String, String, String)] = [
        // Google sign-in, including "Sign in with Google" on other sites
        ("accounts.google.com", "https://accounts.google.com/v3/signin/identifier?flowName=GlifWebSignIn", "document"),
        ("accounts.google.com", "https://accounts.google.com/_/lookup/accountlookup?hl=en", "fetch"),
        ("accounts.google.com", "https://www.gstatic.com/_/mss/boq-identity/_/js/k=boq-identity.AccountsSignInUi.en_US.abc/m=_b", "script"),
        ("accounts.google.com", "https://ssl.gstatic.com/accounts/static/_/js/k=gaia.gaiafe_glif.en.abc/m=glifb", "script"),
        ("accounts.google.com", "https://accounts.youtube.com/accounts/CheckConnection?pmpo=https%3A%2F%2Faccounts.google.com", "document"),
        ("accounts.google.com", "https://www.google.com/recaptcha/enterprise.js?render=explicit", "script"),
        ("example-app.test", "https://accounts.google.com/gsi/client", "script"),
        ("example-app.test", "https://accounts.google.com/gsi/button?theme=outline", "document"),
        ("example-app.test", "https://apis.google.com/js/platform.js", "script"),
        ("mail.google.com", "https://mail.google.com/mail/u/0/", "document"),
        ("calendar.google.com", "https://calendar.google.com/calendar/u/0/r", "document"),
        ("meet.google.com", "https://meet.google.com/abc-defg-hij", "document"),
        // YouTube
        ("www.youtube.com", "https://www.youtube.com/watch?v=dQw4w9WgXcQ", "document"),
        ("www.youtube.com", "https://www.youtube.com/s/player/12345678/player_ias.vflset/en_US/base.js", "script"),
        ("www.youtube.com", "https://www.youtube.com/s/desktop/12345678/jsbin/desktop_polymer.vflset/desktop_polymer.js", "script"),
        ("www.youtube.com", "https://www.youtube.com/youtubei/v1/player?prettyPrint=false", "fetch"),
        ("www.youtube.com", "https://www.youtube.com/youtubei/v1/next?prettyPrint=false", "fetch"),
        ("www.youtube.com", "https://www.youtube.com/youtubei/v1/browse?prettyPrint=false", "fetch"),
        ("www.youtube.com", "https://rr3---sn-abcdef.googlevideo.com/videoplayback?expire=1&itag=248&mime=video%2Fwebm", "fetch"),
        ("www.youtube.com", "https://rr3---sn-abcdef.googlevideo.com/videoplayback?expire=1&itag=140", "media"),
        ("www.youtube.com", "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", "image"),
        ("www.youtube.com", "https://yt3.ggpht.com/ytc/abc=s88-c-k-c0x00ffffff-no-rj", "image"),
        ("news.example", "https://www.youtube.com/embed/dQw4w9WgXcQ", "document"),
        ("news.example", "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ", "document"),
        ("news.example", "https://www.youtube.com/iframe_api", "script"),
        // GitHub
        ("github.com", "https://github.com/login", "document"),
        ("github.com", "https://github.com/session", "document"),
        ("github.com", "https://github.githubassets.com/assets/behaviors-abc123.js", "script"),
        ("github.com", "https://github.githubassets.com/assets/primer-abc123.css", "style-sheet"),
        ("github.com", "https://avatars.githubusercontent.com/u/1?v=4", "image"),
        ("github.com", "https://api.github.com/graphql", "fetch"),
        ("github.com", "https://raw.githubusercontent.com/user/repo/main/README.md", "fetch"),
        ("github.com", "https://github.com/sessions/two-factor/webauthn", "fetch"),
        // Payments and bank sign-in helpers
        ("shop.example", "https://js.stripe.com/v3/", "script"),
        ("shop.example", "https://m.stripe.network/inner.html", "document"),
        ("shop.example", "https://api.stripe.com/v1/payment_methods", "fetch"),
        ("shop.example", "https://www.paypal.com/sdk/js?client-id=abc", "script"),
        ("shop.example", "https://cdn.plaid.com/link/v2/stable/link-initialize.js", "script"),
        ("shop.example", "https://js.hcaptcha.com/1/api.js", "script"),
        ("shop.example", "https://challenges.cloudflare.com/turnstile/v0/api.js", "script"),
        ("shop.example", "https://www.gstatic.com/recaptcha/releases/abc/recaptcha__en.js", "script"),
        ("secure.chase.com", "https://secure.chase.com/web/auth/dashboard", "document"),
        ("secure.chase.com", "https://static.chasecdn.com/web/library/blue-boot/dist/blue-boot.js", "script"),
        ("secure.bankofamerica.com", "https://secure.bankofamerica.com/login/sign-in/signOnV2Screen.go", "document"),
        ("connect.secure.wellsfargo.com", "https://connect.secure.wellsfargo.com/auth/login/present", "document"),
        ("www.americanexpress.com", "https://www.americanexpress.com/en-us/account/login", "document"),
        ("online.citi.com", "https://online.citi.com/US/login.do", "document"),
        ("app.monzo.com", "https://app.monzo.com/", "document"),
    ]

    /// Trackers some banks call during sign-in. Blocking them may mean an extra verification step;
    /// listed so the report shows it, not asserted.
    static let informational: [(String, String, String)] = [
        ("secure.chase.com", "https://assets.adobedtm.com/launch-abc.min.js", "script"),
        ("secure.bankofamerica.com", "https://h.online-metrix.net/fp/tags.js?org_id=abc&session_id=1", "script"),
        ("www.americanexpress.com", "https://www.aexp-static.com/cdaas/one/statics/axp-static-assets/1.0.0/main.js", "script"),
        ("www.youtube.com", "https://www.youtube.com/api/stats/watchtime?ns=yt", "fetch"),
        ("github.com", "https://collector.github.com/github/collect", "fetch"),
    ]

    private static func site(_ host: String) -> String { host.split(separator: ".").suffix(2).joined(separator: ".") }

    private static func domainMatch(_ host: String, _ list: [String]) -> Bool {
        list.contains { d in
            let plain = d.hasPrefix("*") ? String(d.dropFirst()) : d
            return host == plain || (d.hasPrefix("*") && host.hasSuffix("." + plain))
        }
    }

    private func rules(from r: FilterList.Result) -> [Rule] {
        (r.rules + r.exceptions).compactMap { rule -> Rule? in
            guard let t = rule["trigger"] as? [String: Any], let f = t["url-filter"] as? String,
                  let a = (rule["action"] as? [String: Any])?["type"] as? String, a != "css-display-none" else { return nil }
            let cs = t["url-filter-is-case-sensitive"] as? Bool ?? false
            guard let re = try? NSRegularExpression(pattern: f, options: cs ? [] : [.caseInsensitive]) else { return nil }
            return Rule(regex: re, ifDomain: t["if-domain"] as? [String], unlessDomain: t["unless-domain"] as? [String],
                        loadType: (t["load-type"] as? [String])?.first, types: t["resource-type"] as? [String],
                        frameOnly: (t["load-context"] as? [String]) == ["child-frame"], exception: a == "ignore-previous-rules", text: f)
        }
    }

    private func applies(_ r: Rule, page: String, url: String, type: String) -> Bool {
        guard let host = URL(string: url)?.host else { return false }
        if let d = r.ifDomain, !Self.domainMatch(page, d) { return false }
        if let d = r.unlessDomain, Self.domainMatch(page, d) { return false }
        let third = Self.site(host) != Self.site(page)
        if r.loadType == "third-party" && !third { return false }
        if r.loadType == "first-party" && third { return false }
        if let ts = r.types, !ts.contains(type) { return false }
        // "document" without child-frame context means the page itself or a frame; a top page is a document.
        if r.frameOnly && host == page { return false }
        return r.regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
    }

    /// The block rule that would stop the request, or nil.
    private func blocker(_ all: [Rule], page: String, url: String, type: String) -> String? {
        guard let hit = all.first(where: { !$0.exception && applies($0, page: page, url: url, type: type) }) else { return nil }
        return all.contains { $0.exception && applies($0, page: page, url: url, type: type) } ? nil : hit.text
    }

    func testDefaultListsKeepEverydaySitesWorking() throws {
        guard let d = ProcessInfo.processInfo.environment["FILTER_LIST_DIR"] else { throw XCTSkip("set FILTER_LIST_DIR") }
        let files = try FileManager.default.contentsOfDirectory(atPath: d).filter { $0.hasSuffix(".txt") }
        let text = try files.map { try String(contentsOfFile: d + "/" + $0, encoding: .utf8) }.joined(separator: "\n")
        let all = rules(from: FilterList.convert(text))
        for (page, url, type) in Self.mustLoad {
            if let rule = blocker(all, page: page, url: url, type: type) {
                XCTFail("\(url) (\(type) on \(page)) is blocked by \(rule)")
            }
        }
        for (page, url, type) in Self.informational {
            print("SITES info: \(url) on \(page): \(blocker(all, page: page, url: url, type: type).map { "blocked by \($0)" } ?? "allowed")")
        }
    }
}
