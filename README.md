# Disposable VM for Omarchy

A bar widget and a key binding that open a browser inside a throwaway micro VM.
The browser shows up as a normal window with a red border and a `[DISP]` title.
Close the window and the VM is gone: no profile, no cookies, no history, no
cache. Each launch can go out over the open web or through a VPN of its own,
separate from whatever VPN the machine itself uses. Proton, any WireGuard config
files and any OpenVPN config files work out of the box, and other VPNs can be
added as a small provider program.

Plugin id `jampick.dispvm`. Tested on Omarchy with Hyprland, podman 5, krun 1.31,
libkrun 1.19 and waypipe 0.11.

## What it does

- **Launch** from a key (`dispvm launch`), from the bar (right click the icon),
  or from the panel (left click, then Enter on the first row).
- **Browser**: Chromium (the default) or Firefox, both from Arch inside the VM.
- **VPN per launch**: off means the open exit, on means the tunnel. The provider
  is picked automatically (the first one that is set up) or by hand in the panel.
- **Location**: with Proton, the countries your plan can use, the one in use
  first, then that country's cities with their lowest load, plus "Fastest in
  <country>". With config files, one entry per file, grouped by folder.
- **Provider options**: whatever the provider declares shows up as a row. Proton
  has one, NetShield, which defaults to the highest level (malware, ads and
  trackers blocked).
- **Running VMs** are listed in the panel with a close button; the bar icon
  shows how many are up.
- **Theme**: Chromium takes the current Omarchy theme colour and light or dark
  mode at every launch. Firefox gets light or dark only (it has no policy for a
  colour).

## How it is put together

**The VM.** `podman run --runtime=krun` starts the browser image in a KVM micro
VM with its own kernel, 4 GB of RAM and 4 vCPUs, in about a second. The browser
runs as an unprivileged `web` user. Its home and runtime directory are tmpfs
inside the guest, so nothing reaches disk.

**The window.** waypipe carries the browser's Wayland window out of the VM. The
host side connects with `--secctx`, so Hyprland treats it as sandboxed and hides
screen capture, clipboard managers and the virtual keyboard from it. It also
adds the `[DISP 1234] ` or `[DISP VPN 1234] ` title prefix on the host, where the page
cannot take it off, and `hypr/dispvm.lua` colours the border from that prefix. A
small socat relay container bridges the VM's network to the waypipe socket and
only accepts the VM's own address.

**The network.** The VM sits on `dispvm-jail`, an internal podman network with
no route anywhere. It has two ways out, both containers:

| Exit | Address | What it does |
|---|---|---|
| open | `.3` | squid; any public site on ports 80 and 443. Refuses RFC 1918, CGNAT and Tailscale (100.64/10), link-local and loopback, so a page cannot reach your router, NAS or tailnet. Keeps no access log. |
| vpn | `.4` | For WireGuard: wireproxy, a userspace tunnel exposed as an HTTP proxy, with no privileges and no change to the host's network. For OpenVPN: openvpn and tinyproxy in a container with its own tun device and a kill switch (below). Names resolve inside the tunnel either way. |

With the VPN on and the tunnel down, the VM has no network at all. I tested that
with a WireGuard config pointing at a dead endpoint, and by stopping an OpenVPN
test server mid-session: requests fail, nothing leaks out the open exit.

## The browser template

Chromium reads managed policies from `/etc/chromium/policies/managed/` in the
image (`image/browser/policies/chromium/dispvm.json`). Each one, and why:

| Policy | Why |
|---|---|
| DuckDuckGo as default search (`DefaultSearchProvider*`) | A search engine that does not build a profile of you fits a browser that forgets everything. |
| `PasswordManagerEnabled: false` | Saved passwords die with the VM anyway; better not to be offered. |
| `AutofillAddressEnabled`, `AutofillCreditCardEnabled: false` | Same reason, and nothing personal should be typed into a disposable profile by habit. |
| `SyncDisabled: true`, `BrowserSignin: 0` | Signing in to Google would tie the session to an account, which defeats the point. |
| `BackgroundModeEnabled: false` | Closing the window must end the browser, so the VM shuts down. |
| `MetricsReportingEnabled: false` | No usage reports. |
| `SpellCheckServiceEnabled: false` | The spelling service sends what you type to Google. |
| `BlockThirdPartyCookies: true` | Fewer cross-site trackers inside a single session. |
| `WebRtcIPHandling: disable_non_proxied_udp` | WebRTC may only use the proxy, so it cannot reveal an address around the VPN. The launch flag says the same, belt and braces. |
| `HttpsOnlyMode: force_balanced_enabled` | HTTPS-first: upgrade to HTTPS when the site has it, warn before plain HTTP. |
| `DnsOverHttpsMode: off` | The proxy resolves names (inside the tunnel when the VPN is on). DoH from the browser would go around that. |
| `DefaultBrowserSettingEnabled: false`, `PromotionalTabsEnabled: false`, `--no-first-run` | No first-run pages or default-browser nag on every launch, since every launch is a first run. |

A second file, `theme.json`, is written inside the VM at each launch with
`BrowserThemeColor` and `BrowserColorScheme`, the same two keys Omarchy writes
for the host's Chromium. The colour comes from
`~/.local/state/omarchy/current/theme/chromium.theme`, falling back to the
`background` in `colors.toml`.

Firefox gets the equivalent through `policies.json`: DuckDuckGo, no password
manager, autofill or Firefox account, no telemetry or studies, third-party
cookies rejected, WebRTC proxy-only, HTTPS-first, DoH off. No extensions are
added to either browser.

To see what is in force, launch one and open `chrome://policy` (or
`about:policies` in Firefox).

## VPN providers

Each provider is a directory with a `provider` program in it that answers a
few commands with JSON (`describe`, `status`, `locations`, `select`, `refresh`,
and `import` if it has one). The contract is in
[providers/README.md](providers/README.md). Your own go in
`~/.config/dispvm/providers/<id>/` and are found the same way as the built-in
ones; the panel draws their name, options and "Add ..." row from what they
declare. Nothing in the panel knows about Proton.

The provider setting defaults to `auto`: the first one that is ready, Proton
(10), then WireGuard files (20), then OpenVPN files (30). Without the Proton
library, or signed out, Proton says so and steps aside.

### Proton

`providers/proton` uses Proton's own installed Python library
(`python-proton-vpn-api-core`, which comes with `proton-vpn-cli`) and the session
the Proton CLI already holds in the keyring. It never asks for or sees a
password. You have to be signed in with `protonvpn signin` once.

- **Locations** come from the library's server list (`ServerList`), refreshed
  through the library when Proton marks it stale, filtered to servers your plan
  can use, without Secure Core and Tor servers.
- **Keys**: the VM tunnel gets its own Ed25519 key pair, made by the library's
  `VPNSecrets`. Proton signs its public half through
  `VPNSessionFetcher.fetch_certificate`, the same call the CLI uses for its own
  key, and `VPNPubkeyCredentials` checks the certificate matches. The WireGuard
  private key is derived from it by the library. So the VM tunnel never shares a
  key with your machine's Proton connection, and both can even use the same
  server.
