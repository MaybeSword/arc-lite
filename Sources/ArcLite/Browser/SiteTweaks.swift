import AppKit
import WebKit

// Built-in replacements for the Unhook and Volume Master extensions, plus limits on short-video feeds:
// YouTube Shorts, recommendations and comments can be hidden, Instagram Reels and TikTok's scrolling
// feed are blocked, and each tab has its own volume from 0 to 600%. Every switch is a config key.

/// The switches, read from the config. Pure, so the URL rules are unit tested.
struct SiteTweaks: Equatable, Codable {
    var youtubeAds = true
    var youtubeShorts = true
    var youtubeRecommendations = false
    var youtubeComments = false
    var instagramReels = true
    var tiktokScrolling = true

    init() {}

    init(config c: Config) {
        youtubeAds = c.bool("youtube-block-ads")
        youtubeShorts = c.bool("youtube-hide-shorts")
        youtubeRecommendations = c.bool("youtube-hide-recommendations")
        youtubeComments = c.bool("youtube-hide-comments")
        instagramReels = c.bool("instagram-block-reels")
        tiktokScrolling = c.bool("tiktok-block-scrolling")
    }

    enum Decision: Equatable {
        case allow
        /// Load this instead (a Short opened as a normal video).
        case redirect(URL)
        /// Don't load; the text says what was blocked and which key turns it off.
        case block(String)
    }

    static func matches(_ host: String, _ site: String) -> Bool {
        let h = host.lowercased()
        return h == site || h.hasSuffix("." + site)
    }

    /// Paths that are a TikTok feed rather than one video or profile.
    static let tiktokFeeds: Set<String> = ["", "foryou", "following", "explore", "friends", "live"]

