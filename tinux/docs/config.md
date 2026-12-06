# Tinux config file

Tinux keeps its own settings in one JSON file. Ghostty's terminal settings (fonts, colours, key
bindings) stay in Ghostty's config (`~/.config/ghostty/config`); this file is only about what Tinux
adds. JSON Schema: [../config.schema.json](../config.schema.json).

## Location

The first that applies:

1. `$TINUX_CONFIG_DIR/config.json`
2. `$XDG_CONFIG_HOME/tinux/config.json`
3. `~/.config/tinux/config.json`

The app and the `tinux` CLI use the same rule. No file means defaults: only this Mac, no remote
machines.

## Reading and writing

- The app reads the file at launch and notices changes within a couple of seconds (it polls the
  modification time). You can edit it by hand while Tinux runs.
- If the file cannot be parsed, Tinux keeps the last good settings and shows the error in Settings.
- The Settings window writes the same file (atomically, mode 0600, folder 0700), pretty-printed
  with sorted keys. **Unknown keys are not preserved** when Settings saves: keep notes and extra
  fields somewhere else.
- All keys are optional. An omitted key means its default; Settings also leaves defaults out.

## Top level

| Key | Type | Default | Meaning |
|---|---|---|---|
| `version` | integer | `1` | File format version. |
| `thisMac` | object | — | How this Mac appears in the sidebar. |
| `machines` | array of objects | `[]` | Remote machines whose tmux sessions are listed. |
| `browser` | object | — | Backup browser and cookie sync. |
| `appearance` | object | — | Sidebar colours and the trackpad gesture. |
| `updates` | object | — | Release notices. |

## `thisMac`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `id` | string | `name`, else the computer's short host name | Stable id of this Mac (socket names, remembered state). A machine in `machines` with the same id is ignored. |
| `name` | string | `id`, else the short host name | Display name. |
| `color` | string `#RRGGBB` | a colour derived from the id | Machine colour in the sidebar. |
| `icon` | string | `laptopcomputer` | SF Symbol name. |
| `rowTint` | string `#RRGGBB` | none | Background tint for this Mac's session rows. |
| `newSessionDir` | string | home folder | Folder where new tmux sessions start. |
| `order` | integer | `0` | Sort position among machines (lower first). |

## `machines[]`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `id` | string | `name` | Stable id: used for remembered sidebar state, browser socket names, `browser.syncWith` and pairing. Settings derives it from the name when you add a machine; avoid changing it later. |
| `name` | string | `id`, else the first `ssh` entry | Display name. |
| `ssh` | string or array of strings | `[]` | ssh destinations, tried in order: an alias from `~/.ssh/config`, `user@host`, a host name or an IP. With several, each but the last is probed (TCP connect to the resolved host and port, about 1 s) and the first that answers is used; the last is the fallback. `~/.ssh/config` applies to all of them. |
| `sshOptions` | array of strings | `[]` | Extra ssh arguments, e.g. `["-i", "~/.ssh/id_ed25519", "-o", "IdentitiesOnly=yes"]`. A leading `~/` is expanded. |
| `connectCommand` | string | `ssh -t` | Local command used instead of `ssh -t` for interactive panes. `{host}` is replaced by the chosen destination, `{cmd}` by the remote command (both single-quoted); without `{cmd}` the remote command is appended. |
| `color` | string `#RRGGBB` | a colour derived from the id | Machine colour. |
| `icon` | string | `desktopcomputer` | SF Symbol name. |
| `rowTint` | string `#RRGGBB` | none | Background tint for this machine's session rows. |
| `newSessionDir` | string | home folder | Folder where new tmux sessions start on that machine. |
| `browserBridge` | boolean | `false` | Let agents on that machine drive this Mac's browser panel through an ssh reverse Unix socket (see [SECURITY.md](../../SECURITY.md)). |
| `order` | integer | 1, 2, … in file order | Sort position (lower first). |
| `enabled` | boolean | `true` | `false` hides the machine without deleting it. |

