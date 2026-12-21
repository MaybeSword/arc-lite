import WebKit

/// Tracks whether a page is playing audible media, so the lifecycle never freezes or discards it.
/// A tiny user script in every frame reports changes of "is any unmuted <audio>/<video> playing"
/// through a script message. Each frame has a random id; a tab is playing while any frame says so.
/// The same script reports typed but unsent input ({id, dirty}), so such a tab is never discarded
/// or archived: text typed into a field (or an editable area) since the last submit or page load.
enum MediaTracker {
    static let handlerName = "arcliteMedia"

    static let script = WKUserScript(source: """
    (() => {
      const id = Math.random().toString(36).slice(2);
      let last = false, timer = 0;
      const playing = () => Array.from(document.querySelectorAll('audio,video'))
        .some(m => !m.paused && !m.ended && !m.muted && m.volume > 0 && m.readyState > 2);
      const report = () => {
        timer = 0;
        const now = playing();
        if (now === last) return;
        last = now;
        try { window.webkit.messageHandlers.\(handlerName).postMessage({ id, playing: now }); } catch (e) {}
      };
      const schedule = () => { if (!timer) timer = setTimeout(report, 250); };
      for (const e of ['play', 'playing', 'pause', 'ended', 'emptied', 'volumechange'])
        document.addEventListener(e, schedule, true);
      let dirty = false;
      const skip = ['button','submit','reset','checkbox','radio','range','color','file','image','hidden','search','password'];
      const setDirty = (v) => { if (v === dirty) return; dirty = v;
        try { window.webkit.messageHandlers.\(handlerName).postMessage({ id, dirty: v }); } catch (e) {} };
      document.addEventListener('input', (e) => {
        const t = e.target;
        if (!e.isTrusted || !t) return;
        if ((t.tagName === 'INPUT' && !skip.includes((t.type || '').toLowerCase())) || t.tagName === 'TEXTAREA' || t.isContentEditable) setDirty(true);
      }, true);
      document.addEventListener('submit', () => setDirty(false), true);
      // Play/pause helpers for the sidebar mini-player and the media keys (same page world).
      const media = () => Array.from(document.querySelectorAll('audio,video'));
      window.__arcliteMedia = {
        play() {
          let n = 0;
          for (const m of media()) if (m.paused && !m.ended && m.currentTime > 0) {
            const p = m.play(); if (p && p.catch) p.catch(() => {}); n++;
          }
          return n;
        },
        pause() {
          let n = 0;
          for (const m of media()) if (!m.paused && !m.ended) { m.pause(); n++; }
          return n;
        },
      };
      addEventListener('pagehide', () => { if (last) { last = false;
        try { window.webkit.messageHandlers.\(handlerName).postMessage({ id, playing: false }); } catch (e) {} }
        setDirty(false); });
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false)

    /// Installs the script and handler on a configuration (child windows inherit the controller).
    static func install(on cfg: WKWebViewConfiguration, handler: WKScriptMessageHandler) {
        let ucc = cfg.userContentController
        ucc.addUserScript(script)
        ucc.removeScriptMessageHandler(forName: handlerName)
        ucc.add(WeakScriptHandler(handler), name: handlerName)
    }

    /// Removes the handler when the web view goes away. WebKit's handler bookkeeping retains the
    /// controller, so without this every closed or discarded tab leaks its controller, handler and
    /// user scripts (measured: one per web view, never freed).
    static func uninstall(from ucc: WKUserContentController) {
        ucc.removeAllScriptMessageHandlers()
        ucc.removeAllUserScripts()
    }

    /// Parses an unsent-input report into (frame id, dirty).
    static func parseDirty(_ body: Any) -> (String, Bool)? {
        guard let d = body as? [String: Any], let id = d["id"] as? String, let v = d["dirty"] as? Bool else { return nil }
        return (id, v)
    }

    /// Parses a message into (frame id, playing).
    static func parse(_ body: Any) -> (String, Bool)? {
        guard let d = body as? [String: Any], let id = d["id"] as? String, let p = d["playing"] as? Bool else { return nil }
        return (id, p)
    }
}

/// WKUserContentController retains its handlers; this breaks the cycle.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}
