import AppKit
import WebKit

// Small everyday features: clean links, copy as Markdown, duplicate and close-other tabs, mute,
// picture in picture, reader mode, translate, split view and the Little Arc window for links from
// other apps.

/// Removes tracking parameters from links. Pure, so it is unit tested.
enum LinkCleaner {
    /// Parameters that only identify the click or campaign, removed everywhere.
    static let names: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid",
        "li_fat_id", "igshid", "igsh", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "mkt_tok", "vero_id", "vero_conv",
        "oly_anon_id", "oly_enc_id", "rb_clickid", "s_cid", "srsltid", "_openstat", "wickedid", "ncid", "spm",
        "__s", "_branch_match_id", "ref_src", "ref_url",
    ]
    /// Prefixes removed everywhere (utm_source, utm_medium, ...).
    static let prefixes = ["utm_", "pk_", "mtm_", "hsa_"]
    /// Removed only on these sites, where they mean "shared by" rather than anything the page needs.
    static let perSite: [String: Set<String>] = [
        "youtube.com": ["si", "pp", "feature"], "youtu.be": ["si", "feature"],
        "open.spotify.com": ["si", "context"], "x.com": ["s", "t"], "twitter.com": ["s", "t"],
        "instagram.com": ["igsh", "img_index"], "tiktok.com": ["_r", "_t", "is_from_webapp", "sender_device"],
        "amazon.com": ["ref", "ref_", "pd_rd_r", "pd_rd_w", "pd_rd_wg", "pf_rd_p", "pf_rd_r", "content-id", "psc"],
    ]

    static func clean(_ url: URL) -> URL {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false), let items = c.queryItems, !items.isEmpty else { return url }
        let host = (c.host ?? "").lowercased()
        let site = perSite.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value ?? []
        let kept = items.filter { item in
            let n = item.name.lowercased()
            return !names.contains(n) && !prefixes.contains { n.hasPrefix($0) } && !site.contains(n)
        }
        guard kept.count != items.count else { return url }
        c.queryItems = kept.isEmpty ? nil : kept
        return c.url ?? url
    }
}

/// Little Arc: a small window for a link opened from another app. Keep it as a tab with ⌘O.
final class LittleWindow: QuietWindow {
    var keepAsTab: (() -> Void)?
}

extension BrowserController {
    /// The new actions. Returns false for actions it doesn't know.
    func performQualityOfLife(_ action: String) -> Bool {
        let tab = activeTab
        switch action {
        case "copy-markdown":
            guard let t = tab, let u = t.url else { return true }
            let url = cleanedForSharing(u)
            let title = t.displayTitle.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            let md = "[\(title.isEmpty ? url.absoluteString : title)](\(url.absoluteString))"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(md, forType: .string)
            showNotice("Copied \(md)")
        case "duplicate-tab":
            guard let t = tab, let u = t.url else { return true }
            let sp = spaceOf(t) ?? activeSpace
            let copy = openTab(url: u, in: sp)
            if let state = t.webView?.interactionState, let w = copy.webView { w.interactionState = state }
        case "clear-today": clearToday()
        case "close-other-tabs":
            guard let t = tab else { return true }
            let others = activeSpace.today.filter { $0 !== t && $0 !== current.splitTab }
            guard !others.isEmpty else { showNotice("No other tabs in Today"); return true }
            for o in others { close(o) }
            let n = "\(others.count) tab\(others.count == 1 ? "" : "s")"
            showNotice(activeSpace.isPrivate ? "Closed \(n)" : "Closed \(n) (they’re in the archive)")
        case "mute-tab":
            guard let t = tab else { return true }
            setMuted(t, !t.muted)
            showNotice(t.muted ? "Tab muted" : "Tab unmuted")
        case "picture-in-picture": pictureInPicture()
        case "reader-mode": toggleReader()
        case "translate-page":
            guard let t = tab, let u = t.url, ["http", "https"].contains(u.scheme ?? "") else { return true }
            let lang = Locale.current.language.languageCode?.identifier ?? "en"
            var c = URLComponents(string: "https://translate.google.com/translate")!
            c.queryItems = [.init(name: "sl", value: "auto"), .init(name: "tl", value: lang), .init(name: "u", value: u.absoluteString)]
            if let target = c.url { t.webView?.load(URLRequest(url: target)) }
        case "split-view": toggleSplit()
        case "keep-little-window":
            if let w = NSApp.keyWindow as? LittleWindow { w.keepAsTab?() }
        default: return false
        }
        return true
    }