    func decide(_ url: URL) -> Decision {
        guard let host = url.host, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return .allow }
        let parts = url.path.split(separator: "/").map { $0.lowercased() }
        if youtubeShorts, Self.matches(host, "youtube.com"), parts.first == "shorts", parts.count > 1,
           var c = URLComponents(string: "https://www.youtube.com/watch") {
            c.queryItems = [URLQueryItem(name: "v", value: String(url.path.split(separator: "/")[1]))]
            return c.url.map { .redirect($0) } ?? .allow
        }
        if instagramReels, Self.matches(host, "instagram.com"),
           parts.first == "reels" || parts.first == "reel" || parts.dropFirst().first == "reels" || parts.dropFirst().first == "reel" {
            return .block("Instagram Reels are blocked. Turn this off with instagram-block-reels = false.")
        }
        if tiktokScrolling, Self.matches(host, "tiktok.com"), Self.tiktokFeeds.contains(parts.first ?? "") {
            return .block("The TikTok feed is blocked. Links to single videos still open. Turn this off with tiktok-block-scrolling = false.")
        }
        return .allow
    }

    /// Volume steps, as gain (1 = 100%).
    static let maxVolume = 6.0
    static func step(_ v: Double, up: Bool) -> Double {
        let s = v < 1 || (v == 1 && !up) ? 0.1 : 0.25
        let n = ((v + (up ? s : -s)) * 100).rounded() / 100
        return min(maxVolume, max(0, n))
    }

    // MARK: YouTube ads

    /// Runs in the page's own world on YouTube (every frame, so embeds too), before YouTube's scripts:
    /// removes the ad schedule from the player data, the same keys uBlock Origin prunes, and skips any
    /// ad that still starts (muted, sped up, then the skip button). Installed only while youtube-block-ads is on.
    static let youtubeAdsScript = #"""
    (() => {
    const h = location.hostname.toLowerCase();
    const on = d => h === d || h.endsWith("." + d);
    if (!(on("youtube.com") || on("youtube-nocookie.com")) || window.__arcliteYTAds) return;
    Object.defineProperty(window, "__arcliteYTAds", { value: true });
    const KEYS = ["adPlacements", "adSlots", "playerAds"];
    const prune = o => {
        if (!o || typeof o !== "object") return o;
        for (const k of KEYS) if (k in o) delete o[k];
        if (o.playerResponse && typeof o.playerResponse === "object") prune(o.playerResponse);
        return o;
    };
    const parse = JSON.parse;
    JSON.parse = function () { return prune(parse.apply(this, arguments)); };
    const json = Response.prototype.json;
    Response.prototype.json = function () { return json.apply(this, arguments).then(prune); };
    for (const name of ["ytInitialPlayerResponse", "playerResponse"]) {
        let v;
        try {
            Object.defineProperty(window, name, { configurable: true, get: () => v, set: x => { v = prune(x); } });
        } catch {}
    }
    // Keep the shared popup container alive for subsequent menus and dialogs.
    const dialog = 'dialog,tp-yt-paper-dialog,[role="dialog"],[role="alertdialog"],[aria-modal="true"]';
    const overlay = dialog + ',ytd-popup-container > *,.ytp-error,ytd-modal-with-title-and-button-renderer,[class~="modal"],[class~="overlay"],[class$="-modal"],[class$="-overlay"]';
    const marker = /\bad[-_ ]?block|enforcement[-_ ]?(message|dialog|modal|overlay)|player[-_ ]?blocked/i;
    const warning = /\bad.?blockers?\b|video player (?:will be|is|has been) blocked/i;
    const disableDetection = () => {
        const flags = window.ytcfg?.get?.("EXPERIMENT_FLAGS");
        if (!flags) return;
        for (const key of Object.keys(flags)) {
            if (/(^|_)ad(_?block|s?_enforcement)/i.test(key) && flags[key] === true) flags[key] = false;
        }
    };
    document.addEventListener("DOMContentLoaded", disableDetection);
    document.addEventListener("yt-navigate-start", disableDetection);

    // A synchronous pause queues a media event, so remember recent playback across
    // the observer delivery without restarting a video the user left paused.
    const playing = new WeakMap();
    document.addEventListener("playing", e => playing.set(e.target, Infinity), true);
    document.addEventListener("pause", e => {
        if (playing.get(e.target) === Infinity) playing.set(e.target, Date.now() + 500);
    }, true);
    const recover = () => {
        for (const el of [document.documentElement, document.body]) {
            if (el && /^(hidden|clip)$/.test(el.style.overflow)) el.style.removeProperty("overflow");
        }
        const player = document.querySelector(".html5-video-player");
        if (!player) return;
        player.classList.remove("adblock-enforcement", "player-blocked");
        const video = player.querySelector("video");
        if (video && playing.get(video) > Date.now() && video.paused && !video.ended) video.play().catch(() => {});
    };
    // MutationObserver batches insertions before paint. Inspect only new branches
    // and deduplicate candidates when a dialog is assembled in several steps.
    new MutationObserver(records => {
        const candidates = new Set();
        const remove = new Set();
        const inspect = el => {
            if (el.matches(overlay)) candidates.add(el);
            if (el.localName === "ytd-enforcement-message-view-model" ||
                marker.test(el.localName) || marker.test(el.id) || marker.test(el.getAttribute("class"))) {
                const box = el.closest(dialog) || el.closest(overlay);
                if (box || el.localName.includes("-")) remove.add(box || el);
            }
        };
        const roots = new Set();
        for (const record of records) {
            for (const node of record.addedNodes) {
                if (!node.isConnected) continue;
                const box = node.parentElement?.closest(overlay);
                if (box) candidates.add(box);
                if (node.nodeType === 1) roots.add(node);
            }
        }
        for (const node of roots) {
            if (roots.has(node.parentElement)) continue;
            inspect(node);
            const walk = document.createTreeWalker(node, NodeFilter.SHOW_ELEMENT);
            while (walk.nextNode()) inspect(walk.currentNode);
        }
        for (const box of candidates) {
            if (warning.test(box.getAttribute("aria-label")) || warning.test(box.textContent))
                remove.add(box.closest(dialog) || box);
        }
        if (!remove.size) return;
        for (const box of remove) box.remove();
        if (!document.querySelector('dialog[open],[aria-modal="true"],tp-yt-paper-dialog[opened]')) {
            document.querySelectorAll("tp-yt-iron-overlay-backdrop.opened").forEach(el => el.remove());
            recover();
        }
    }).observe(document, { childList: true, subtree: true });

    // Whatever gets through: mute it, run it to the end, press skip.
    let saved = null;
    setInterval(() => {
        const p = document.querySelector(".html5-video-player");
        const v = p && p.querySelector("video");
        if (!v) return;
        if (p.classList.contains("ad-showing") || p.classList.contains("ad-interrupting")) {
            if (!saved) saved = { muted: v.muted, rate: v.playbackRate };
            v.muted = true;
            try { v.playbackRate = 16; } catch {}
            if (isFinite(v.duration) && v.duration > 0 && v.currentTime < v.duration - 0.1) v.currentTime = v.duration;
            const skip = document.querySelector(".ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button-container button");
            if (skip) skip.click();
        } else if (saved) {
            v.muted = saved.muted;
            v.playbackRate = saved.rate === 16 ? 1 : saved.rate;
            saved = null;
        }
    }, 250);
    })();
    """#

    // MARK: Page script

    /// Runs in its own content world on every page, so pages can't see or undo it. `S` is the
    /// switches as JSON; `__arcliteTweaks.update(S)` and `.setVolume(g)` change them later.
    static let script = #"""
    (() => {
    if (window.__arcliteTweaks) return;
    const T = window.__arcliteTweaks = { s: S, gain: 1 };
    const host = location.hostname.toLowerCase();
    const on = site => host === site || host.endsWith("." + site);
    const YT = on("youtube.com"), IG = on("instagram.com"), TT = on("tiktok.com");

    // Hiding
    const css = () => {
        const s = T.s; let c = "";
        if (YT && s.youtubeAds) c += `
            ytd-ad-slot-renderer, ytd-in-feed-ad-layout-renderer, ytd-display-ad-renderer, ytd-promoted-sparkles-web-renderer,
            ytd-promoted-video-renderer, ytd-companion-slot-renderer, ytd-action-companion-ad-renderer, ytd-banner-promo-renderer,
            ytd-statement-banner-renderer, ytd-player-legacy-desktop-watch-ads-renderer, #player-ads, #masthead-ad,
            ytd-rich-item-renderer:has(ytd-ad-slot-renderer), ytd-rich-section-renderer:has(ytd-ad-slot-renderer),
            ytd-merch-shelf-renderer, .ytp-ad-overlay-container, .ytp-ad-overlay-slot, .ytd-mealbar-promo-renderer,
            ytm-promoted-sparkles-web-renderer, ad-slot-renderer, ytm-companion-ad-renderer { display: none !important; }`;
        if (YT && s.youtubeShorts) c += `
            ytd-reel-shelf-renderer, ytd-rich-shelf-renderer[is-shorts], ytd-reel-video-renderer,
            ytm-shorts-lockup-view-model, ytm-shorts-lockup-view-model-v2, grid-shelf-view-model:has(ytm-shorts-lockup-view-model),
            ytd-rich-section-renderer:has(ytm-shorts-lockup-view-model), ytd-rich-section-renderer:has([is-shorts]),
            ytd-guide-entry-renderer:has(a[title="Shorts"]), ytd-mini-guide-entry-renderer:has(a[title="Shorts"]),
            ytd-mini-guide-entry-renderer[aria-label="Shorts"], yt-tab-shape[tab-title="Shorts"],
            ytd-video-renderer:has(a[href^="/shorts/"]), ytd-grid-video-renderer:has(a[href^="/shorts/"]),
            ytd-rich-item-renderer:has(a[href^="/shorts/"]), ytd-compact-video-renderer:has(a[href^="/shorts/"]),
            yt-chip-cloud-chip-renderer:has([title="Shorts"]) { display: none !important; }`;
        if (YT && s.youtubeRecommendations) c += `
            ytd-browse[page-subtype="home"] ytd-rich-grid-renderer, #related, ytd-watch-next-secondary-results-renderer,
            .ytp-endscreen-content, .ytp-ce-element, .ytp-autonav-endscreen-countdown-overlay { display: none !important; }`;
        if (YT && s.youtubeComments) c += `#comments, ytd-comments { display: none !important; }`;
        if (IG && s.instagramReels) c += `
            a[href="/reels/"], a[href^="/reels/"], a[href*="/reel/"], div:has(> a[href*="/reel/"]) { display: none !important; }`;
        if (TT && s.tiktokScrolling) c += `
            html, body { overflow: hidden !important; overscroll-behavior: none !important; }
            * { scroll-snap-type: none !important; }
            [data-e2e="arrow-right"], [data-e2e="arrow-left"], [data-e2e="video-switch"], button[aria-label*="next" i],
            button[aria-label*="previous" i], [data-e2e="recommend-list-item-container"] ~ [data-e2e="recommend-list-item-container"] { display: none !important; }`;
        return c;
    };
    let style;
    const applyCSS = () => {
        if (!style) { style = document.createElement("style"); style.id = "arclite-site-tweaks"; }
        style.textContent = css();
        const root = document.head || document.documentElement;
        if (root && style.parentNode !== root) root.appendChild(style);
    };

    // Blocking pages that single-page apps open without a real navigation
    const tiktokFeeds = ["", "foryou", "following", "explore", "friends", "live"];
    const verdict = () => {
        const s = T.s, p = location.pathname.split("/").filter(Boolean).map(x => x.toLowerCase());
        if (YT && s.youtubeShorts && p[0] === "shorts" && p[1]) return { go: "/watch?v=" + location.pathname.split("/")[2] };
        if (IG && s.instagramReels && (p[0] === "reels" || p[0] === "reel" || p[1] === "reels" || p[1] === "reel"))
            return { block: "Instagram Reels are blocked in ArcLite." };
        if (TT && s.tiktokScrolling && tiktokFeeds.includes(p[0] || "")) return { block: "The TikTok feed is blocked in ArcLite." };
        return null;
    };
    let shield;
    const guard = () => {
        const v = verdict();
        if (v && v.go) { location.replace(v.go); return; }
        if (v && v.block) {
            document.querySelectorAll("video, audio").forEach(m => { try { m.pause(); m.muted = true; } catch (e) {} });
            if (!shield) {
                shield = document.createElement("div");
                shield.style.cssText = "position:fixed;inset:0;z-index:2147483647;background:#111;color:#eee;display:flex;" +
                    "flex-direction:column;align-items:center;justify-content:center;gap:16px;font:16px -apple-system,system-ui;";
                const msg = document.createElement("div"); msg.className = "m";
                const back = document.createElement("button");
                back.textContent = "Go Back";
                back.style.cssText = "font:inherit;padding:8px 18px;border-radius:8px;border:0;background:#333;color:#eee;cursor:pointer";
                back.onclick = () => history.length > 1 ? history.back() : location.replace("/");
                shield.append(msg, back);
            }
            shield.querySelector(".m").textContent = v.block;
            if (document.documentElement && shield.parentNode !== document.documentElement) document.documentElement.appendChild(shield);
        } else if (shield && shield.parentNode) shield.remove();
    };

    // TikTok: no scrolling to the next video
    const scrollKeys = new Set(["ArrowDown", "ArrowUp", "PageDown", "PageUp", " ", "Home", "End", "j", "k"]);
    const stop = e => {
        if (!(TT && T.s.tiktokScrolling)) return;
        if (e.type === "keydown") {
            const t = e.target;
            if (!scrollKeys.has(e.key) || (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)))) return;
        }
        e.preventDefault(); e.stopImmediatePropagation();
    };
    if (TT) for (const type of ["wheel", "touchmove", "keydown"]) window.addEventListener(type, stop, { capture: true, passive: false });

    // Volume: Web Audio gain for boosts, the element's own volume when the media is cross-origin
    // (Web Audio would play cross-origin media as silence).
    let ctx;
    const nodes = new WeakMap(), base = new WeakMap();
    const routable = m => {
        const src = m.currentSrc || m.src || "";
        if (!src || src.startsWith("blob:") || src.startsWith("data:")) return true;
        try { return new URL(src, location.href).origin === location.origin || m.crossOrigin !== null; } catch (e) { return false; }
    };
    const applyVolume = m => {
        const g = T.gain;
        if (nodes.has(m)) { nodes.get(m).gain.value = g; return; }
        if (g === 1 && !base.has(m)) return;
        if (g > 1 && routable(m) && ctx && ctx.state === "running") {
            try {
                const source = ctx.createMediaElementSource(m), gain = ctx.createGain();
                source.connect(gain).connect(ctx.destination);
                gain.gain.value = g; nodes.set(m, gain);
                if (base.has(m)) { m.volume = base.get(m); base.delete(m); }
                return;
            } catch (e) {}
        }
        if (!base.has(m)) base.set(m, m.volume);
        m.volume = Math.min(1, base.get(m) * Math.min(1, g));
    };
    T.setVolume = async g => {
        T.gain = g;
        if (g > 1 && !ctx) { try { ctx = new AudioContext(); } catch (e) {} }
        // resume() never settles until the page has had a click; don't wait on it forever.
        if (ctx && ctx.state !== "running") {
            try { await Promise.race([ctx.resume(), new Promise(r => setTimeout(r, 500))]); } catch (e) {}
        }
        const media = [...document.querySelectorAll("video, audio")];
        media.forEach(applyVolume);
        const boosted = media.filter(m => nodes.has(m)).length;
        return { media: media.length, boosted, limited: g > 1 && media.length > boosted,
                 needsClick: g > 1 && !!ctx && ctx.state !== "running" };
    };
    document.addEventListener("play", e => { if (e.target instanceof HTMLMediaElement) applyVolume(e.target); }, true);
    // A boost waits for audio to be allowed, which takes a click in the page: apply it on that click.
    const unlock = () => {
        if (!ctx || ctx.state === "running" || T.gain <= 1) return;
        ctx.resume().then(() => document.querySelectorAll("video, audio").forEach(applyVolume)).catch(() => {});
    };
    for (const type of ["pointerdown", "keydown"]) window.addEventListener(type, unlock, true);

    T.update = s => { T.s = s; applyCSS(); guard(); };
    applyCSS(); guard();
    new MutationObserver(() => { if (style && !style.isConnected) applyCSS(); }).observe(document, { childList: true, subtree: true });
    let last = location.href;
    setInterval(() => { if (location.href !== last) { last = location.href; guard(); } else if (shield && shield.isConnected) guard(); }, 400);
    window.addEventListener("popstate", guard, true);
    })();
    """#
}

extension BrowserController {
    var siteTweaks: SiteTweaks { SiteTweaks(config: config) }

    /// Adds the site script to a new page's configuration.
    func installSiteTweaks(_ cfg: WKWebViewConfiguration) {
        guard let data = try? JSONEncoder().encode(siteTweaks), let json = String(data: data, encoding: .utf8) else { return }
        let source = "const S = \(json);\n" + SiteTweaks.script
        cfg.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                                             forMainFrameOnly: true, in: .defaultClient))
        if siteTweaks.youtubeAds {
            cfg.userContentController.addUserScript(WKUserScript(source: SiteTweaks.youtubeAdsScript, injectionTime: .atDocumentStart,
                                                                 forMainFrameOnly: false, in: .page))
        }
    }

    /// Sends changed switches to every open page.
    func pushSiteTweaks() {
        guard let data = try? JSONEncoder().encode(siteTweaks), let json = String(data: data, encoding: .utf8) else { return }
        for s in allSpaces { for t in s.allTabs {
            t.webView?.evaluateJavaScript("window.__arcliteTweaks && window.__arcliteTweaks.update(\(json))", in: nil, in: .defaultClient)
        } }
    }

    /// What the site rules say about a top-level navigation.
    func siteTweakDecision(for url: URL) -> SiteTweaks.Decision { siteTweaks.decide(url) }

    // MARK: Volume

    func changeVolume(_ action: String) {
        guard let tab = activeTab, let view = tab.webView else { return }
        switch action {
        case "volume-up": tab.volume = SiteTweaks.step(tab.volume, up: true)
        case "volume-down": tab.volume = SiteTweaks.step(tab.volume, up: false)
        default: tab.volume = 1
        }
        applyVolume(tab.volume, to: view, announce: true)
    }

    /// Re-applies a tab's volume after its page (re)loads.
    func restoreVolume(_ tab: Tab) {
        guard tab.volume != 1, let view = tab.webView else { return }
        applyVolume(tab.volume, to: view, announce: false)
    }

    private func applyVolume(_ gain: Double, to view: WKWebView, announce: Bool) {
        let percent = Int((gain * 100).rounded())
        view.callAsyncJavaScript("return window.__arcliteTweaks ? await window.__arcliteTweaks.setVolume(g) : null",
                                 arguments: ["g": gain], in: nil, in: .defaultClient) { [weak self] result in
            guard announce, let self else { return }
            let info = (try? result.get()) as? [String: Any]
            var text = "Volume \(percent)%"
            if (info?["needsClick"] as? Bool) == true { text += " (click the page once to boost above 100%)" }
            else if (info?["limited"] as? Bool) == true { text += " (this page’s player can’t go above 100%)" }
            self.showNotice(text)
        }
    }

    // MARK: Command bar toggles

    func siteTweakCommands() -> [CommandBar.Item] {
        let t = siteTweaks
        func toggle(_ title: String, _ key: String, _ isOn: Bool, _ subtitle: String) -> CommandBar.Item {
            .init(title: title, subtitle: subtitle, icon: "settings") { [weak self] in
                ConfigManager.shared.set(key, isOn ? "false" : "true")
                self?.showNotice("\(title): done")
            }
        }
        return [
            toggle(t.youtubeAds ? "YouTube: Allow Ads" : "YouTube: Block Ads", "youtube-block-ads", t.youtubeAds,
                   "Video ads and feed ads; takes effect on newly opened tabs"),
            toggle(t.youtubeRecommendations ? "YouTube: Show Recommendations" : "YouTube: Hide Recommendations",
                   "youtube-hide-recommendations", t.youtubeRecommendations, "Home feed, related videos and end screens"),
            toggle(t.youtubeShorts ? "YouTube: Show Shorts" : "YouTube: Hide Shorts", "youtube-hide-shorts", t.youtubeShorts,
                   "Shorts shelves and tabs; Shorts links open as normal videos"),
            toggle(t.youtubeComments ? "YouTube: Show Comments" : "YouTube: Hide Comments", "youtube-hide-comments",
                   t.youtubeComments, "Comments under videos"),
            .init(title: "Volume Up", subtitle: "This tab, up to 600%", icon: "settings") { [weak self] in self?.perform("volume-up") },
            .init(title: "Volume Down", subtitle: "This tab", icon: "settings") { [weak self] in self?.perform("volume-down") },
            .init(title: "Reset Volume", subtitle: "This tab back to 100%", icon: "settings") { [weak self] in self?.perform("volume-reset") },
        ]
    }
}

extension BrowserController {
    /// "Version/26.6 Safari/605.1.15", from the installed Safari (same WebKit as ArcLite), else from macOS.
    static let safariUserAgentSuffix: String = {
        let plist = NSDictionary(contentsOfFile: "/Applications/Safari.app/Contents/Info.plist")
        var version = plist?["CFBundleShortVersionString"] as? String ?? ""
        if version.isEmpty {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            version = "\(v.majorVersion).\(v.minorVersion)"
        }
        let parts = version.split(separator: ".").prefix(2)
        return "Version/\(parts.joined(separator: ".")) Safari/605.1.15"
    }()
}
