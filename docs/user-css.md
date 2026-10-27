# User CSS

ArcLite injects your own CSS into pages.

```
user-css = user.css                      # every page
site-css = example.com, css/example.css  # one site and its subdomains (repeatable)
```

## Paths

- `~` expands to your home folder.
- Relative paths are relative to the config folder (`~/.config/arclite`, or the folder of `--config`).

## Which sites match

- Case-insensitive. A domain matches itself and every subdomain: `example.com` matches
  `example.com`, `www.example.com` and `a.b.example.com`, but not `notexample.com`.
- A leading `www.` in the configured domain is ignored, so `www.example.com` behaves like `example.com`.
- A scheme, port, path, leading `*.` or `.`, and a trailing `.` are ignored too.
- Order: the `user-css` file first, then each matching `site-css` in config order.

## How it is injected

- A `WKUserScript` at document start in every frame, in a private content world
  (`arclite-user-css`). Page scripts cannot see or replace it. The DOM is shared, so the
  `<style id="arclite-user-css">` element applies normally.
- The CSS text is embedded as an escaped JS string literal. Quotes, backslashes, control characters
  (including NUL), U+2028/U+2029 and `<`/`>` are escaped, so any file content is safe.

## Live updates

- The folders of your CSS files are watched with FSEvents. Saving (in place or by replacing the
  file, as most editors do) updates every open tab without a reload.
- `user-css-watch-latency` (default `0.1s`) sets how long to wait after a change.
- A CSS file whose folder does not exist yet cannot be watched. It is polled every
  `user-css-poll-interval` (default `2s`, `0` disables) until the folder appears.
- Live updates re-run in each tab's main frame. Subframes get the new CSS on their next load.
- Removing the CSS (or the keys) removes the style element live.

## Missing files

An unreadable file contributes nothing. ArcLite logs `user-css: cannot read <path>` and shows one
notice per file. It is reported again only after it was readable in between.

Code: `Sources/ArcLite/Browser/UserCSS.swift`. Tests: `Tests/ArcLiteTests/UserCSSTests.swift`.
