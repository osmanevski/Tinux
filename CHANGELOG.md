# Changelog

## 0.1.0 — 2026-12-09

First general release: Tinux goes from one person's setup to something anyone can install.

- **Chat history in the sidebar:** a Sessions / History switch under the search field. History
  lists every Claude Code conversation on each machine like a chat app (Today, Yesterday, This
  week, Older; newest first), whether or not a tmux session holds it. Open ones carry their
  session's state and jump to their pane; closed ones resume with `claude --resume` in a new tmux
  session in their folder. Works for remote machines too (read there over ssh). Transcripts are
  read only at the head and tail and cached, so large ones cost nothing on each refresh.

- **Machines from a config file.** Remote machines are no longer built in: they come from
  `~/.config/tinux/config.json` (`thisMac`, `machines[]`, `browser`, `appearance`, `updates`;
  [tinux/docs/config.md](tinux/docs/config.md), [schema](tinux/config.schema.json)). Several ssh
  destinations per machine, first one that answers wins; `~/.ssh/config` applies.
- **Settings window** (⌘,): General, Machines (with Test connection), Phones, Browser, Appearance,
  Updates. It writes the same config file. Ghostty's config stays one click away.
- **First run:** the sidebar explains a missing tmux (with a Homebrew install button) and offers
  "Add a machine" and "Pair a phone".
- **QR phone pairing:** the Mac shows a QR (no secrets), the phone returns its public key by
  AirDrop or paste, the Mac adds it after confirmation as a `restrict,pty` line, the phone pins host
  keys from the QR. Protocol: [tinux/docs/pairing.md](tinux/docs/pairing.md).
- **iPhone app, multiple machines:** any number of paired machines, one list across all of them,
  local network first then tailnet; the embedded Tailscale node is optional and off.
- **English and Turkish:** English base text with Turkish translation (CLI follows the locale,
  `TINUX_LANG` overrides).
- **Update notices:** a quiet marker for new Tinux releases (GitHub Releases) next to the existing
  Ghostty release marker. Notify only; nothing is downloaded.
- **Generic agent integration:** `tinux skill install` / Settings → General installs the browser
  skill into every agent tool found (Claude Code, Gemini CLI, shared ~/.agents, Codex) after
  confirmation; `skill list` / `skill uninstall`; `browser status -q` exit codes tell an agent it
  runs inside Tinux; other agents read `tinux browser help`. The CLI can be
  copied to a remote machine from Settings → Machines.
- **Remote pane recognition for file paste/drop:** a pane is recognized as remote also when ssh
  runs as a child of a wrapper script, inside a local tmux session, or under an ssh alias / IP that
  differs from the configured destination (ssh -G names and the ssh socket's peer address). A pane
  that runs ssh to an unrecognized machine no longer gets the local file path silently: a notice
  says the file was not sent. Every miss is logged with its reason. Paste from the Edit menu or
  the context menu takes the same path as ⌘V (Caps Lock no longer bypasses it); the pane is
  recognized in the background, so ⌘V never blocks the UI. Small single files are copied the
  moment they are pasted, so a vanishing source (screenshot thumbnail) still arrives.
- **Browser tabs:** the browser panel has page tabs (a small strip with +, ×, middle-click to
  close). `target=_blank`, `window.open` and ⌘-click open new tabs in the same panel; all tabs share
  the sign-ins and cookie sync. `tinux browser tab list|new|<id>|close` work on these tabs; other
  commands go to the active tab unless `--tab t2` names one.
- **Signing from a local file:** identity, team and notary profile come from the environment or a
  git-ignored `tinux/yerel.env`; without an identity the build is signed ad hoc. Default bundle id
  `app.tinux.Tinux`; output includes a DMG; version from `tinux/VERSION`.
