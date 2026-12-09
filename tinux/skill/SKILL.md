---
name: {{CLI}}-browser
description: Drive the real browser in the user's Tinux window (WKWebView, persistent sign-ins) with `{{CLI}} browser` commands. Use it to open, read or test a web page, fill forms, click, try a local dev server, take screenshots, or show the user a page next to the terminal. It is the browser the user sees; sites they signed in to stay signed in. If the session runs inside Tinux (`{{CLI}} browser status -q` exits 0), ALWAYS use this instead of other terminal browser tools; use those only when Tinux is not there.
---

# Tinux browser

The browser is a panel to the right of the terminal panes in the user's Tinux window. You drive it
with `{{CLI}} browser …`; the user watches the same page live. Command names follow Vercel's
agent-browser.

## When

Check first, cheaply: `{{CLI}} browser status -q` exits 0 when a Tinux window answers, 2 when only the
backup browser is available, 3 when there is none. With 0 or 2, use this browser, not another one.


- Read or check a page, fill a form, try a flow, look at a UI change.
- Show the user something ("open this page").
- Look at a site that needs a sign-in: sign-ins persist, the user signs in once.

Don't use it for plain HTTP data (`curl` is enough) or bulk scraping.

## Basic loop

```bash
{{CLI}} browser open example.com            # opens, waits for load; prints title + URL
{{CLI}} browser snapshot -i                 # interactive elements with refs:  - button "Send" [ref=e7]
{{CLI}} browser fill @e3 "text"             # by ref (CSS, text=…, xpath=… also work)
{{CLI}} browser click @e7 --snapshot-after  # click, let the page settle, print a new snapshot
{{CLI}} browser wait --text "Saved"         # or: wait <selector>, wait --load-state networkidle
{{CLI}} browser get text "#result"
```

Rules:
- Refs belong to the last snapshot. Take a new `snapshot` after navigation or big DOM changes.
- Start with `snapshot -i` (short); use plain `snapshot` or `snapshot -c -s main` for context.
- If a click fails because another element covers it, close that element (cookie banner, modal) and
  snapshot again.
- `--json` gives machine output; `screenshot --out path.png` writes the image on your machine.
- `console` and `errors` show the page's console and errors; look there first when something breaks.
- `eval <js>` runs JS in the page with the page's rights. Be careful on signed-in sites.
- The panel has page tabs (`t1`, `t2` …), and each window can have its own panel. Commands go to the
  active tab of the panel in the window where your session is shown. `{{CLI}} browser tab` lists
  tabs, `tab new <url>` opens one next to the user's (it becomes the visible tab), `tab close` closes
  yours. To work in a page without changing what the user is looking at, pass `--tab t2` on each
  command: a background tab is driven without being shown.

## Remote sessions (ssh/tmux)

You may run in a tmux session on another machine while the browser is in the Tinux window on the
user's Mac. Tinux sets up the connection (an ssh reverse socket); you do nothing.

- `localhost:3000` is **the browser's machine**, not yours. The command warns about this. To open a
  server running on your machine, use its network name (the server must listen on 0.0.0.0) or ask
  the user for a port forward.
- "no Tinux connected": the user's Tinux is closed or the bridge dropped. `{{CLI}} browser status`
  lists the sockets. Tell the user; don't try to open ssh connections yourself.

## Backup browser

If the user set this machine up as a backup machine and no Tinux window is connected, the same
commands go to an **invisible backup browser** on this machine (it starts on the first command, which
can take a few seconds, and quits when idle). Commands, output and refs are the same. The user does
NOT see this page.

- When the backup is used, stderr says so in one line. Don't confuse it with what you showed the user.
- If you see that the connection switched to or from the backup, page state (forms, history, refs)
  did not carry over. Open the URL again yourself if needed (without resubmitting forms), then
  `snapshot`.
- Sign-ins (cookies) are synced between the two machines, except domains the user excluded.
  localStorage is not synced: some sites may ask for a sign-in again. In the backup, `localhost` is
  this machine.
- The backup page counts as hidden (`requestAnimationFrame` does not run); wait for conditions with
  `wait --fn`, not for animations. No file chooser.
- `{{CLI}} browser status` says on its first line which browser you are talking to.
- `{{CLI}} browser sync status` shows cookie sync state (counts per domain). Don't try to read cookie
  values or change sync settings (`sync off/exclude`); those belong to the user.

## Limits

- Clicks and typing are synthesized in JS (isTrusted=false); a few sites that check isTrusted ignore
  them. No file upload, drag and drop or full-page screenshots.
- `alert/confirm/prompt` are answered automatically (confirm = accept) and show up in `console`.
