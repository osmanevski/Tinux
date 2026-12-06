# Phone pairing protocol (v1)

Frozen contract between the Mac app (Settings → Phones, `tinux phone`) and the iPhone app.
Goals: no new listening service or port on any machine, no passwords, the phone's private key
never leaves the phone, the phone pins each machine's host key from the QR (no trust-on-first-use
prompt for QR-added machines).

## 1. Mac → phone: the pairing QR

The Mac shows a QR code whose text is a URL:

    tinux://pair?d=<base64url(JSON), no padding>

The `tinux` URL scheme is registered by the iPhone app, so the system Camera can open it; the
app also has its own scanner and a "paste link" field. JSON (UTF-8, compact):

```json
{
  "v": 1,
  "s": "K7Q2M9XD",
  "from": "Studio",
  "m": [
    {
      "id": "studio",
      "n": "Studio",
      "u": "alice",
      "p": 22,
      "a": ["studio.local", "192.168.1.20", "100.101.102.103", "studio.tail1234.ts.net"],
      "k": ["SHA256:Vb3b…", "SHA256:9xQ…"],
      "c": "#4A5CC7"
    }
  ]
}
```

| field | meaning |
|---|---|
| `v` | protocol version (1) |
| `s` | pairing session id: 8 chars of Crockford base32, random, made when the QR is shown. Not a secret and grants nothing; it only lets the Mac match the phone's key file to the pairing sheet that is open. |
| `from` | display name of the Mac showing the QR |
| `m[]` | machines the user chose to pair (1..n) |
| `m.id` | stable machine id (Tinux config id) |
| `m.n` | display name |
| `m.u` | ssh user name |
| `m.p` | ssh port |
| `m.a` | address candidates, most local first: Bonjour `.local` name, private LAN IPs, Tailscale IPs (100.64.0.0/10) and MagicDNS names (`*.ts.net`). The phone races/tries them; tailnet addresses may go through the app's optional embedded Tailscale. |
| `m.k` | SHA256 fingerprints (OpenSSH format, `SHA256:` + unpadded base64) of the machine's host public keys. The phone accepts a host key on first connect only if its fingerprint is in this list, then pins the full key for that machine. |
| `m.c` | optional colour, `#RRGGBB` |

The QR contains no private keys, no passwords and no tokens.

## 2. Phone → Mac: the key file

After scanning, the phone shows its own public key fingerprint and a "Send to Mac" button (share
sheet; AirDrop is the intended path). The file is `<device name>.tinuxkey`, UTF-8 JSON:

```json
{
  "v": 1,
  "type": "tinux-phone-key",
  "s": "K7Q2M9XD",
  "name": "Alice's iPhone",
  "key": "ssh-ed25519 AAAAC3Nza… tinux-ios@Alice's iPhone",
  "machines": ["studio"]
}
```

Uniform type: `app.tinux.phone-key` (conforms to `public.json`), extension `tinuxkey`. The Mac
app opens it, shows the phone name, key fingerprint (same string the phone shows) and the
machines, and asks for confirmation. A file whose `s` does not match an open pairing sheet is
still accepted, but only after a stronger warning and with the machine list chosen on the Mac.

Fallbacks: the phone also offers "Copy key" (plain `ssh-ed25519 …` line); the Mac's Phones pane
has a field that accepts either the key line or the key file JSON; and on any machine
`tinux phone add '<key line>' [--name <name>]` works.

## 3. Authorizing the key on each machine

For every confirmed machine, Tinux appends one line to that machine's `~/.ssh/authorized_keys`
(locally, or over the existing ssh connection for remote machines; the user is told that a line
will be added on each listed machine before anything is written):

    restrict,pty <type> <base64> tinux-telefon <name> <YYYY-MM-DD>

`restrict,pty`: no port/agent/X11 forwarding, a terminal is allowed. Only lines whose comment
starts with `tinux-telefon` are ever touched; the rest of the file is kept byte for byte, the file
is rewritten atomically and keeps its mode. The comment marker stays `tinux-telefon` for
compatibility with keys paired before v1.

`tinux phone list --json` prints `[{"n": 1, "name": …, "date": …, "fingerprint": …, "type": …}]`;
`tinux phone remove <name|fingerprint|n>` deletes one line.

## 4. Phone side

- One record per machine: id, name, user, port, address candidates, colour, pinned host key
  (full key after first successful connect; until then the fingerprint list from the QR).
  Several machines may come from one or several QRs; re-scanning a machine with the same `id`
  and an overlapping fingerprint updates its addresses.
- A changed host key whose fingerprint is not in the QR list is refused (no override prompt; the
  user removes the machine and pairs again).
- Session list: the same `oturum` helper as the Mac (`tinux/oturum`, sent once over ssh to
  `~/.cache/tinux/ios/oturum-<hash>`).
