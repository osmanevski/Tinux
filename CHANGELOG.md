# Changelog

## 0.1.0 — unreleased

First general release: Tinux goes from one person's setup to something anyone can install.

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
- **Signing from a local file:** identity, team and notary profile come from the environment or a
  git-ignored `tinux/yerel.env`; without an identity the build is signed ad hoc. Default bundle id
  `app.tinux.Tinux`; output includes a DMG; version from `tinux/VERSION`.