    /// The URL to copy or share: without tracking parameters when clean-links is on.
    func cleanedForSharing(_ u: URL) -> URL { config.bool("clean-links") ? LinkCleaner.clean(u) : u }

    // MARK: Mute

    /// Mutes or unmutes a tab's page (WebKit's page mute: covers every frame and Web Audio).
    func setMuted(_ t: Tab, _ muted: Bool) {
        t.muted = muted
        if let w = t.webView { Self.applyMute(muted, to: w) }
        rebuildSidebars()
    }

    static func applyMute(_ muted: Bool, to w: WKWebView) {
        let sel = NSSelectorFromString("_setPageMuted:")
        guard w.responds(to: sel) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(w.method(for: sel), to: Setter.self)(w, sel, muted ? 1 : 0)
    }

    // MARK: Picture in picture

    private func pictureInPicture() {
        guard let w = activeTab?.webView else { return }
        let js = """
        (() => {
          if (document.pictureInPictureElement) { document.exitPictureInPicture(); return "exit"; }
          const vs = [...document.querySelectorAll("video")].filter(v => v.readyState > 0);
          for (const v of document.querySelectorAll("video")) if (v.webkitPresentationMode === "picture-in-picture") {
            v.webkitSetPresentationMode("inline"); return "exit"; }
          const v = vs.find(v => !v.paused) || vs.sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0];
          if (!v) return "none";
          v.removeAttribute("disablepictureinpicture");
          v.disablePictureInPicture = false;
          if (v.webkitSupportsPresentationMode && v.webkitSupportsPresentationMode("picture-in-picture")) {
            v.webkitSetPresentationMode("picture-in-picture"); return "ok"; }
          if (v.requestPictureInPicture) { v.requestPictureInPicture(); return "ok"; }
          return "unsupported";
        })()
        """
        w.evaluateJavaScript(js) { [weak self] r, _ in
            switch r as? String {
            case "none": self?.showNotice("No video on this page")
            case "unsupported": self?.showNotice("This video can’t play in picture in picture")
            default: break
            }
        }
    }

    // MARK: Reader

    private func toggleReader() {
        guard let w = activeTab?.webView else { return }
        w.evaluateJavaScript(Self.readerScript, in: nil, in: .defaultClient) { [weak self] r in
            if case .success(let v) = r, v as? String == "none" { self?.showNotice("No article found on this page") }
        }
    }