- **NetShield** is a feature of the certificate, so it is passed to
  `fetch_certificate` as `Features(netshield=N)`: 0 off, 1 malware, 2 malware,
  ads and trackers (the default here). Changing it in the panel gets a new key
  and certificate and restarts only the VPN exit. Level 2 makes Proton's DNS at
  10.2.0.1 answer "no such host" for ad domains; I checked `doubleclick.net`
  and `pagead2.googlesyndication.com` through the exit at 0 (they answer) and
  at 2 (they don't). A blocked page takes about 15 seconds to give up, since
  wireproxy waits out the lookup.
- **Config**: the fastest server in the chosen city (or country) becomes a
  wireproxy config in `~/.config/dispvm/vpn/active/wg.conf`, mode 600. Only the
  VPN exit container restarts; VMs already on the tunnel move with it.
- **Renewal**: certificates last 7 days. Every VPN launch renews it when less
  than a day is left. Offline with a still-valid certificate is fine.

It never runs `protonvpn connect`, never touches NetworkManager, and leaves your
whole-machine connection and kill switch alone. The VM tunnel counts as one more
device connection on your Proton plan.

The key, its expiry and the NetShield level it was issued for live in
`~/.config/dispvm/proton/credentials.json`, mode 600. Delete that file to get a
new key on the next launch.

### WireGuard config files (any VPN)

Most VPNs let you download WireGuard configs from their website: Mullvad, IVPN,
AirVPN, Windscribe, Proton, or your own server. `providers/wireguard` makes each
`.conf` in `~/.config/dispvm/wireguard/` a location:

```
~/.config/dispvm/wireguard/home.conf                     "Config files" > home
~/.config/dispvm/wireguard/mullvad/se-sto-wg-001.conf    mullvad > se-sto-wg-001
```

One folder per VPN keeps the picker tidy: the folders are the groups, the files
inside are the locations. The name shown is the file name without `.conf`,
unless the file has a comment line `# Name = Stockholm 1` (or `# Name:`).

To add them, use "Add WireGuard configs" in the panel or `dispvm vpn import`
(with WireGuard as the provider), which opens a prompt. Type the path of a
`.conf`, a folder of them or the `.zip` your VPN gave you; a folder or zip
becomes a group named after it. Or paste a config: echo is off while you paste
and it asks for a name after. From a shell you can also pass paths directly:

```bash
~/.config/omarchy/plugins/jampick.dispvm/providers/wireguard/provider import ~/Downloads/mullvad_wireguard_linux_all.zip
```

Files are copied mode 600 and never printed. When you pick one, only the keys
wireproxy understands are copied into the tunnel config, so `PostUp` and the
like never run. A config with no `DNS` line gets 9.9.9.9, reached through the
tunnel.

### OpenVPN config files

Some VPNs only hand out `.ovpn` files. `providers/openvpn` works like the
WireGuard one, with `.ovpn` files in `~/.config/dispvm/openvpn/` (and folders
inside it), and "Add OpenVPN configs" in the panel. Certificates and keys must
be inline in the file (`<ca>...</ca>`), which is how providers ship them.

If the configs say `auth-user-pass`, put your VPN username and password (not
your account password, most VPNs give you separate ones for OpenVPN) in
`~/.config/dispvm/openvpn/auth.txt`, or in the folder's own `auth.txt`. The
import prompt offers to do that; the password is read without echo and the
file is mode 600. `dispvm vpn import --auth [FOLDER]` does it again later.

The OpenVPN exit needs no root. It runs in its own container with a tun device
and `NET_ADMIN` that only apply to that container's network namespace. Before
openvpn starts, an nftables rule there drops everything going out except the
tunnel and the VPN server's own address and port. Lines in the config that
would run commands (`up`, `script-security`, `plugin` and so on) are removed.
I tested it against an OpenVPN server in a local container: pages load through
the tunnel, and once the server is stopped nothing leaves, not even by asking
for the container's own network interface. Data channel offload is turned off,
since a rootless container cannot drive the kernel module.

## Requirements

- `podman`, `krun` and `libkrun` (`pacman -S podman krun`). KVM must be available
  (`/dev/kvm`).
- `waypipe` 0.10 or newer, for `--secctx` (`pacman -S waypipe`).
- `jq` and `notify-send` (both part of Omarchy).
- For Proton: `proton-vpn-cli`, signed in. Not needed for the other providers.
- For OpenVPN: `/dev/net/tun` (there on any normal kernel).
- About 3 GB of disk for the images.

The panel says what is missing and offers to build the images.

## Install

```bash
git clone <this repo> ~/.config/omarchy/plugins/jampick.dispvm
~/.config/omarchy/plugins/jampick.dispvm/bin/dispvm build     # 5 to 10 minutes the first time

omarchy-shell shell rescanPlugins
omarchy plugin enable jampick.dispvm
omarchy bar put jampick.dispvm --section right
```

The directory name must match the id in `manifest.json`.

Red borders: add this line to `~/.config/hypr/hyprland.lua`:

```lua
dofile(os.getenv("HOME") .. "/.config/omarchy/plugins/jampick.dispvm/hypr/dispvm.lua")
```

Key bindings, in `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + SHIFT + RETURN", "Disposable browser (VM)", os.getenv("HOME") .. "/.config/omarchy/plugins/jampick.dispvm/bin/dispvm launch")
o.bind("SUPER + CTRL + SHIFT + RETURN", "Disposable VM panel", { panel = "jampick.dispvm" })
```

Use `o.rebind` if the key is already taken. `dispvm launch` uses whatever the
panel last set (browser, VPN on or off, location); `--vpn`, `--no-vpn` and
`-e firefox` override it for one launch.

## Uninstall

```bash
omarchy plugin disable jampick.dispvm
podman rm -f dispvm-exit-open dispvm-exit-vpn
podman network rm dispvm-jail dispvm-out
podman rmi localhost/dispvm-browser localhost/dispvm-proxy localhost/dispvm-vpn localhost/dispvm-openvpn
rm -rf ~/.config/dispvm ~/.config/omarchy/plugins/jampick.dispvm
```

Then remove the binding and the `dofile` line if you added them.

## Panel keys

`j`/`k` or arrows move, Enter or Space acts on the row, `h`/`l` change the
browser or provider and step in and out of the location picker. `n` starts a
browser, `v` turns the VPN on or off, `b` switches browser, `p` opens the
location picker, `/` filters it, `x` closes the VM under the cursor, Esc goes
back or closes.

Bar icon: left click opens the panel, right click starts a browser, middle
click refreshes.

## Command line

```
dispvm launch [--vpn|--no-vpn] [-e chromium|firefox] [URL]
dispvm list | stop ID|all | status | doctor | theme
dispvm settings | set engine|vpn|provider|ramMib|cpus VALUE
dispvm vpn providers [--fresh] | status | locations | select GROUP [ITEM]
dispvm vpn option KEY VALUE | restart | stop | import [ARGS]
dispvm build
```

Settings live in `~/.config/dispvm/settings.json`. Started without a terminal,
the launcher logs to `$XDG_RUNTIME_DIR/dispvm.log` and shows a notification if
it fails.

## Nothing unbounded reaches the shell

A provider can be any program, its location list can come from a VPN service
over the network, and the bar's shell process is long-lived. Every command the panel runs goes
through `bin/dispvm-run`, which caps stdout and stderr at 64 KiB (256 KiB for
providers) in a separate process. `Model.js` then checks every field's type and
size before anything is shown, and all text is drawn as plain text, so a
server name shaped like markup stays text.

## Tests

```bash
node test/model.test.js     # parsing and bounds, with real Proton output in test/fixtures
bash test/run.test.sh       # output cap, settings, theme, input checks, provider choice and options, WireGuard and OpenVPN providers
```

`run.test.sh` puts a fake `podman` first on `PATH`, so it can never touch real
containers, and a fake Proton provider that is never signed in, so it gives the
same answers on a machine with or without Proton. `test/look-panel.sh` draws the panel's content for a screenshot;
run it inside a headless compositor (instructions at the top of the file).

## Layout

```
manifest.json         plugin and bar widget declaration
Panel.qml             bar button, panel, cursor model, rows
Service.qml           runs bin/dispvm, keeps the last good status
Model.js              pure parsing and formatting (Node-testable)
i18n/en.json          strings
bin/dispvm            launcher, exits, settings, provider dispatch
bin/dispvm-run        output cap between commands and the shell
providers/README.md   the provider contract
providers/proton/     Proton through its installed library
providers/wireguard/  WireGuard config files
providers/openvpn/    OpenVPN config files
image/browser/        browser image, start script, Chromium and Firefox policies
image/proxy/          open exit (squid) and the window relay (socat)
image/vpn/            VPN exit for WireGuard (wireproxy)
image/openvpn/        VPN exit for OpenVPN (openvpn, tinyproxy, nftables)
hypr/dispvm.lua       border colours
prototype/            the first version this grew from
```

## Not done yet

- Only English strings so far.
- There is no "kept profile" mode. The prototype had one (`[KEEP name]`, blue
  border); this plugin is disposable only.
- The bar widget has been checked with `omarchy agent look plugin` and the
  panel with `test/look-panel.sh`, and I have used the launcher, but the plugin
  has not yet been put on my own bar.
