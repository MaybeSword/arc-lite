import WebKit

/// The login form script. It runs in its own content world: page scripts share the DOM with it but
/// can't see its functions or its message handler, so a page can't post fake messages to ArcLite
/// or call fill() to read a password back. The native side checks every message's frame anyway.
///
/// Messages (all {type, ...}):
///   form      a frame shows a login form now ({fields: "password"|"username"}); reply {count}
///   username  first step of a multi-step login was sent ({username})
///   login     a login was sent ({username, password, how: "navigate"|"gone"|"submit"})
///   menu      the key icon was clicked ({x, y, w, h} in top-frame CSS pixels)
enum PasswordScript {
    static let handlerName = "arclitePasswords"
    static let world = WKContentWorld.world(name: "ArcLitePasswords")

    static let source = #"""
    (() => {
      if (window.__arclitePW) return;
      const H = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.arclitePasswords;
      if (!H) return;
      const post = (m) => { try { return H.postMessage(m); } catch (e) { return Promise.resolve(null); } };

      const isInput = (el) => el instanceof HTMLInputElement;
      const usable = (el) => isInput(el) && !el.disabled && !el.readOnly;
      const isPw = (el) => usable(el) && el.type === 'password';
      const isUser = (el) => usable(el) && ['text', 'email', 'tel'].includes(el.type);
      const visible = (el) => {
        if (!el || !el.isConnected) return false;
        const r = el.getBoundingClientRect();
        if (r.width < 4 || r.height < 4) return false;
        const s = getComputedStyle(el);
        return s.visibility !== 'hidden' && s.display !== 'none' && Number(s.opacity) > 0.05;
      };
      const words = (el) => [el.name, el.id, el.placeholder, el.getAttribute('aria-label'), el.autocomplete]
        .join(' ').toLowerCase();
      const userScore = (el) => {
        const a = (el.autocomplete || '').toLowerCase(), w = words(el);
        let s = 0;
        if (/\busername\b/.test(a)) s += 10;
        if (/\bemail\b/.test(a) || el.type === 'email') s += 6;
        if (/user|login|e-?mail|account|identifier|phone|handle/.test(w)) s += 4;
        if (/search|query|captcha|coupon|promo|zip|postal|otp|one-time|verification/.test(w)) s -= 20;
        return s;
      };
      const scopeOf = (el) => el.form || el.closest('form') || document;
      const all = (root, sel) => Array.from(root.querySelectorAll(sel));
      const passwords = (root) => all(root, 'input[type=password]').filter((e) => isPw(e) && visible(e));

      // The username belonging to a password field: the best-scoring text field before it in the
      // same form, or a field marked autocomplete=username (often hidden on step-two pages).
      const usernameFor = (pw) => {
        const root = scopeOf(pw);
        const before = all(root, 'input').filter((i) => isUser(i) && visible(i) &&
          (i.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING));
        let best = null, bs = -1;
        before.forEach((i, n) => { const s = userScore(i) + n * 0.01; if (s >= bs) { best = i; bs = s; } });
        if (best && bs > -10) return best;
        return all(root, 'input[autocomplete~="username"], input[autocomplete~="email"]').find((i) => i.value) || null;
      };
      // A username-only first step: a likely username field and no password field in its scope.
      const usernameStep = () => {
        if (passwords(document).length) return null;
        let best = null, bs = 3;
        all(document, 'input').forEach((i) => {
          if (!isUser(i) || !visible(i)) return;
          const s = userScore(i);
          if (s > bs) { best = i; bs = s; }
        });
        return best;
      };

      // What a form would save: login (one password) or a change/sign-up form (2-3 passwords,
      // the new one is the repeated or autocomplete=new-password one).
      const snapshot = (pw) => {
        const root = scopeOf(pw);
        const pws = passwords(root).filter((p) => p.value);
        if (!pws.length) return null;
        let pass = pws[0].value;
        if (pws.length > 1) {
          const marked = pws.find((p) => /new-password/.test(p.autocomplete || ''));
          const vals = pws.map((p) => p.value);
          const repeated = vals.find((v, i) => vals.indexOf(v) !== i);
          pass = repeated || (marked && marked.value) || vals[vals.length - 1];
        }
        const u = usernameFor(pws[0]);
        return { username: u ? u.value.trim() : '', password: pass, field: pws[0] };
      };

      let pending = null, watchTimer = 0, lastStep = '';
      const stopWatch = () => { if (watchTimer) clearInterval(watchTimer); watchTimer = 0; };
      const send = (how) => {
        if (!pending) return;
        const p = pending; pending = null; stopWatch();
        post({ type: 'login', username: p.username, password: p.password, how });
      };
      // A login was attempted without a page load (yet): send it when its field goes away or the
      // page unloads; forget it after 20 s (the login probably failed).
      const watch = (snap) => {
        pending = snap; stopWatch();
        const started = Date.now();
        watchTimer = setInterval(() => {
          if (!pending) return stopWatch();
          if (!visible(pending.field)) return send('gone');
          if (Date.now() - started > 20000) { pending = null; stopWatch(); }
        }, 300);
      };
      const stepSent = () => {
        const u = usernameStep();
        if (u && u.value.trim() && u.value.trim() !== lastStep) {
          lastStep = u.value.trim();
          post({ type: 'username', username: lastStep });
        }
      };
      // A click, Enter or submit: remember what the form holds.
      const attempt = (origin) => {
        const pw = passwords(document).find((p) => p.value);
        if (!pw) { stepSent(); return; }
        const s = snapshot(pw);
        if (s) watch(s);
      };

      document.addEventListener('submit', (e) => {
        if (!e.isTrusted && !(e.submitter)) { /* script submits still count; the values are the page's */ }
        const form = e.target;
        const pw = passwords(form).find((p) => p.value);
        if (!pw) { stepSent(); return; }
        const s = snapshot(pw);
        if (!s) return;
        watch(s);
        // Not cancelled: the page is about to load the form's target.
        setTimeout(() => { if (!e.defaultPrevented && pending) send('navigate'); }, 0);
      }, true);
      document.addEventListener('keydown', (e) => {
        if (e.isTrusted && e.key === 'Enter' && isInput(e.target)) attempt('enter');
      }, true);
      document.addEventListener('click', (e) => {
        if (!e.isTrusted) return;
        const b = e.target instanceof Element && e.target.closest('button, input[type=submit], input[type=button], input[type=image], [role=button], a');
        if (b) attempt('click');
      }, true);
      addEventListener('pagehide', () => send('navigate'), true);
      addEventListener('beforeunload', () => send('navigate'), true);

      // Key icon at the right edge of a focused login field when this site has saved logins.
      let saved = 0, icon = null, iconFor = null;
      const frameOffset = () => {
        let x = 0, y = 0, w = window;
        try {
          while (w !== w.top) {
            const fe = w.frameElement; if (!fe) return null;
            const r = fe.getBoundingClientRect();
            x += r.left + fe.clientLeft; y += r.top + fe.clientTop; w = w.parent;
          }
        } catch (e) { return null; }
        return { x, y };
      };
      const hideIcon = () => { if (icon) icon.style.display = 'none'; iconFor = null; };
      const placeIcon = () => {
        if (!icon || !iconFor) return;
        if (!visible(iconFor)) return hideIcon();
        const r = iconFor.getBoundingClientRect(), size = Math.min(22, Math.max(14, r.height - 8));
        Object.assign(icon.style, { display: 'block', width: size + 'px', height: size + 'px',
          left: (r.right + scrollX - size - 6) + 'px', top: (r.top + scrollY + (r.height - size) / 2) + 'px' });
      };
      const showIcon = (field) => {
        if (!saved || frameOffset() === null) return;
        if (!icon) {
          icon = document.createElement('div');
          const root = icon.attachShadow({ mode: 'closed' });
          root.innerHTML = '<style>:host{all:initial;position:absolute;z-index:2147483647;cursor:pointer}' +
            'div{width:100%;height:100%;border-radius:5px;background:rgba(128,128,128,.18);display:flex;align-items:center;justify-content:center}' +
            'div:hover{background:rgba(128,128,128,.32)}svg{width:70%;height:70%}</style>' +
            '<div title="ArcLite passwords"><svg viewBox="0 0 24 24" fill="none" stroke="#666" stroke-width="2" stroke-linecap="round">' +
            '<circle cx="8" cy="15" r="4"/><path d="M11 12l9-9M17 6l3 3M15 8l2 2"/></svg></div>';
          icon.addEventListener('mousedown', (e) => { e.preventDefault(); e.stopPropagation(); }, true);
          icon.addEventListener('click', (e) => {
            e.preventDefault(); e.stopPropagation();
            if (!e.isTrusted || !iconFor) return;
            const off = frameOffset(); if (!off) return;
            const r = iconFor.getBoundingClientRect();
            post({ type: 'menu', x: r.left + off.x, y: r.top + off.y, w: r.width, h: r.height });
          }, true);
        }
        if (!icon.isConnected) document.documentElement.appendChild(icon);
        iconFor = field;
        placeIcon();
      };
      document.addEventListener('focusin', (e) => {
        const t = e.target;
        if (isPw(t) || (isUser(t) && (passwords(scopeOf(t)).length || t === usernameStep()))) showIcon(t);
      }, true);
      document.addEventListener('focusout', () => setTimeout(() => {
        if (document.activeElement !== iconFor) hideIcon();
      }, 200), true);
      addEventListener('scroll', placeIcon, true);
      addEventListener('resize', placeIcon);

      // Tell the app when a login form appears (it replies with how many logins it could fill).
      let reported = '';
      const report = async () => {
        const kind = passwords(document).length ? 'password' : (usernameStep() ? 'username' : '');
        if (!kind || kind === reported) return;
        reported = kind;
        const r = await post({ type: 'form', fields: kind });
        saved = (r && r.count) || 0;
        const a = document.activeElement;
        if (saved && (isPw(a) || isUser(a))) showIcon(a);
      };
      let reportTimer = 0;
      const soon = () => { if (!reportTimer) reportTimer = setTimeout(() => { reportTimer = 0; report(); }, 400); };
      new MutationObserver(soon).observe(document, { childList: true, subtree: true });
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', soon); else soon();

      // Called by the app (in this world) after the user picked a login.
      const setValue = (el, v) => {
        el.focus();
        const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
        setter.call(el, v);
        el.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertReplacementText', data: v }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
      };
      window.__arclitePW = {
        fill(username, password) {
          const focused = document.activeElement;
          let pw = isPw(focused) ? focused : null;
          if (!pw && focused && (isUser(focused))) pw = passwords(scopeOf(focused))[0] || null;
          if (!pw) pw = passwords(document)[0] || null;
          let filled = 0;
          if (pw) {
            const u = usernameFor(pw);
            if (u && username && !u.value) { setValue(u, username); filled++; }
            else if (u && username && u.value !== username && u === focused) { setValue(u, username); filled++; }
            setValue(pw, password); filled++;
            pw.blur && iconFor === pw && hideIcon();
          } else {
            const u = usernameStep();
            if (u && username) { setValue(u, username); filled++; }
          }
          return filled;
        },
        hasPasswordField() { return passwords(document).length > 0; },
      };
    })();
    """#

    static let script = WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: world)

    enum Message: Equatable {
        case form(fields: String)
        case username(String)
        case login(username: String, password: String, how: String)
        case menu(CGRect)
    }

    static func parse(_ body: Any) -> Message? {
        guard let d = body as? [String: Any], let t = d["type"] as? String else { return nil }
        func s(_ k: String) -> String? { d[k] as? String }
        func n(_ k: String) -> Double? { (d[k] as? NSNumber)?.doubleValue }
        switch t {
        case "form": return s("fields").map { .form(fields: $0) }
        case "username":
            guard let u = s("username"), !u.isEmpty, u.count < 512 else { return nil }
            return .username(u)
        case "login":
            guard let p = s("password"), !p.isEmpty, p.count < 4096 else { return nil }
            return .login(username: String((s("username") ?? "").prefix(512)), password: p, how: s("how") ?? "submit")
        case "menu":
            guard let x = n("x"), let y = n("y"), let w = n("w"), let h = n("h"),
                  [x, y, w, h].allSatisfy(\.isFinite) else { return nil }
            return .menu(CGRect(x: x, y: y, width: w, height: h))
        default: return nil
        }
    }
}