    static let readerScript = #"""
    (() => {
      const old = document.getElementById("arclite-reader");
      if (old) { old.remove(); document.documentElement.style.overflow = window.__arcliteReaderOverflow || ""; return "off"; }
      let best = null, bestScore = 0;
      for (const el of document.querySelectorAll("article, main, [role=main], div, section")) {
        let score = 0;
        for (const p of el.querySelectorAll(":scope > p, :scope > div > p, :scope > section > p")) score += (p.innerText || "").trim().length;
        if (el.tagName === "ARTICLE") score *= 1.3;
        if (score > bestScore) { bestScore = score; best = el; }
      }
      if (!best || bestScore < 400) return "none";
      const title = (document.querySelector("h1")?.innerText || document.title || "").trim();
      const body = best.cloneNode(true);
      body.querySelectorAll("script, style, noscript, iframe, form, button, input, select, textarea, nav, aside, footer, svg, canvas, video, audio, [aria-hidden=true], [hidden], [class*=share], [class*=social], [class*=related], [class*=newsletter], [class*=comment], [class*=promo], [class*=advert], [id*=ad-], [class*=ad-]").forEach(e => e.remove());
      body.querySelectorAll("*").forEach(e => {
        for (const a of [...e.attributes]) if (!["href", "src", "srcset", "alt", "title", "colspan", "rowspan"].includes(a.name)) e.removeAttribute(a.name);
        if (e.tagName === "IMG" && !e.getAttribute("src")) e.remove();
      });
      const h = body.querySelector("h1"); if (h && h.innerText.trim() === title) h.remove();
      const dark = matchMedia("(prefers-color-scheme: dark)").matches;
      const host = document.createElement("div");
      host.id = "arclite-reader";
      host.style.cssText = "position:fixed;inset:0;z-index:2147483647;overflow:auto;background:" + (dark ? "#1c1b1a" : "#fbf9f4");
      const root = host.attachShadow({ mode: "open" });
      root.innerHTML = `<style>
        .wrap { max-width: 680px; margin: 0 auto; padding: 56px 28px 120px; font: 20px/1.65 "New York", "Iowan Old Style", Georgia, serif; color: ${dark ? "#e8e4dc" : "#24211d"}; }
        .site { font: 13px -apple-system, sans-serif; letter-spacing: .04em; text-transform: uppercase; opacity: .6; margin-bottom: 10px; }
        h1 { font-size: 36px; line-height: 1.2; margin: 0 0 28px; }
        h2, h3 { line-height: 1.3; margin-top: 1.6em; }
        img, figure { max-width: 100%; height: auto; border-radius: 6px; }
        figure { margin: 1.4em 0; } figcaption { font-size: 15px; opacity: .7; }
        a { color: ${dark ? "#9ec1ff" : "#1d5fd1"}; }
        pre, code { font: 15px ui-monospace, Menlo, monospace; white-space: pre-wrap; }
        blockquote { margin: 1.2em 0; padding-left: 1em; border-left: 3px solid ${dark ? "#555" : "#ccc"}; opacity: .85; }
        .close { position: fixed; top: 14px; right: 18px; font: 13px -apple-system, sans-serif; opacity: .6; cursor: pointer; background: none; border: 0; color: ${dark ? "#e8e4dc" : "#24211d"}; }
      </style><button class="close">Close reader (Esc)</button><div class="wrap"><div class="site"></div><h1></h1><div class="body"></div></div>`;
      root.querySelector(".site").textContent = location.hostname.replace(/^www\./, "");
      root.querySelector("h1").textContent = title;
      root.querySelector(".body").appendChild(body);
      const close = () => { host.remove(); document.documentElement.style.overflow = window.__arcliteReaderOverflow || ""; removeEventListener("keydown", esc, true); };
      const esc = e => { if (e.key === "Escape") { e.preventDefault(); close(); } };
      root.querySelector(".close").onclick = close;
      addEventListener("keydown", esc, true);
      window.__arcliteReaderOverflow = document.documentElement.style.overflow;
      document.documentElement.style.overflow = "hidden";
      document.documentElement.appendChild(host);
      return "on";
    })()
    """#

    // MARK: Split view

    /// Shows the tab you used before this one beside it, or ends the split.
    private func toggleSplit() {
        if current.splitTabID != nil { current.splitTabID = nil; current.showActiveTab(); return }
        guard let t = activeTab else { return }
        let order = activeSpace.pinned + activeSpace.today.reversed()
        guard let other = Self.tabAfterClosing(t, order: order, mode: "recent") else {
            showNotice("Open another tab to split with"); return
        }
        split(with: other)
    }

    /// Shows `other` to the right of the current tab.
    func split(with other: Tab) {
        guard other !== activeTab else { return }
        current.splitTabID = other.id
        current.showActiveTab()
    }

    // MARK: Little Arc

    /// Opens a link from another app in a small window of its own (external-links = little).
    func openLittle(_ url: URL) {
        let sp = activeSpace
        let w = WKWebView(frame: .zero, configuration: makeConfiguration(for: sp))
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        w.isInspectable = config.bool("developer-extras")
        let ua = config.string("user-agent")
        if !ua.isEmpty { w.customUserAgent = ua }
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        let size = NSSize(width: min(1000, screen.width * 0.6), height: min(720, screen.height * 0.75))
        let panel = LittleWindow(contentRect: NSRect(origin: .zero, size: size),
                                 styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.title = url.host ?? "ArcLite"
        panel.contentView = w
        let keep = NSButton(title: "Open in ArcLite  ⌘O", target: nil, action: nil)
        keep.bezelStyle = .accessoryBarAction
        keep.controlSize = .small
        let bar = NSTitlebarAccessoryViewController()
        bar.layoutAttribute = .trailing
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: keep.fittingSize.width + 16, height: 28))
        keep.frame = NSRect(x: 4, y: (28 - keep.fittingSize.height) / 2, width: keep.fittingSize.width, height: keep.fittingSize.height)
        holder.addSubview(keep)
        bar.view = holder
        panel.addTitlebarAccessoryViewController(bar)
        panel.keepAsTab = { [weak self, weak panel, weak w] in
            guard let self, let panel, let w else { return }
            self.popupWindows.removeValue(forKey: ObjectIdentifier(w))
            panel.contentView = nil
            panel.delegate = nil
            panel.close()
            // If the Private window it came from is gone, keep the page as a normal tab instead.
            let target = sp.isPrivate && !self.privateSpaces.contains(where: { $0 === sp })
                ? (self.windows.first(where: { !$0.isPrivate })?.activeSpace ?? self.spaces[0]) : sp
            self.openTab(url: w.url ?? url, in: target, webView: w)
            if !self.isWindowVisible { self.showWindow() } else { self.window.makeKeyAndOrderFront(nil) }
        }
        keep.target = panel
        keep.action = #selector(LittleWindow.keepTapped)
        popupWindows[ObjectIdentifier(w)] = (panel, sp)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        w.load(URLRequest(url: url))
    }

    // MARK: Command bar

    func qualityOfLifeCommands() -> [CommandBar.Item] {
        var out: [CommandBar.Item] = []
        out.append(.init(title: "Clear Today", subtitle: "Archive Today tabs in this Space", icon: "close") { [weak self] in self?.perform("clear-today") })
        guard let t = activeTab else { return out }
        out.append(.init(title: "Copy Link as Markdown", subtitle: "[Title](url)", icon: "link") { [weak self] in self?.perform("copy-markdown") })
        out.append(.init(title: "Duplicate Tab", subtitle: "", icon: "tabs") { [weak self] in self?.perform("duplicate-tab") })
        out.append(.init(title: "Close Other Tabs", subtitle: "Today tabs in this Space; they go to the archive", icon: "close") { [weak self] in self?.perform("close-other-tabs") })
        out.append(.init(title: t.muted ? "Unmute Tab" : "Mute Tab", subtitle: "", icon: "speaker") { [weak self] in self?.perform("mute-tab") })
        out.append(.init(title: "Picture in Picture", subtitle: "Pop the video out into a floating window", icon: "expand") { [weak self] in self?.perform("picture-in-picture") })
        out.append(.init(title: "Reader Mode", subtitle: "The article as clean text", icon: "book") { [weak self] in self?.perform("reader-mode") })
        out.append(.init(title: "Translate Page", subtitle: "Google Translate", icon: "globe") { [weak self] in self?.perform("translate-page") })
        out.append(.init(title: current.splitTabID == nil ? "Split View" : "End Split View",
                         subtitle: current.splitTabID == nil ? "With the tab you used before this one" : "", icon: "sidebar-right") { [weak self] in
            self?.perform("split-view")
        })
        return out
    }
}

extension LittleWindow {
    @objc func keepTapped() { keepAsTab?() }
}
