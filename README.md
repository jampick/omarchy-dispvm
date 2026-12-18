# Disposable VM for Omarchy

A bar widget and a key binding that open a browser inside a throwaway micro VM.
The browser shows up as a normal window with a red border and a `[DISP 1234]`
title (purple and `[DISP TOR 1234]` for Tor Browser). Close the window and the
VM is gone: no profile, no cookies, no history, no cache. Each window can go
out over the open web, through a VPN tunnel of its own, or through Tor, separate
from whatever VPN the machine itself uses. Proton, WireGuard config files and
OpenVPN config files work out of the box, and other VPNs can be added as a
small provider program.

Plugin id `jampick.dispvm`. Tested on Omarchy with Hyprland 0.57, podman 6.2,
krun 1.31, libkrun 1.19, waypipe 0.11 and Tor Browser 16.0.

![The panel](preview.png)

## Where the idea comes from: Qubes OS

Disposable VMs, a coloured border for each trust level, and window titles the
guest cannot fake all come from [Qubes OS](https://www.qubes-os.org/) and its
[disposable VMs](https://www.qubes-os.org/doc/how-to-use-disposables/). I took
them because they are good ideas.

This plugin is a far lighter take on one Qubes feature, for a normal desktop.
It is not a replacement for Qubes. In Qubes the desktop itself runs apart from
everything else, and networking, USB and storage live in VMs of their own. Here
the host stays the trusted base: if something escapes the micro VM, it lands
on the machine you work on. If you need real compartmentalisation, use Qubes.

## What it protects and what it does not

I checked each line below against the code, or tested it as described.

### What it gives you

- Page code runs in its own VM. `podman run --runtime=krun` starts the
  browser in a KVM micro VM with its own Linux kernel, 4 GB of RAM and 4 vCPUs.
  The browser runs as an unprivileged `web` user inside it.
- Nothing is kept. The browser's home and runtime directory are in-memory
  filesystems inside the VM, and the container is removed when the window
  closes. VPN keys and configs for a window live in `$XDG_RUNTIME_DIR` and go
  with it. The open exit keeps no access log and no cache.
- No way to your network. Every VM gets a podman network of its own,
  internal (no route anywhere) and isolated from every other podman network,
  without podman's DNS. On it are only the VM, the relay for its window and
  its exit. I checked from a container on such a network: no internet, no DNS,
  no router, no tailnet, no other window's network, only the exit's port.
- The open exit (squid) allows public addresses on ports 80 and 443 only. It
  refuses RFC 1918, CGNAT and Tailscale (100.64/10), link-local, loopback and
  multicast, so a page cannot reach your router, NAS or tailnet. Tested: the
  router and 100.100.100.100 get 403, port 22 gets 403, example.com gets 200.
- VPN windows fail closed. Through a VPN exit, everything goes into the
  tunnel, names included (DNS is looked up inside the tunnel). A private
  address means the VPN provider's side, never your LAN: I tried my router's
  address through a Proton exit and got no answer. If a window's own exit
  stops, that window has no network at all; I stopped one while two Proton
  windows were open, and the other kept working.
- WebRTC cannot go around the proxy. Chromium and Firefox are set to
  proxied UDP only, and the VM has no route out for UDP anyway.
- A restricted Wayland connection. The window comes back to your desktop
  through waypipe with `--secctx`, so Hyprland treats it as sandboxed. I
  listed what it is offered: no screen or window capture, no clipboard manager
  protocol (it cannot watch the clipboard in the background), no list of your
  other windows, no virtual keyboard or pointer, no input method, no overlays
  (layer shell), no gamma or output control, no screen lock.
- A title the page cannot fake. The `[DISP ...]` prefix is added on the
  host by waypipe, and the border colour comes from it.
- Tor windows use stock Tor Browser from torproject.org, checked against
  the Tor Browser Developers signing key, with a tor of their own per window,
  so two Tor windows never share circuits.

### What it does not do

- An escape from the VM reaches your machine. A bug in KVM, libkrun or its
  virtio devices lands in a process running as you inside a rootless podman
  container, one more bug away from your account (and a KVM bug in the host
  kernel goes straight to it). Qubes keeps the desktop itself in a separate VM
  for this reason; this plugin does not.
- Malware already on the host sees everything, the VM windows included.
- What you type or paste. If you type a password into a phishing page in
  the VM, it is gone the same as anywhere else.
- The clipboard while the window has focus. Like any Wayland window, the VM
  window can read the clipboard and the primary (middle-click) selection while
  it has keyboard focus, and can set them. It can also ask to inhibit your
  keyboard shortcuts and to lock the pointer (fullscreen games and remote
  desktops do this), and it is told when you go idle.
- Tracking within a window. One window is one fresh browser profile, so
  sites can still fingerprint and track you for as long as it is open.
  Chromium and Firefox here are not anonymous: that is Tor Browser's job,
  and only the Tor windows are built for it.
- The VPN provider sees your traffic. With Proton the tunnel is tied to your
  Proton account. Each open Proton window counts as one device on your plan.
- Only HTTP and HTTPS. The exits are proxies, so other protocols do not work.
- No GPU. The VM renders in software. Video works but uses the CPU.
- Not audited. Nobody but me has reviewed this.

Tor windows have their own limits. Each one starts a tor with no saved state,
so it picks new entry guards every time, where Tor Browser on its own keeps
them for months. The VM has no tor control port, so Tor Browser's circuit
display and "New Tor circuit for this site" do not work; closing the window
and opening a new one gives you a new tor and a new browser. Tor Browser is
only as new as the image: run `dispvm build` when it says it is out of date.

## What it does

- Launch from a key (Super+Shift+Enter once "Keys" is on in the panel), from
  the bar (right click the icon), or from the panel (left click, then Enter on
  the first row).
- Browser: Chromium (the default) or Firefox, both from Arch inside the VM,
  or Tor Browser.
- VPN per window: off means the open exit, on means a tunnel. The provider
  is picked automatically (the first one that is set up) or by hand in the
  panel. With Tor Browser, on means tor reaches the Tor network through the VPN.
- Your own VPN in one step: "Add your own VPN", pick the WireGuard or OpenVPN
  file (or zip) your VPN gave you, and the launch row is ready.
- Location: "Random anywhere", "Random in <country>" (or in a folder of
  configs), "Fastest in <country>" with Proton, or one city or config file. The
  choice is saved, so random stays random: every launch picks again, skipping
  servers above 90% load. Changing it only affects new windows. The panel's
  running list shows where each window actually went.
- Provider options: whatever the provider declares shows up as a row. Proton
  has one, NetShield, which defaults to the highest level (malware, ads and
  trackers blocked).
- Running VMs are listed in the panel with a close button; the bar icon
  shows how many are up. A window can take a while to appear (a VPN to
  connect, Tor to bootstrap, the VM to boot), so a launch shows in the list
  at once with what it is doing ("Connecting to Proton VPN, Zurich", "Tor
  45%", "Starting the VM"), and the bar icon pulses until the window is there.
  If it fails you get one notification saying why; a launch that works sends
  none.
- Theme: Chromium takes the current Omarchy theme colour and light or dark
  mode at every launch. Firefox gets light or dark only (it has no policy for a
  colour). Tor Browser gets neither, see below.

## How it is put together

**The VM.** `podman run --runtime=krun` starts the browser image in a KVM micro
VM in about a second.

**The window.** waypipe carries the browser's Wayland window out of the VM. The
host side connects with `--secctx` and adds the title prefix: `[DISP 1234] `,
`[DISP VPN 1234] `, `[DISP TOR 1234] ` or `[DISP TOR VPN 1234] `.
`hypr/dispvm.lua` colours the border from it. A small socat relay container on
the VM's network bridges it to the waypipe socket and only accepts the VM's own
address.

**The network.** Each VM has its own internal network, `dispvm-net-<id>`, made
at launch and removed with the window. Its exit is one of:

| Exit | Container | What it does |
|---|---|---|
| open | `dispvm-exit-web` | squid, shared by all open windows and joined to each window's network as it starts. Any public site on ports 80 and 443. Keeps no access log. |
| VPN, one per window | `dispvm-exit-vpn-<id>` | For providers that make a new key for every tunnel (Proton). wireproxy, a userspace WireGuard tunnel exposed as an HTTP proxy, with no privileges and no change to the host's network. |
| VPN, one per config file | `dispvm-exit-vpn-s<hash>` | A WireGuard or OpenVPN file has one key, and one key carries one tunnel, so windows that pick the same file share its exit. The panel says "shared with N other windows". It goes away when the last of them closes. OpenVPN runs in a container with its own tun device and a kill switch (below). |
| Tor, one per window | `dispvm-exit-tor-<id>` | The tor daemon from Arch, SOCKS only, no control port, no saved state. With the VPN on, it sits on a second internal network with the window's VPN exit and reaches the Tor network only through it. |

Anything a launcher could not clean up (killed, or the machine slept through
it) is removed at the next launch, or by `dispvm gc`.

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

### Tor Browser stays stock

Tor Browser gets no theme colour, no dark mode, no policies and no extra flags.
Its protection depends on looking exactly like every other Tor Browser, so
anything I changed would make it stand out. It runs from a copy in the VM's
in-memory home with `TOR_PROVIDER=none`, which tells it to use the SOCKS proxy
it is given (the window's tor exit) and not to start or look for a tor of its
own.

`image/tor-browser/fetch.sh` downloads it from torproject.org when the image is
built, never at launch. It fetches the Tor Browser Developers signing key by
the Web Key Directory lookup torproject.org documents, refuses it unless its
fingerprint is `EF6E 286D DA85 EA2A 4BA7 DE68 4E2C 6E87 9329 8290` (the one
[torproject.org publishes](https://support.torproject.org/tbb/how-to-verify-signature/)),
and refuses the download unless the signature is from that key. I tested a
wrong fingerprint: the build stops. `--build-arg TOR_BROWSER_VERSION=16.0.3`
pins a version; without it, the build takes the current release.

## VPN providers

### Bring your own VPN

Add your own VPN, pick the file your VPN gave you, launch. "Add your own VPN"
is in the panel whichever provider is selected (and with the VPN off, and on a
machine without Proton); `a` does the same from the keyboard. It opens the
desktop's file picker through Omarchy's own `omarchy-file-select`, which asks
xdg-desktop-portal. Pick the `.conf` or `.ovpn` your VPN's website gave you,
the `.zip` they came in, or several files from one folder.

Each file is read to tell WireGuard (`[Interface]` with a `PrivateKey`, and a
`[Peer]`) from OpenVPN (`client`, `remote`, `<ca>`), so the extension does not
matter, and handed to that provider's own import, which copies it mode 600.
Then the VPN is turned on, the provider switched, and the location set: one
file is the location, a zip or a folder becomes "Random in <its name>". The
panel comes back with the cursor on the launch row. Anything that is neither
is refused with a line saying what was expected, and nothing changes.

The one extra question is for OpenVPN configs that say `auth-user-pass` when
no username and password are saved for them: a terminal asks once, with echo
off, and saves them mode 600. A zip that holds both kinds gets WireGuard (no
password, no tun device); the OpenVPN files are kept, and you can switch the
provider to them in the panel.

From a shell it is `dispvm vpn add [PATH...]`. With no path it shows the same
picker, or with no display asks in the terminal, where you can type a path or
paste a whole config (echo is off while you paste, and it is named after its
`# Name =` line or its server). A WireGuard private key on its own is refused:
a tunnel also needs the server's public key and address, which only a config
file has. Your VPN's website has a page that downloads one, usually under
manual setup, Linux or routers; Mullvad, IVPN, AirVPN, Windscribe and Proton
VPN all do.

### How providers work

Each provider is a directory with a `provider` program in it that answers a
few commands with JSON (`describe`, `status`, `locations`, `select`, `refresh`,
and `import` if it has one). The contract is in
[providers/README.md](providers/README.md). Your own go in
`~/.config/dispvm/providers/<id>/` and are found the same way as the built-in
ones; the panel draws their name, options and "Add ..." row from what they
declare. Nothing in the panel knows about Proton.

The provider setting defaults to `auto`: the first one that is ready, Proton
(10), then WireGuard files (20), then OpenVPN files (30). Without the Proton
library, or signed out, Proton says so and steps aside. Adding your own VPN
sets the provider by name, so it stays on what you added until you change it.

### Proton

`providers/proton` uses Proton's own installed Python library
(`python-proton-vpn-api-core`, which comes with `proton-vpn-cli`) and the session
the Proton CLI already holds in the keyring. It never asks for or sees a
password. You have to be signed in with `protonvpn signin` once.

- Locations come from the library's server list (`ServerList`), refreshed
  through the library when Proton marks it stale, filtered to servers your plan
  can use, without Secure Core and Tor servers.
- One tunnel per window. Every VPN window gets its own Ed25519 key pair,
  made by the library's `VPNSecrets`. Proton signs its public half through
  `VPNSessionFetcher.fetch_certificate`, the same call the CLI uses for its own
  key, and `VPNPubkeyCredentials` checks the certificate matches. The WireGuard
  private key is derived from it by the library. So no window shares a key
  with another, or with your machine's own Proton connection. Nothing is
  written to `~/.config`: the config is in the window's runtime directory.
- Each open Proton window counts as one device on your Proton plan, on top
  of whatever else you have connected.
- The next window's key and certificate are made ahead. Getting a certificate
  from Proton takes 3 to 6 seconds, and it used to happen while the window
  waited: that was most of a VPN launch. Now `dispvm warm` makes one spare,
  after each VPN launch and from the bar widget (when the shell starts, when
  the panel opens and once an hour). The next launch takes it, and a VPN window
  opened in about 3 seconds here instead of about 11. A spare is used once,
  only for the location choice and NetShield level it was made for, and not
  once it is 6 hours old (`DISPVM_SPARE_MAX_AGE`, in seconds). It sits in the
  runtime directory like every other tunnel config. With the VPN switched on,
  that is a certificate request every few hours even if you open no window.
- NetShield is a feature of the certificate, so it is passed to
  `fetch_certificate` as `Features(netshield=N)`: 0 off, 1 malware, 2 malware,
  ads and trackers (the default here). A change applies to the next window.
  Level 2 makes Proton's DNS at 10.2.0.1 answer "no such host" for ad domains;
  I checked `doubleclick.net` and `pagead2.googlesyndication.com` through the
  exit at 0 (they answer) and at 2 (they don't). A blocked page takes about 15
  seconds to give up, since wireproxy waits out the lookup.
- Servers: the fastest server in the chosen city (or country), leaving out
  any above 90% load when there are others.
- Certificates last 7 days. A window open longer than that loses its tunnel
  (and has no network, as above); open a new one.

It never runs `protonvpn connect`, never touches NetworkManager, and leaves your
whole-machine connection and kill switch alone.

Older versions kept one key in `~/.config/dispvm/proton/credentials.json`. It is
no longer used, and you can delete it.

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

To add them, use "Add your own VPN" (above). `dispvm vpn import` still works
with WireGuard as the provider: it opens the older prompt, which asks for a
name after a paste. You can also call the provider with paths directly:

```bash
~/.config/omarchy/plugins/jampick.dispvm/providers/wireguard/provider import ~/Downloads/mullvad_wireguard_linux_all.zip
```

Files are copied mode 600 and never printed. When you pick one, only the keys
wireproxy understands are copied into the tunnel config, so `PostUp` and the
like never run. A config with no `DNS` line gets 9.9.9.9, reached through the
tunnel. Two windows on the same file share one tunnel; for a tunnel each,
download a second config (a second key) from your VPN.

### OpenVPN config files

Some VPNs only hand out `.ovpn` files. `providers/openvpn` works like the
WireGuard one, with `.ovpn` files in `~/.config/dispvm/openvpn/` (and folders
inside it), added with "Add your own VPN" like the rest. Certificates and keys
must be inline in the file (`<ca>...</ca>`), which is how providers ship them.

If the configs say `auth-user-pass`, put your VPN username and password (not
your account password, most VPNs give you separate ones for OpenVPN) in
`~/.config/dispvm/openvpn/auth.txt`, or in the folder's own `auth.txt`. The
import prompt offers to do that; the password is read without echo and the
file is mode 600. "Add your own VPN" asks for them when it adds such a config
and none are saved. `dispvm vpn import --auth [FOLDER]` does it again later.

The OpenVPN exit needs no root. It runs in its own container with a tun device
and `NET_ADMIN` that only apply to that container's network namespace. Before
openvpn starts, an nftables rule there drops everything going out except the
tunnel and the VPN server's own address and port.

Profiles are checked against an allowlist of client options
(`image/openvpn/ovpn-check.awk`): the server and protocol, ciphers and TLS
settings, certificate checks, timers, MTU and buffer sizes, compression, and
the inline `<ca>`, `<cert>`, `<key>`, `<tls-auth>`, `<tls-crypt>`,
`<tls-crypt-v2>`, `<extra-certs>` and `<crl-verify>` blocks. A few lines the
exit sets itself are accepted and dropped (`dev tun`, `verb`, `resolv-retry`,
`auth-user-pass` with no file name, `setenv`, `block-outside-dns`). Anything
else refuses the profile, naming the line, when you add it: `up`,
`script-security`, `plugin`, `management`, `log`, `user`, `config`, `cd`,
`auth-user-pass` with a path, and any option the list doesn't know. The check
runs again when you pick a profile, and once more inside the exit container
before openvpn starts, and what openvpn reads is rebuilt from what was
checked. Scripts, logging, the tun device and the path to `auth.txt` only ever
come from the exit itself. One exception, because Proton's downloads carry
it: `script-security 2` with `up` and `down /etc/openvpn/update-resolv-conf` is
dropped rather than refused, since the exit sets DNS on its own. Any other
`script-security` level, or `up` or `down` pointing anywhere else, still
refuses the profile.

I checked the list against profiles from Proton (a download and its Linux
app's template), PIA, NordVPN (both the old and the 2.6 files), Surfshark,
Windscribe, ExpressVPN and two OpenVPN Access Server profiles, with fake keys,
in `test/fixtures/ovpn/`. All of them pass, and OpenVPN 2.7 reads what comes
out. Mullvad stopped offering OpenVPN in January 2026; its old files kept the
CA in a separate file, which was never supported here.
I tested it against an OpenVPN server in a local container: pages load through
the tunnel, and once the server is stopped nothing leaves, not even by asking
for the container's own network interface. Data channel offload is turned off,
since a rootless container cannot drive the kernel module.

## Requirements

- An x86_64 machine with KVM (`/dev/kvm`), which is virtualisation turned on in
  the firmware settings.
- `podman`, `krun` (with `libkrun`) and `waypipe` 0.10 or newer. `dispvm setup`
  installs whichever of them is missing.
- `jq` and `notify-send` (both part of Omarchy).
- For Proton: `proton-vpn-cli`, signed in. Not needed for the other providers.
- For OpenVPN: `/dev/net/tun` (there on any normal kernel).
- About 3.5 GB of disk for the images.

No Docker and no Docker account. Everything runs on podman, rootless, as you.
The images are built on your machine from `archlinux` and `alpine` base images
that podman pulls anonymously from Docker Hub.

Each `FROM` line names its base image by digest as well as tag
(`archlinux:latest@sha256:...`), so two builds of the same commit start from
the same base. I move them with `tools/refresh-base-images`, which looks up
the current digests and rewrites the `FROM` lines, and commit the result on
its own. That doesn't make builds reproducible: the Arch images still run
`pacman -Syu` and install the newest packages on the day you build, and the
proxy image does the same with `apk add`. Tor Browser is the exception, since
its download has to match the signature from the Tor Browser Developers key
pinned in `image/tor-browser/Containerfile`.

## Install

```bash
git clone https://github.com/jampick/omarchy-dispvm ~/.config/omarchy/plugins/jampick.dispvm
~/.config/omarchy/plugins/jampick.dispvm/bin/dispvm setup     # 5 to 10 minutes the first time

omarchy-shell shell rescanPlugins
omarchy plugin enable jampick.dispvm
omarchy bar put jampick.dispvm --section right
```

The directory name must match the id in `manifest.json`.

`dispvm setup` checks what is missing, installs `podman`, `krun` and `waypipe`
with `sudo pacman -S --needed` (only the missing ones, and it asks for your
password in the terminal), then builds the images with `dispvm build`. The
panel's setup row runs the same thing in a terminal. If everything is already
there it only builds.

### Keys, borders and the default browser

These are options in the panel, under "Desktop", and all start off:

- Keys: Super+Shift+Enter opens a disposable browser, and Super+Ctrl+Shift+Enter
  opens the panel. Super+Shift+Enter is Omarchy's own browser key, so this takes
  it over; the normal browser is still on Super+Shift+B.
- Coloured borders: red around disposable windows, purple around Tor Browser.
- Default browser: links from other apps, and Super+Shift+B, open in a new
  disposable browser. It sets the default the way `omarchy default browser`
  does (`xdg-settings`, which writes `~/.config/mimeapps.list`), with a desktop
  entry in `~/.local/share/applications/jampick.dispvm-browser.desktop` that
  runs `bin/dispvm-browser`. Turning it off puts back the browser you had
  before. Omarchy's web apps need a Chromium-based default and otherwise use
  Chrome or Chromium, so they keep opening outside the VM. Each link is a new
  VM, so it takes a few seconds, and nothing you log in to stays logged in.

  Local HTML files open in a disposable browser too (Astro Arc's full record,
  say, or a page you double-click in the file manager). The VM can't see your
  files, so it gets a read-only copy at `/page`: the file, plus whatever it
  loads by a relative `src`, `href` or `url(...)` from inside its own folder.
  Nothing else in that folder goes in, so opening `~/Downloads/x.html` doesn't
  hand the VM the rest of `~/Downloads`. Only web file types are copied, even
  when the page names something else: HTML, CSS, JavaScript, images, fonts,
  audio and video. A page that says `<img src="tax-return.pdf">` gets a broken
  image, and the PDF stays on the host. The file you open has to be `.html`,
  `.htm`, `.xhtml` or `.svg`. Symlinks aren't followed, `../` links
  out of the folder stay broken, and the copy stops at 64 MB or 256 files (the
  log at `$XDG_RUNTIME_DIR/dispvm.log` lists what was left out). It goes away
  with the window. `dispvm launch PATH` does the same from a terminal.
  The copying is done by `bin/dispvm-copy-page`, which holds the page's folder
  open and opens each file one path component at a time below it, refusing
  any symlink, so a folder swapped for a link while the copy runs can't send it
  somewhere else. The size cap counts the bytes it actually read.

Omarchy has no way for a plugin to declare key bindings or window rules, so
each option edits your own Hyprland config: Keys adds a block to
`~/.config/hypr/bindings.lua`, Coloured borders one to
`~/.config/hypr/hyprland.lua`. The block starts with
`-- BEGIN jampick.dispvm keys (managed by the Disposable VM panel)` and ends
with `-- END jampick.dispvm keys` (or `borders`), and nothing outside it is
touched. Before every change the file is copied to `bindings.lua.bak.<time>`,
the way Omarchy backs up its own edits. Then Hyprland reloads, and if it
reports a config error it did not have before, the backup goes back and the
panel shows the error. Turning the option off removes the block, again after a
backup. The same from a terminal: `dispvm keys on|off|status`, `dispvm borders
on|off|status`.

If you would rather edit the files yourself, these are the lines. The panel
sees them and shows the option as set by hand, and leaves them alone:

```lua
-- ~/.config/hypr/bindings.lua
o.rebind("SUPER + SHIFT + RETURN", "Disposable browser (VM)", os.getenv("HOME") .. "/.config/omarchy/plugins/jampick.dispvm/bin/dispvm launch")
o.bind("SUPER + CTRL + SHIFT + RETURN", "Disposable VM panel", { panel = "jampick.dispvm" })

-- ~/.config/hypr/hyprland.lua
dofile(os.getenv("HOME") .. "/.config/omarchy/plugins/jampick.dispvm/hypr/dispvm.lua")
```

`dispvm launch` uses whatever the panel last set (browser, VPN on or off,
location); `--vpn`, `--no-vpn` and `-e chromium|firefox|tor` override it for
one launch.

## Uninstall

Close the VM windows first, then turn off Keys, Coloured borders and Default
browser, so the blocks come out of your Hyprland config and your old browser
is the default again, and remove the rest:

```bash
~/.config/omarchy/plugins/jampick.dispvm/bin/dispvm keys off
~/.config/omarchy/plugins/jampick.dispvm/bin/dispvm borders off
~/.config/omarchy/plugins/jampick.dispvm/bin/dispvm default-browser off
omarchy plugin disable jampick.dispvm
podman rm -f $(podman ps -aq --filter label=org.omarchy.plugin=jampick.dispvm)
podman network rm $(podman network ls -q --filter label=org.omarchy.plugin=jampick.dispvm)
podman rmi localhost/dispvm-browser localhost/dispvm-tor-browser localhost/dispvm-proxy \
    localhost/dispvm-vpn localhost/dispvm-openvpn localhost/dispvm-tor
rm -rf ~/.config/dispvm ~/.config/omarchy/plugins/jampick.dispvm
```

If you forget, the borders block skips itself once the plugin is gone, and
the keys block only binds a key that no longer does anything; delete the
marked lines whenever you like. Lines you added by hand are yours to remove.
`dispvm setup` installed podman, krun and waypipe as normal packages; remove
them with pacman if nothing else uses them.

## Panel keys

`j`/`k` or arrows move, Enter or Space acts on the row, `h`/`l` change the
browser or provider and step in and out of the location picker. `n` starts a
browser, `v` turns the VPN on or off, `a` adds your own VPN, `b` switches
browser, `p` opens the location picker, `/` filters it, `x` closes the VM under
the cursor, Esc goes back or closes.

Bar icon: left click opens the panel, right click starts a browser, middle
click refreshes.

## Command line

```
dispvm launch [--vpn|--no-vpn] [-e chromium|firefox|tor] [URL|FILE]
dispvm list | stop ID|all | status | doctor | theme | gc | warm
dispvm setup | build
dispvm settings | set engine|vpn|provider|ramMib|cpus VALUE
dispvm vpn providers [--fresh] | status | locations | pick
dispvm vpn select --random | GROUP --random | GROUP | GROUP ITEM
dispvm vpn add [PATH...]
dispvm vpn option KEY VALUE | import [ARGS]
dispvm keys on|off|status [--json]
dispvm borders on|off|status [--json]
dispvm default-browser on|off|status [--json]
```

`dispvm vpn pick` prints where the next launch would go. Settings live in
`~/.config/dispvm/settings.json`. Started without a terminal, the launcher logs
to `$XDG_RUNTIME_DIR/dispvm.log`, one line per stage with the time since the
launch began, and shows a notification
with the reason if it fails. `dispvm status` has the launches still starting
under `starting`, with their stage.

## Nothing unbounded reaches the shell

A provider can be any program, its location list can come from a VPN service
over the network, and the bar's shell process is long-lived. Every command the
panel runs goes through `bin/dispvm-run`, which caps stdout and stderr at 64 KiB
(256 KiB for providers) in a separate process. `Model.js` then checks every
field's type and size before anything is shown, and all text is drawn as plain
text, so a server name shaped like markup stays text.

## Tests

```bash
node test/model.test.js     # parsing and bounds, with real Proton output in test/fixtures
bash test/run.test.sh       # output cap, settings, locations, setup, providers, vpn add, keys, borders, default browser, launch stages, local files
```

`run.test.sh` puts a fake `podman` first on `PATH`, so it can never touch real
containers, and a fake Proton provider that is never signed in, so it gives the
same answers on a machine with or without Proton. The setup test runs with a
fake `sudo` and `pacman` and checks that only the missing packages are asked
for, and nothing without a terminal. `test/look-panel.sh` draws the panel's
content for a screenshot; run it inside a headless compositor (instructions at
the top of the file). That is where `preview.png` comes from.

## Layout

```
manifest.json         plugin and bar widget declaration
Panel.qml             bar button, panel, cursor model, rows
Service.qml           runs bin/dispvm, keeps the last good status
Model.js              pure parsing and formatting (Node-testable)
i18n/en.json          strings
bin/dispvm            launcher, networks, exits, settings, provider dispatch, setup
bin/dispvm-run        output cap between commands and the shell
bin/dispvm-browser    what a link runs when Default browser is on
providers/README.md   the provider contract
providers/proton/     Proton through its installed library
providers/wireguard/  WireGuard config files
providers/openvpn/    OpenVPN config files
image/browser/        browser image, start script, Chromium and Firefox policies
image/tor-browser/    Tor Browser from torproject.org, signature checked
image/proxy/          open exit (squid) and the window relay (socat)
image/vpn/            VPN exit for WireGuard (wireproxy)
image/openvpn/        VPN exit for OpenVPN (openvpn, tinyproxy, nftables)
image/tor/            tor exit (tor)
hypr/dispvm.lua       border colours
tools/                for maintainers: refresh-base-images
```

The first version of this was a set of scripts with a different layout. It is
in the git history (the first commit) and no longer in the tree.

## Not done yet

- Only English strings so far.
- There is no "kept profile" mode. The prototype had one (`[KEEP name]`, blue
  border); this plugin is disposable only.
- Tor windows start a fresh tor every time and so pick new entry guards each
  time. Keeping guards between windows would mean keeping state, which this
  plugin avoids; I have not settled how to do it well.
- Proton certificates are not renewed inside an open window.
- It has been on my own bar since December 2026, but nobody else has used it yet.
