import WebKit

// Vimium-style link hints: press F on a page (not while typing in a field) to label every visible
// link with letters; typing a label clicks it, holding Shift opens it in a background tab instead.
// Entirely a page script (installed like SiteTweaks); only opening a background tab needs Swift,
// since that can't be done from inside the page.
enum LinkHints {
    static let handlerName = "arcliteLinkHints"

    /// Runs in its own content world on every page. `E` is whether the feature is on; `window
    /// .__arcliteLinkHints.update(e)` flips it later without a reload.
    static let script = #"""
    (E => {
    if (window.__arcliteLinkHints) { window.__arcliteLinkHints.update(E); return; }
    const T = window.__arcliteLinkHints = { enabled: E };
    const CHARS = "ASDFGHJKLQWERTYUIOPZXCVBNM";
    let active = false, overlay = null, hints = [], typed = "", keyHandler = null;

    const deepActive = () => {
        let el = document.activeElement;
        while (el && el.shadowRoot && el.shadowRoot.activeElement) el = el.shadowRoot.activeElement;
        return el;
    };

    const isEditable = el => {
        if (!el) return false;
        if (el.isContentEditable) return true;
        const tag = el.tagName;
        if (tag === "TEXTAREA" || tag === "SELECT") return true;
        if (tag === "INPUT") {
            const skip = ["button", "checkbox", "radio", "submit", "reset", "file", "image", "range", "color"];
            return !skip.includes((el.type || "text").toLowerCase());
        }
        return false;
    };

    const labelsFor = n => {
        let width = 1;
        while (Math.pow(CHARS.length, width) < n) width++;
        const out = [];
        for (let i = 0; i < n; i++) {
            let s = "", x = i;
            for (let j = 0; j < width; j++) { s = CHARS[x % CHARS.length] + s; x = Math.floor(x / CHARS.length); }
            out.push(s);
        }
        return out;
    };

    const visibleLinks = () => {
        const vw = innerWidth, vh = innerHeight, out = [];
        for (const a of document.querySelectorAll("a[href]")) {
            const r = a.getBoundingClientRect();
            if (r.width <= 0 || r.height <= 0) continue;
            if (r.bottom < 0 || r.top > vh || r.right < 0 || r.left > vw) continue;
            const style = getComputedStyle(a);
            if (style.visibility === "hidden" || style.display === "none") continue;
            out.push({ el: a, rect: r });
        }
        return out;
    };

    const stopKey = e => { e.preventDefault(); e.stopImmediatePropagation(); };

    const exit = () => {
        active = false; typed = "";
        if (overlay) { overlay.remove(); overlay = null; }
        hints = [];
        if (keyHandler) { removeEventListener("keydown", keyHandler, true); keyHandler = null; }
    };

    const activate = (hint, shift) => {
        const a = hint.el;
        exit();
        if (shift) {
            try {
                const href = new URL(a.getAttribute("href"), document.baseURI).href;
                window.webkit.messageHandlers.\#(handlerName).postMessage({ href });
            } catch (err) {}
            return;
        }
        a.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, view: window }));
    };

    const render = () => {
        for (const h of hints) {
            const show = h.label.startsWith(typed);
            h.badge.style.display = show ? "" : "none";
            h.badge.textContent = typed && show ? h.label.slice(0, typed.length) + "\u200b" + h.label.slice(typed.length) : h.label;
            h.badge.style.opacity = show ? "1" : "0";
        }
    };

    const show = () => {
        const links = visibleLinks();
        if (!links.length) return false;
        active = true; typed = "";
        overlay = document.createElement("div");
        overlay.style.cssText = "position:fixed;inset:0;z-index:2147483647;pointer-events:none;";
        const labels = labelsFor(links.length);
        hints = links.map((l, i) => {
            const badge = document.createElement("div");
            badge.textContent = labels[i];
            badge.style.cssText = "position:fixed;left:" + (l.rect.left - 1) + "px;top:" + (l.rect.top - 1) +
                "px;background:#ffd84d;color:#000;font:bold 11px/1.4 -apple-system,system-ui;padding:0 3px;" +
                "border-radius:3px;border:1px solid rgba(0,0,0,.4);box-shadow:0 1px 2px rgba(0,0,0,.3);" +
                "pointer-events:none;";
            overlay.appendChild(badge);
            return { label: labels[i], el: l.el, badge };
        });
        document.documentElement.appendChild(overlay);
        keyHandler = e => {
            if (e.key === "Escape") { stopKey(e); exit(); return; }
            if (e.metaKey || e.ctrlKey || e.altKey) return;
            stopKey(e);
            const key = e.key.length === 1 ? e.key.toUpperCase() : "";
            if (!key) return;
            const next = typed + key;
            const matches = hints.filter(h => h.label.startsWith(next));
            if (!matches.length) return;
            typed = next;
            const exact = matches.find(h => h.label === typed);
            if (exact && matches.length === 1) { activate(exact, e.shiftKey); return; }
            render();
        };
        addEventListener("keydown", keyHandler, true);
        render();
        return true;
    };

    const trigger = e => {
        if (!T.enabled || active) return;
        if (e.key !== "f" || e.metaKey || e.ctrlKey || e.altKey) return;
        if (isEditable(deepActive())) return;
        if (show()) stopKey(e);
    };
    addEventListener("keydown", trigger, true);

    T.update = e => { T.enabled = e; if (!e) exit(); };
    })
    """#

    /// Adds the script to a new page's configuration and wires the background-tab handler.
    static func install(on cfg: WKWebViewConfiguration, enabled: Bool, handler: WKScriptMessageHandler) {
        let source = script + "(\(enabled));"
        cfg.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                                              forMainFrameOnly: true, in: .defaultClient))
        cfg.userContentController.removeScriptMessageHandler(forName: handlerName, contentWorld: .defaultClient)
        cfg.userContentController.add(WeakScriptHandler(handler), contentWorld: .defaultClient, name: handlerName)
    }

    /// Parses a background-tab request into its URL, allowing only http/https (and file from a file page).
    static func parse(_ body: Any, from sourceURL: URL? = nil) -> URL? {
        guard let d = body as? [String: Any], let href = d["href"] as? String,
              let url = URL(string: href), let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "http" || scheme == "https" {
            guard let host = url.host, !host.isEmpty else { return nil }
            return url
        }
        if scheme == "file", sourceURL?.isFileURL == true { return url }
        return nil
    }
}

extension BrowserController {
    /// Installs link hints on a new page's configuration.
    func installLinkHints(_ cfg: WKWebViewConfiguration) {
        LinkHints.install(on: cfg, enabled: config.bool("link-hints-enabled"), handler: self)
    }

    /// Sends the current on/off state to every open page, without a reload.
    func pushLinkHints() {
        let enabled = config.bool("link-hints-enabled")
        let views = allSpaces.flatMap(\.allTabs).compactMap(\.webView)
            + windows.compactMap { $0.peek?.webView }
            + popupWindows.values.compactMap { $0.window.contentView as? WKWebView }
        for w in views {
            w.evaluateJavaScript("window.__arcliteLinkHints && window.__arcliteLinkHints.update(\(enabled))",
                                 in: nil, in: .defaultClient)
        }
    }

    /// A link hint chosen with Shift: open it in a background tab in the page's own Space.
    func handleLinkHintsMessage(_ m: WKScriptMessage) -> Bool {
        guard m.name == LinkHints.handlerName else { return false }
        guard m.frameInfo.isMainFrame, let w = m.webView,
              let url = LinkHints.parse(m.body, from: w.url) else { return true }
        if remoteBlocksNavigation(w, to: url) { return true }
        let space = tab(for: w)?.1 ?? popupWindows[ObjectIdentifier(w)]?.space ?? peekSpaces[ObjectIdentifier(w)]
        openTab(url: url, in: space, select: false)
        return true
    }
}
