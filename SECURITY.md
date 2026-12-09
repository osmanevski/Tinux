# Security

This document describes what Tinux trusts, what it protects, and what it deliberately does not.
It covers Tinux's additions; the terminal itself is Ghostty (see Ghostty's own security policy).

## Reporting a vulnerability

Please use GitHub's private vulnerability reporting on this repository:
[Report a vulnerability](https://github.com/osmanevski/Tinux/security/advisories/new)
(Security → Advisories → "Report a vulnerability"). Do not open a public issue for security
problems. Include the Tinux version (`tinux version`), macOS/iOS version and steps to reproduce.

## Design principles

- **No listening service or port, anywhere.** Tinux opens no TCP listener on the Mac, on remote
  machines or on the phone. Every connection between machines is an ssh connection to an sshd you
  already run, made with your own keys and `~/.ssh/config`.
- **Your user is the boundary.** Local control sockets are Unix sockets in `~/.tinux/` (folders
  0700, sockets 0600) and the app checks the connecting process's uid (`getpeereid`). Any process
  running as your user can use them; nothing else can.
- **Nothing is installed or authorized without a confirmation.** Copying the `tinux` command to a
  machine, installing the agent skill, and adding a phone's key all ask first and say exactly what
  will be written where.
- **Host keys are never accepted silently.** The Mac app uses non-interactive ssh
  (`BatchMode=yes`) and leaves host key checking to your ssh config; an unknown or changed host key
  is reported, not accepted. The iPhone app pins host keys (below).
- **No telemetry.**

## Remote machines

- The sidebar runs a small Python helper on each machine by piping it to `python3 -` over ssh. The
  only thing it writes there is the restart record, `~/.local/state/tinux/geri.json` (mode 600): the
  session ids, working directories, tmux session names and titles of the Claude Code conversations
  open in tmux, so they can be resumed after a reboot. No conversation content; delete the file to
  forget it.
- Files dropped on a remote pane are copied over the same ssh path to
  `~/.cache/tinux/birakilan/<timestamp>/` on that machine (unpacked into a hidden `.part` folder
  first, renamed when complete); drops older than 7 days are deleted on the next upload. Logs record counts and sizes, not file names.
- Settings → Machines → "Test connection" only runs read-only checks (ssh login, `tmux`, `python3`,
  `tinux` version).

## Phone pairing

Protocol: [tinux/docs/pairing.md](tinux/docs/pairing.md).

- **The QR holds no secrets.** It contains the machines' addresses, ssh user, port, colour and the
  SHA256 fingerprints of their sshd host keys, plus a random 8-character pairing session id that
  only matches the phone's reply to the open pairing sheet and grants nothing. Anyone who sees the
  QR learns where your machines are, not how to log in.
- **The phone's private key never leaves the device.** The iPhone app generates an Ed25519 key on
  first launch and keeps it in the Keychain as `WhenUnlockedThisDeviceOnly`: not in iCloud
  Keychain, not in backups, never logged or exported. Only the public key is shown.
- **The public key comes back through you.** The phone sends a small `.tinuxkey` file (AirDrop is
  the intended path), or you copy the key line and paste it into Settings → Phones. The Mac shows
  the phone's name, the key fingerprint (the same string the phone shows, so you can compare) and
  the machines, and writes nothing until you confirm. A key file that does not belong to the open
  pairing sheet gets a stronger warning and uses the machine list chosen on the Mac.
- **What gets written.** On each confirmed machine, one line is appended to
  `~/.ssh/authorized_keys`:

      restrict,pty ssh-ed25519 AAAA… tinux-telefon <name> <date>

  `restrict` turns off port, agent and X11 forwarding; `pty` allows a terminal. Tinux only ever
  touches lines marked `tinux-telefon`; the rest of the file is kept byte for byte, rewritten
  atomically with its mode preserved.
- **What a paired phone can do.** It logs in as your user and gets a shell (that is the point:
  it attaches to your tmux sessions). `restrict` limits forwarding, not commands. Treat a paired
  phone like any device that holds an ssh key to your account. If a phone is lost, remove its key:
  Settings → Phones → Remove, or `tinux phone list` and `tinux phone remove <name|fingerprint|n>`
  on the machine.
- **Host keys are pinned per machine.** The phone accepts a machine's host key on first connect
  only if its fingerprint is one of those in the QR, then pins the full key. The pin belongs to the
  machine, not to an address, so the LAN and tailnet paths are checked against the same key. A
  changed host key that is not in the QR list is refused with no override; remove the machine and
  pair again.
- **Network path.** The phone tries local network addresses first, then tailnet addresses. If the
  Tailscale app is running on the phone, tailnet traffic uses it. An embedded Tailscale node is
  optional, off by default, and not part of the default build; when built in and turned on, it
  joins your tailnet through Tailscale's own service with a key you provide, and the auth key is
  removed from the Keychain once the node has joined.
- When the app goes to the background it closes its connections on purpose; tmux sessions keep
  running.

## Agent browser

### The panel and the CLI

- `tinux browser` talks to Tinux over the Unix sockets in `~/.tinux/tarayici/`. Commands drive the
  browser only: there is no command that reads or writes files or runs shell commands. Screenshots
  are returned as bytes and written by the CLI on the caller's side.
- **`eval` is a deliberate capability.** It runs JavaScript in the open page with that page's
  origin, so it acts with your signed-in sessions there. Every process that can open the socket
  (your user) can do this.
- The panel never takes keyboard focus because of an agent; agent input is synthesized inside the
  page (`isTrusted=false`).
- The snapshot/ref library runs in a separate JavaScript world the page cannot see. The console and
  error counters run in the page's world and a page can tamper with them.

### Remote bridge (opt-in per machine)

- Off by default. Turned on per machine ("Let agents on this machine use the browser panel").
- While Tinux runs and the machine is reachable, Tinux keeps one ssh connection to it with a reverse
  Unix socket forward (`ssh -R`) into `~/.tinux/tarayici/` on that machine. The folder is made 0700
  first; the socket is created by the remote sshd with its `StreamLocalBindMask` (default 0177,
  giving 0600). When Tinux quits or crashes, the remote side removes the socket and the connection
  ends.
- Meaning: **any process running as your user on that machine can drive the browser panel on your
  Mac**, including `eval` on whatever page is open there. Turn it on only for machines where you
  are comfortable with that.
- If the remote sshd has `AllowStreamLocalForwarding no` (or `AllowTcpForwarding no`), the bridge
  cannot be set up.

### Backup browser and cookie sync (opt-in)

- Off by default. A machine becomes a backup machine only when you turn on "This machine is a
  backup machine" there; sync starts only when you pick that machine under Settings → Browser.
- The backup is the same Tinux binary started headless on demand by the CLI. It has no window and
  no Dock icon, listens only on `~/.tinux/tarayici/yedek.sock`, and quits after 30 idle minutes
  (configurable) unless a sync connection is open.
- Sync runs over an ssh connection that Tinux on your Mac opens to the backup machine; the remote
  command is Tinux's own relay (`--tinux-esitle`). No cloud service, no open port. The Mac side
  accepts cookies only from the output of its own ssh process; the backup accepts sync requests
  only from a peer process that is the Tinux binary itself.
- Only cookies are synced (not localStorage or IndexedDB). Values never appear in CLI output, logs,
  preferences or error messages; `tinux browser sync status` shows domains and counts. The sync
  record (`~/.tinux/esitle-*.json`, 0600) holds cookie keys, timestamps and a truncated salted hash
  of each value, never the value.
- **What this means, plainly:** with sync on, your browser sign-ins (session cookies) also live on
  the backup machine, in Tinux's WebKit data store there. Agents on that machine can use those
  sign-ins through the backup browser, `eval` included. Any process running as your user on the
  backup machine could also read that WebKit store directly or run the relay itself; this design
  does not protect against that. Only enable it for a machine you trust as much as your Mac.
- Keep sensitive domains out with `tinux browser sync exclude <domain>` (subdomains included) or
  the list in Settings → Browser. Copies synced before you excluded a domain stay on the other side
  until they expire or you sign out there. `tinux browser sync off` turns sync off on both ends.

## Network contact made by Tinux itself

- **Tinux release check:** `https://api.github.com/repos/osmanevski/Tinux/releases/latest`, at most
  once a day. No authentication, no cookies, User-Agent `Tinux`, nothing about you. It only shows a
  notice; Tinux never downloads or installs anything. Off: Settings → Updates
  (`updates.tinux: false`).
- **Ghostty release check:** `https://release.files.ghostty.org/appcast.xml`, Ghostty's public
  stable feed, at most once a day, same rules. Off: `updates.ghostty: false`.
- Ghostty's own updater (Sparkle) is disabled; its update components are removed from the bundle.
- Everything else is traffic you or your agents start: ssh to your machines, pages opened in the
  browser panel (text typed in the address bar that is not a URL is searched on DuckDuckGo).
