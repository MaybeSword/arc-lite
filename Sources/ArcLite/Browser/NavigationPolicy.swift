import AppKit
import WebKit

/// Pure decisions behind the navigation and download delegates (unit tested).
enum NavigationPolicy {
    static func popupSize(width: Double?, height: Double?, screen: CGSize?) -> CGSize {
        let limit = screen ?? CGSize(width: 1200, height: 900)
        return CGSize(width: min(limit.width, max(320, width ?? 520)),
                      height: min(max(1, limit.height - 40), max(240, height ?? 680)))
    }

    /// A new tab or window a page opens from script on a click, the way ad scripts open pop-up and
    /// pop-under tabs. Blocked when it comes from an embedded frame of another site (an ad iframe), or
    /// when a script with no window size opens a page on another site than the one you're on. Real
    /// link clicks (target=_blank), sized sign-in and payment popups, and same-site tabs still open.
    static func isAdPopup(linkClick: Bool, sized: Bool, fromMainFrame: Bool,
                          openerHost: String?, frameHost: String?, targetHost: String?) -> Bool {
        guard !linkClick, let target = targetHost, !target.isEmpty else { return false }
        let page = site(openerHost)
        if !fromMainFrame, let f = frameHost, !f.isEmpty, site(f) != page { return true }
        return !sized && !page.isEmpty && site(target) != page
    }

    /// `host` is `domain` or one of its subdomains.
    static func hostMatches(_ host: String?, _ domain: String) -> Bool {
        let h = (host ?? "").lowercased(), d = domain.lowercased()
        return !d.isEmpty && (h == d || h.hasSuffix("." + d))
    }

    /// Schemes the web view loads itself; anything else goes to another app.
    static let internalSchemes: Set<String> = ["http", "https", "file", "about", "data", "blob"]

    static func isExternal(_ url: URL) -> Bool {
        guard let s = url.scheme?.lowercased() else { return false }
        return !internalSchemes.contains(s)
    }

    /// WKNavigationAction.buttonNumber is a button mask on macOS (left 1, right 2, middle 4).
    static let middleButton = 1 << 2

    /// Cmd-click or middle-click on a web link opens it in a background tab.
    static func opensInBackground(modifiers: NSEvent.ModifierFlags, buttonNumber: Int,
                                  type: WKNavigationType, url: URL?) -> Bool {
        guard type == .linkActivated, let s = url?.scheme?.lowercased(), ["http", "https", "file"].contains(s) else { return false }
        return modifiers.contains(.command) || buttonNumber == middleButton
    }

    /// Content-Disposition says the response is a file to save, not a page to show.
    static func isAttachment(_ disposition: String?) -> Bool {
        (disposition ?? "").trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
    }

    /// A safe file name in `dir` for a server-suggested name: no "/", ":", "..", or hidden dotfile,
    /// and " 2", " 3"… before the extension if `taken` says the name is used.
    static func downloadDestination(suggested: String, in dir: URL, taken: (URL) -> Bool) -> URL {
        var name = suggested.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "download" }
        var dest = dir.appendingPathComponent(name)
        let base = dest.deletingPathExtension().lastPathComponent, ext = dest.pathExtension
        var n = 1
        while taken(dest) {
            n += 1
            dest = dir.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
        }
        return dest
    }

    /// Title for a JavaScript alert/confirm/prompt, naming the site that asked ("example.com says").
    static func dialogTitle(host: String?) -> String {
        guard let h = host, !h.isEmpty else { return "This page says" }
        return "\(h) says"
    }

    /// Common public suffixes with two labels, so hosts like "bbc.co.uk" and "itv.co.uk" are not both "co.uk".
    /// Not the full Public Suffix List; enough for the sites people use most.
    static let multiPartSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "me.uk", "ltd.uk", "plc.uk", "net.uk", "nhs.uk", "sch.uk",
        "com.au", "net.au", "org.au", "edu.au", "gov.au", "co.nz", "org.nz", "net.nz", "govt.nz", "ac.nz",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "go.jp", "co.kr", "or.kr", "ac.kr", "go.kr",
        "com.br", "net.br", "org.br", "gov.br", "com.mx", "org.mx", "gob.mx", "com.ar", "com.co", "com.pe",
        "co.in", "net.in", "org.in", "gov.in", "ac.in", "co.za", "org.za", "gov.za", "co.il", "org.il", "ac.il",
        "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn", "com.hk", "org.hk", "com.tw", "org.tw", "edu.tw",
        "com.sg", "edu.sg", "gov.sg", "com.my", "com.ph", "co.id", "or.id", "co.th", "in.th", "com.vn",
        "com.tr", "org.tr", "gov.tr", "com.ua", "com.pl", "co.at", "or.at", "com.np", "com.pk", "com.bd",
        "com.eg", "com.sa", "co.ke", "com.ng", "github.io", "gitlab.io", "pages.dev", "vercel.app",
        "netlify.app", "herokuapp.com", "blogspot.com", "azurewebsites.net", "cloudfront.net", "workers.dev",
    ]

    /// The registrable part of a host ("mail.google.com" -> "google.com", "news.bbc.co.uk" -> "bbc.co.uk").
    /// IP addresses and single-label hosts (localhost) are returned whole.
    static func site(_ host: String?) -> String {
        var h = (host ?? "").lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        if h.contains(":") || h.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil { return h }
        let parts = h.split(separator: ".")
        guard parts.count > 2 else { return h }
        let lastTwo = parts.suffix(2).joined(separator: ".")
        return parts.suffix(multiPartSuffixes.contains(lastTwo) ? 3 : 2).joined(separator: ".")
    }
}
