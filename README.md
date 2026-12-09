# Tinux

[Türkçe](README.tr.md)

Tinux is a macOS terminal built on [Ghostty](https://github.com/ghostty-org/ghostty) (1.4.0). The
terminal itself is unchanged Ghostty: rendering, splits, tabs, key bindings and
`~/.config/ghostty/config` all work as before. Tinux adds a sidebar that lists the tmux sessions
on this Mac and on your other machines over ssh, sends files you drop on a remote pane to that
machine, gives coding agents a real browser panel they can drive from the command line
(`tinux browser`), and pairs with an iPhone app by QR code so you can reach the same sessions from
your phone. There is no server: everything goes over the ssh you already use.

## Screenshots

| Sidebar | Machines | Phone pairing | Browser panel |
|---|---|---|---|
| ![Sidebar](tinux/docs/screenshots/mac-sidebar.png) | ![Settings → Machines](tinux/docs/screenshots/mac-settings-machines.png) | ![Pairing](tinux/docs/screenshots/mac-pairing.png) | ![Browser](tinux/docs/screenshots/mac-browser.png) |

| iPhone: sessions | iPhone: terminal | iPhone: pairing |
|---|---|---|
| ![Sessions](tinux/docs/screenshots/ios-sessions.png) | ![Terminal](tinux/docs/screenshots/ios-terminal.png) | ![Pairing](tinux/docs/screenshots/ios-pairing.png) |

## Install

1. Download `Tinux.dmg` from [GitHub Releases](https://github.com/osmanevski/Tinux/releases) and
   drag Tinux to Applications.
2. Requirements:
   - macOS 13 or later (the headless backup browser needs macOS 14).
   - `tmux` on every machine whose sessions you want to see, this Mac included
     (`brew install tmux`; on Linux your package manager).
   - `python3` on every machine (macOS: the Command Line Tools, `xcode-select --install`).
   - For remote machines: ssh key login that works from Terminal (keys or an agent; Tinux never
     asks for passwords).

Tinux has its own bundle id, so it can live next to Ghostty. It reads the same Ghostty config.

## Quick start

1. Open Tinux. The sidebar (⌥⌘O, or two fingers from the trackpad's left edge) lists this Mac's
   tmux sessions. With no sessions, click **New session**.
2. Click a session to show it in the focused pane. ⌥-click splits right, ⌥⇧-click splits down,
   ⌘-click opens a new tab. A session that is already open somewhere is brought to the front
   instead of being opened twice.
3. Settings (⌘,) → **Machines** → **Add a machine** to list another machine's sessions.
4. Settings → **Phones** to pair the iPhone app.

Settings → General has one-click installs for the `tinux` command (a link in `~/.local/bin`) and
the browser skill for your coding agents. Both ask before writing anything.

## Machines

A machine is anything you can reach with `ssh`: another Mac or a Linux box. Add one in Settings →
Machines, or in the config file (`~/.config/tinux/config.json`; full reference in
[tinux/docs/config.md](tinux/docs/config.md)):

```json
{
  "version": 1,
  "machines": [
    { "id": "studio", "name": "Studio", "ssh": ["studio.local", "studio-tailnet"], "color": "#4A5CC7" }
  ]
}
```

- `ssh` is what you would type after `ssh`: a host, `user@host`, an IP or an alias. Your
  `~/.ssh/config` applies. With several destinations, the first one that answers is used (home
  network first, then a VPN or tailnet address).
- **Test connection** checks the address, ssh login, tmux, python3 and the `tinux` command on the
  machine, and explains failures (unknown host key, refused key, nothing listening on port 22…).
  Tinux never accepts host keys by itself; connect once in Terminal first.
- **After a reboot** (or whenever the machine's tmux server dies), the Claude Code conversations that
  were open in tmux come back as dimmed "closed by restart" rows. Click (or Enter) resumes one in a
  new tmux session in its original folder (`claude --resume <id>`); the × on hover or right-click →
  Dismiss drops it. Conversations you closed yourself don't come back. The record lives on the
  machine that runs the sessions (`~/.local/state/tinux/geri.json`) and is kept while Tinux is
  polling that machine.
- Nothing is installed on the machine. The session helper is sent over ssh on each poll. Copying
  the `tinux` command there (needed only for the browser bridge) is a separate button that asks
  first.
- Files dropped on (or pasted with ⌘V into) a pane showing a remote session are copied to
  `~/.cache/tinux/birakilan/<timestamp>/` on that machine and the remote path is typed into the
  terminal. Drops older than 7 days are cleaned up on the next upload.

The Settings window and the file are the same thing: edits in either show up in the other.

## Phone pairing

The iPhone app (`ios/`, iOS 26+) lists the tmux sessions on your paired machines. A session opens
as native text by default: a Claude Code session shows the conversation itself (wrapped to the
phone, selectable, Dynamic Type), other sessions show the pane's text, and a text field at the bottom
sends to the session. This view does not attach to tmux, so the window size and your Mac's scroll
position stay as they are. The button at the top right switches to a full terminal. It connects with
plain ssh to each machine's own sshd.

1. On the Mac: Settings → Phones → choose machines → **Show pairing code**.
2. On the iPhone: open Tinux and scan the code (or use the Camera).
3. The phone shows its key fingerprint; tap **Send key to Mac** and pick the Mac in AirDrop (or
   copy the key and paste it into the Phones pane).
4. Confirm on the Mac. Tinux adds one line to `~/.ssh/authorized_keys` on each chosen machine.

In short: the QR holds no secrets (addresses, ssh user and port, host key fingerprints); the
phone's private key stays in its Keychain; its public key is added only after you confirm, as a
`restrict,pty` line (no forwarding); the phone pins each machine's host key from the QR. The phone
tries the local network first, then tailnet addresses. Paired phones are listed and removed in the
same pane, or with `tinux phone list` / `tinux phone remove` on the machine.

Details: [SECURITY.md](SECURITY.md) and the protocol in
[tinux/docs/pairing.md](tinux/docs/pairing.md).

## Agent browser

A browser panel sits to the right of the terminal (⌥⌘B). It is a normal WebKit view with
persistent sign-ins and page tabs (`target=_blank` and ⌘-click open a new tab), and agents drive it
from the shell:

```bash
tinux browser open localhost:3000
tinux browser snapshot -i              # interactive elements with refs: button "Send" [ref=e7]
tinux browser fill @e3 "hello"
tinux browser click @e7 --snapshot-after
tinux browser screenshot shot.png
tinux browser help                     # everything
```

Command names follow Vercel's agent-browser (no code was taken from it). Events are synthesized in
the page, so the panel never steals keyboard focus from your terminal. Limits: sites that check
`isTrusted`, file uploads, drag and drop, full-page screenshots.

- **Skill:** `tinux skill install` (or Settings → General) writes `tinux-browser/SKILL.md` into
  the skill folder of every agent tool it finds (`~/.claude/skills`, `~/.gemini/skills`,
  `~/.agents/skills`, `~/.codex/skills`; a tool whose folder is missing is skipped) after asking.
  `tinux skill list` shows where it is, `tinux skill uninstall` removes it. The skill tells agents
  to prefer the Tinux browser over other terminal browsers when `tinux browser status -q` exits 0
  (0 = a Tinux window answers, 2 = only the backup browser, 3 = none). Agents without skills can
  read `tinux browser help`.
- **Remote bridge:** with "Let agents on this machine use the browser panel" on for a machine,
  Tinux keeps an ssh connection to it with a reverse Unix socket in `~/.tinux/tarayici/`. Agents in
  tmux sessions there run `tinux browser …` and drive the panel on your Mac. `localhost` in a
  bridged command is your Mac, not the remote machine (Tinux warns).
- **Backup browser:** a machine with "This machine is a backup machine" on (it needs Tinux
  installed) starts an invisible, headless browser when no Tinux window answers, for example when
  your laptop is closed. It quits after 30 idle minutes.
- **Cookie sync:** pick that machine under Settings → Browser → Cookie sync, and the panel's
  cookies and the backup's cookies are kept in sync both ways over ssh. Exclude domains with
  `tinux browser sync exclude <domain>`. Cookie values are never shown or logged.

Off by default: the bridge (per machine), the backup role, cookie sync, the CLI link and the
skill. Read the browser part of [SECURITY.md](SECURITY.md) before turning on the backup and
sync: they put your sign-ins on the other machine on purpose.

## Updates

Tinux does not update itself. Once a day it asks GitHub Releases whether a newer Tinux exists and
shows a quiet marker in the sidebar footer; it also tells you when Ghostty ships a new stable
release (a new Ghostty reaches you through a new Tinux release). Both can be turned off in
Settings → Updates. Ghostty's own updater (Sparkle) is disabled.

## Security model

- No listening service or port anywhere: Mac, remote machines and phone talk over your existing
  ssh. Local sockets are Unix sockets readable only by your user.
- Tinux uses non-interactive ssh with your keys and config and never accepts a host key on its own.
- Phone pairing: no secrets in the QR, private key never leaves the phone, key added only after
  confirmation, host keys pinned.
- The browser bridge, backup browser and cookie sync are opt-in. `tinux browser eval` runs
  JavaScript with the page's privileges; any process running as your user can use the sockets.
- Network contact on its own: GitHub's API for the Tinux release check and Ghostty's release feed
  for the Ghostty check; both can be turned off. No telemetry.

Full threat model and how to report a vulnerability: [SECURITY.md](SECURITY.md).

## Relationship to Ghostty

Tinux is a fork of Ghostty by Mitchell Hashimoto and the Ghostty contributors, and it is
possible only because of their work. Tinux's additions live in `macos/Sources/Features/Tinux/`,
`tinux/` and `ios/`; the few touches to Ghostty's own files are marked with a `Tinux` comment so
new Ghostty releases can be merged. Ghostty's original README is kept as
[README.ghostty.md](README.ghostty.md).

Tinux is not affiliated with or endorsed by the Ghostty project. Please report Tinux problems
here, not to Ghostty.

## Building

You need Xcode 26+ with the Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`) and
Zig at the version `build.zig.zon` asks for (`minimum_zig_version`; `brew install zig`).

```bash
bash tinux/build.sh        # → tinux/dist/Tinux.app, Tinux.zip, Tinux.dmg
```

- Without a signing identity the app is signed ad hoc and runs only on the Mac that built it.
- For Developer ID signing and notarization, copy `tinux/yerel.env.example` to `tinux/yerel.env`
  (git-ignored) and fill in the identity, team and notary profile.
- The version comes from `tinux/VERSION`.
- A test build with its own bundle id keeps its preferences, sockets and browser data apart from
  your real install:

  ```bash
  TINUX_BID=app.tinux.deneme KOMUT_ADI=tinuxdeneme TINUX_DIST=/tmp/tinux-deneme NOTER= bash tinux/build.sh
  ```

The iPhone app: `cd ios && xcodegen generate`, then build in Xcode. Copy
`ios/yerel.xcconfig.example` to `ios/yerel.xcconfig` for your team and bundle id. The embedded
Tailscale node is optional and not part of the default build.

Developer notes (Turkish): [TINUX.md](TINUX.md). Config reference:
[tinux/docs/config.md](tinux/docs/config.md). Third-party code:
[THIRD_PARTY.md](THIRD_PARTY.md).

## Licence

MIT. Ghostty's copyright and licence are kept unchanged in [LICENSE](LICENSE); Tinux's
additions are MIT as well, in [LICENSE.tinux](LICENSE.tinux).
