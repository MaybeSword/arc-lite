# Remote control (Claude Code, Codex, scripts)

ArcLite can be driven the way Playwright drives its own browsers: open pages, read them, click,
type, run JavaScript and take screenshots, in your real tabs. It is **off by default**.

## Turn it on

```
remote-control = true
# remote-control-port = 9555
```

While it's on, ArcLite writes `remote-control.json` (port and a random token, readable only by
you) next to your config. The token changes every launch, and the file is deleted when ArcLite quits
or remote control is turned off.

## Connect an agent

ArcLite has a built-in MCP server. Agents start it themselves:

```sh
claude mcp add --scope user arclite -- /Applications/ArcLite.app/Contents/MacOS/ArcLite --mcp
codex mcp add arclite -- /Applications/ArcLite.app/Contents/MacOS/ArcLite --mcp
```

Tools: `arclite_tabs`, `arclite_spaces`, `arclite_open`, `arclite_navigate`, `arclite_back`,
`arclite_forward`, `arclite_reload`, `arclite_select`, `arclite_close`, `arclite_snapshot`,
`arclite_frames`, `arclite_text`, `arclite_click`, `arclite_fill`, `arclite_type`, `arclite_hover`,
`arclite_press`, `arclite_dialog`, `arclite_upload`, `arclite_wait`, `arclite_eval`, `arclite_screenshot`.

`arclite_snapshot` numbers the page's links, buttons and fields, including inside embedded frames
(refs like `f1:3`); click or fill them by that `ref`.

- **Real input.** Clicks and typing are sent as real mouse and keyboard events to the page, so
  sites treat them as you (`event.isTrusted` is true). Pass `real: false` for simulated page events
  when an element is covered or off screen. Command shortcuts are refused, except Command-A.
- **Hover** sends the move and the page's hover events: menus opened by script work, menus that
  rely only on CSS `:hover` don't (WebKit ignores mouse moves that aren't from the real pointer).
- **Dialogs.** If an action opens an alert, confirm, prompt or "leave this page?", the result says
  so; answer it with `arclite_dialog` (accept or dismiss, with text for a prompt).
- **Uploads** come only from `remote-control-upload-folder` (default `~/Downloads/ArcLite Uploads`).

## Without MCP

```sh
f=~/.config/arclite/remote-control.json
curl -s -X POST "http://127.0.0.1:$(jq .port $f)/rpc" \
  -H "Authorization: Bearer $(jq -r .token $f)" \
  -d '{"method":"open","params":{"url":"example.com"}}'
```

Methods are the tool names without `arclite_`.

## Limits you set

```
remote-control-space = school          # Spaces agents may use; none listed = all
remote-control-space = job search summer 2026
remote-control-block = mybank.com      # sites agents can never open, read or act on
remote-control-upload-folder = ~/Downloads/ArcLite Uploads
```

Blocked sites are refused when opened, hidden in tab lists, skipped in frames, and a click or script
that would take a driven tab to one is stopped.

While an agent works, the window gets an orange outline and a notice. **View ▸ Stop Remote Control**
turns it off at once.

## Safety

- It listens on 127.0.0.1 only, and needs the token.
- Requests with an `Origin` header (from any web page) or a `Host` other than 127.0.0.1/localhost are
  refused, so websites can't reach it, even through DNS rebinding.
- It opens only http, https and about: pages, never local files. Uploads only from the upload
  folder; links (symlinks) pointing out of it are refused.
- `arclite_snapshot` never returns what's typed in password or card fields, and `arclite_eval` is
  refused on pages that have such fields.
- **Anything that can read the token can act as you on every site you're signed in to**, including
  any program running as your user. Turn it off when you don't need it.
- Clicks and key presses are synthetic page events. Most sites accept them; a few that check for
  real input don't.
- Pages driven while unloaded are brought to the front so they load.
