# VPN providers

A provider tells `bin/dispvm` which locations a VPN has and writes the tunnel
config for the one you pick. Three ship with the plugin:

| id | What it is | Exit |
|---|---|---|
| `proton` | Proton VPN through its installed Python library and the CLI's sign-in | WireGuard |
| `wireguard` | Any `.conf` files you drop in or import (Mullvad, IVPN, AirVPN, Windscribe, your own server) | WireGuard |
| `openvpn` | Any `.ovpn` files, for VPNs that only hand those out | OpenVPN |

With the provider setting on `auto` (the default), the first one that is ready
wins, in the order each declares. On a machine without Proton, `proton` reports
itself not ready and the panel shows the WireGuard files instead. If nothing is
ready, it shows the first provider you can set up from the panel, with its
"Add ..." row.

"Add your own VPN" in the panel (`dispvm vpn add`) reads each file it is given,
and hands WireGuard configs to `wireguard import` and OpenVPN ones to `openvpn
import`, by those ids. A provider of yours with one of those ids gets them
instead. Those two get no "Add ..." row of their own in the panel (the status
marks them `byo: true`); any other provider with an `import` keeps its row.

## Where they live

A provider is a directory with one executable file in it called `provider`:

```
~/.config/dispvm/providers/<id>/provider    yours, checked first
<plugin>/providers/<id>/provider            the ones that ship with it
```

The id is the directory name: lowercase letters, digits and `-`, up to 32
characters. A directory of yours with the same id as a built-in one replaces
it. Any language works; the three here are bash and Python.

## The contract (version 1)

`bin/dispvm` runs the provider with one command as its first argument and reads
JSON from stdout. Output is capped at 256 KiB. Every message a provider prints
must be safe to show on screen: never print a key, password or token.

Environment it gets:

- `DISPVM_CONFIG_DIR`: `~/.config/dispvm`. Keep your own files under a
  subdirectory named after the provider, mode 600.
- `DISPVM_OPT_<KEY>`: the saved value of each option you declare (see
  `describe`), for example `DISPVM_OPT_NETSHIELD=2`. Unset means use your
  default.
- `DISPVM_EXIT_DIR`: only for `select` and `refresh`. The directory the exit
  container reads its config from (mode 700).

### describe

```json
{"contract": 1, "name": "Proton VPN", "order": 10, "exit": "wireguard", "fastest": true, "tunnel": "per-window",
 "import": {"label": "Add WireGuard configs"},
 "options": [{"key": "netshield", "label": "NetShield", "help": "Proton's DNS filter inside the tunnel.",
              "type": "choice", "default": "2",
              "choices": [{"value": "0", "label": "Off"}, {"value": "2", "label": "Malware, ads, trackers"}]}]}
```

- `contract` must be `1`, or the provider is skipped.
- `order`: lower comes first, for `auto` and in the panel. The built-in ones use
  10, 20 and 30.
- `exit`: `wireguard` or `openvpn`, which exit container runs the tunnel.
- `fastest`: the picker offers "Fastest in <group>" (a `select` with only the
  group).
- `tunnel`: `per-window` if every `select` makes a new key, so every window can
  have a tunnel of its own (Proton). Anything else, or leaving it out, means
  `per-location`: one config carries one tunnel, and windows that pick the same
  location share one exit, which goes away with the last of them.
- `import`: leave it out if there is nothing to import. If it is there, the
  panel shows a row with that label which runs `provider import` in a terminal.
- `options`: settings the panel draws as rows, one per option. Only
  `type: "choice"` exists. Keys are `[a-z][a-z0-9_]*`, values
  `[A-Za-z0-9._-]`, up to 12 choices. The panel cycles through the choices;
  `dispvm vpn option KEY VALUE` refuses anything not declared.

### status

`{"ok": true, "ready": true}`, or `{"ok": false, "ready": false, "reason":
"no-configs", "message": "no WireGuard configs in ... yet"}`. Exit 0 either way:
not being set up is not an error. The panel translates the reasons it knows
(`no-configs`, `no-auth`, `no-image`, `no-tun`, `unreachable`, `certificate`,
`no-server`, `bad-server`, `not-inline`) and shows your `message` for any
other. Keep it fast; the result is cached for 30 seconds.

### locations

```json
{"ok": true, "groups": [{"id": "SE", "name": "Sweden", "load": 31,
  "items": [{"id": "Stockholm", "name": "Stockholm", "load": 31}]}]}
```

Groups are countries, or folders of configs. `load` is optional (0 to 100).
"Random anywhere" and "Random in <group>" are picked by `bin/dispvm` from this
list at every launch: any item (or a group with no items), leaving out those
with a `load` above 90.

### select GROUP [ITEM]

Called at launch, for the window's own tunnel (or the first window on a
shared one). Write the tunnel config into `$DISPVM_EXIT_DIR`, mode 600. That
directory is in `$XDG_RUNTIME_DIR` and is removed when the tunnel goes, so
there is no need to keep a copy anywhere else:

- WireGuard exit: `wg.conf`, in the form wireproxy reads (`[Interface]` with
  `PrivateKey`, `Address`, `DNS`; `[Peer]` with `PublicKey`, `Endpoint`,
  `AllowedIPs`). Give a `DNS` that is reachable inside the tunnel.
- OpenVPN exit: `client.ovpn` with certificates inline, and `auth.txt`
  (username, then password, one per line) if the config has `auth-user-pass`.

Print `{"ok": true, "label": "Stockholm, Sweden", "server": "SE#12"}`. The label
is what the panel shows as the location of that window. On failure print
`{"ok": false, "reason": "...", "message": "..."}` and exit non-zero; the
launch stops and no window opens.

### refresh

Called when another window joins a shared (`per-location`) exit, with
`DISPVM_EXIT_DIR` holding the config `select` wrote. Renew whatever needs it.
Print `{"ok": true, "changed": true}` if you rewrote the config, and that exit
restarts. A provider that cannot reach its service but still holds a working
config should say ok. Options (`DISPVM_OPT_*`) apply to the next `select`; an
open window keeps the tunnel it has.

### import (optional)

Runs in a terminal the panel opens, or from `dispvm vpn import`. Ask for what
you need. Never echo a secret back: read passwords with `read -s`, and turn
echo off before reading a pasted config.

## What the exits do with your config

Every VM has an internal podman network of its own with nothing on it but the
VM, its window relay and its exit, so an exit is only reachable from the
windows that use it.

The WireGuard exit is wireproxy, rootless, with no change to the host network.
The WireGuard provider copies only the keys wireproxy understands, so a
`PostUp` line in someone's config never runs.

The OpenVPN exit runs openvpn inside its own container with a tun device and
`NET_ADMIN` in that container's network namespace only (rootless podman). Before
openvpn starts, the entry script resolves the `remote` lines and sets an
nftables rule that drops everything leaving the container except the tunnel
and those server addresses. It removes `up`, `down`, `script-security`,
`plugin`, `management` and similar lines from the config, so a config cannot
run a command. The browser reaches it through tinyproxy, which goes out by the
tunnel's routes. If the tunnel drops, nothing gets out.