## `browser`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `syncWith` | string (machine id) | none (no sync) | The machine that runs the headless backup browser. This Mac's browser panel keeps its cookies in sync with it over ssh. That machine needs Tinux installed and `browser.backup: true` in its own config. |
| `backup` | boolean | `false` | This machine is a backup machine: when no Tinux window answers, `tinux browser` here starts the headless backup browser. (`TINUX_YEDEK=1` / `0` overrides it for the CLI.) |
| `remoteApp` | string (path) | `/Applications/Tinux.app`, then `~/Applications/Tinux.app` | Path of Tinux.app on the `syncWith` machine. |
| `backupIdleMinutes` | number | `30` | The headless backup quits after this many minutes without requests (it stays up while a sync connection is open). |

Two cookie-sync settings are deliberately **not** in this file: the sync on/off switch and the
list of excluded domains. Both ends of the sync negotiate them with timestamps (the newer change
wins), so they live in each app's preferences. Change them with `tinux browser sync on|off`,
`tinux browser sync exclude|include <domain>`, or Settings → Browser.

## `appearance`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `sidebar` | string `#RRGGBB` | `#080B21` | Sidebar background. Its transparency follows Ghostty's `background-opacity`. |
| `selection` | string `#RRGGBB` | `#273D4C` | Selected row. |
| `waiting` | string `#RRGGBB` | `#E8A04A` | "Waiting for you" state. |
| `busy` | string `#RRGGBB` | `#67B5ED` | "Working" state. |
| `gesture` | object | — | Trackpad gesture thresholds (below). |

### `appearance.gesture`

Two fingers from the trackpad's left edge to the right open the sidebar; two fingers to the left
close it. All values are fractions of the trackpad width unless noted.

| Key | Type | Default | Meaning |
|---|---|---|---|
| `edge` | number | `0.08` | Opening: the leftmost finger must start left of this. |
| `closeEdge` | number | `1.0` | Closing: fingers must start left of this (1.0 = anywhere). |
| `decision` | number | `0.015` | Travel needed before deciding horizontal vs. vertical. |
| `horizontality` | number (ratio) | `1.1` | Horizontal travel must be at least this multiple of vertical travel. |
| `fullTravel` | number | `0.20` | Horizontal travel that opens the sidebar fully. |
| `fling` | number (width/second) | `0.9` | On release, above this speed the flick direction wins; below it, the halfway line decides. |

## `updates`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `tinux` | boolean | `true` | Check GitHub Releases for a new Tinux version (at most daily; notice only). |
| `ghostty` | boolean | `true` | Check Ghostty's stable release feed for a new upstream version (at most daily; notice only). |

## Example: a laptop with one remote workstation and browser sync

On the laptop:

```json
{
  "version": 1,
  "thisMac": { "id": "laptop", "name": "Laptop" },
  "machines": [
    {
      "id": "studio",
      "name": "Studio",
      "ssh": ["studio.local", "studio.tail1234.ts.net"],
      "sshOptions": ["-i", "~/.ssh/id_ed25519", "-o", "IdentitiesOnly=yes"],
      "color": "#4A5CC7",
      "newSessionDir": "~/code",
      "browserBridge": true
    }
  ],
  "browser": { "syncWith": "studio" },
  "updates": { "ghostty": false }
}
```

On the workstation (`studio`), which also runs Tinux and serves as the backup browser:

```json
{
  "version": 1,
  "thisMac": { "id": "studio", "name": "Studio" },
  "browser": { "backup": true, "backupIdleMinutes": 60 }
}
```

Agents in tmux sessions on `studio` then drive the laptop's browser panel while the laptop is open,
and fall back to the headless backup on `studio` (with the synced sign-ins) when it is not.

## Example: a single remote machine

```json
{
  "machines": [
    { "name": "build-box", "ssh": "alice@build.example.com" }
  ]
}
```

The id defaults to the name (`build-box`).
