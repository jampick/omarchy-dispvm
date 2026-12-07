#!/usr/bin/env bash
# Tests that need only bash, jq and coreutils: the output cap, the settings,
# the theme colour, saved and random locations, setup, and the WireGuard and
# OpenVPN file providers. No podman, no VM, no sudo: fakes stand in for them.
here="$(cd "$(dirname "$0")/.." && pwd)"
run="$here/bin/dispvm-run"; dispvm="$here/bin/dispvm"; wg="$here/providers/wireguard/provider"; ovpn="$here/providers/openvpn/provider"
fail=0
eq() { if [ "$2" = "$3" ]; then echo "ok   $1 = $2"; else echo "FAIL $1"; echo "  got  $2"; echo "  want $3"; fail=$((fail + 1)); fi; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
# Never the real desktop: without these, a test of the file picker could open
# one on the screen of whoever runs the tests.
unset WAYLAND_DISPLAY DISPLAY
export XDG_CONFIG_HOME="$tmp/config" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run"
mkdir -p "$HOME/.local/state/omarchy/current/theme" "$XDG_RUNTIME_DIR"
theme="$HOME/.local/state/omarchy/current/theme"
# No shell to ping, and a podman that knows no containers: these tests must
# never touch the real exits or VMs.
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/omarchy-shell"
printf '#!/bin/sh\necho "$*" >> "%s"; exit 1\n' "$tmp/podman.log" > "$tmp/bin/podman"
chmod +x "$tmp/bin/omarchy-shell" "$tmp/bin/podman"

# --- output cap ---
eq 'cap passes small output' "$(bash "$run" printf 'a b')" 'a b'
eq 'cap stdout' "$(bash "$run" bash -c 'yes A | head -c 500000' | wc -c)" 65536
eq 'cap stderr' "$(bash "$run" bash -c 'yes B | head -c 500000 >&2' 2>&1 >/dev/null | wc -c)" 65536
eq 'cap is overridable' "$(DISPVM_MAX_BYTES=100 bash "$run" bash -c 'yes | head -c 5000' | wc -c)" 100
bash "$run" bash -c 'exit 3'; eq 'exit code survives' "$?" 3
bash "$run" bash -c 'yes | head -c 500000' >/dev/null 2>&1; eq 'truncation is non-zero' "$([ $? -ne 0 ] && echo yes)" yes

# A stand-in for Proton that is never ready, in the user's provider folder,
# which is checked before the plugin's own: the tests must not depend on
# whether this machine has Proton signed in.
mkdir -p "$XDG_CONFIG_HOME/dispvm/providers/proton"
cat > "$XDG_CONFIG_HOME/dispvm/providers/proton/provider" <<'EOF2'
#!/bin/sh
case "$1" in
  describe) echo '{"contract":1,"name":"Fake Proton","order":10,"exit":"wireguard","fastest":true,"options":[{"key":"netshield","type":"choice","default":"2","choices":[{"value":"0"},{"value":"1"},{"value":"2"}]}]}' ;;
  status) echo '{"ok":false,"ready":false,"reason":"signed-out","message":"not signed in"}' ;;
  refresh) echo "{\"ok\":true,\"changed\":$([ "$DISPVM_OPT_NETSHIELD" = 0 ] && echo true || echo false)}" ;;
  *) echo '{"ok":false,"reason":"usage"}'; exit 1 ;;
esac
EOF2
chmod +x "$XDG_CONFIG_HOME/dispvm/providers/proton/provider"

# --- settings ---
eq 'default settings' "$("$dispvm" settings | jq -c '{engine, vpn, provider}')" '{"engine":"chromium","vpn":false,"provider":"auto"}'
eq 'three providers, user one first in order' "$("$dispvm" vpn providers --fresh | jq -c 'map(.id)')" '["proton","wireguard","openvpn"]'
eq 'user provider overrides the built-in one' "$("$dispvm" vpn providers | jq -r '.[0].name')" 'Fake Proton'
eq 'nothing ready: auto picks one you can set up here' "$("$dispvm" status | jq -r .provider)" wireguard
eq 'doctor says nothing about any VPN' "$("$dispvm" doctor | jq -c 'keys')" '["images","krun","kvm","podman","ready","secctx","tor","tun","waypipe"]'
"$dispvm" set engine firefox; "$dispvm" set vpn true
eq 'set engine and vpn' "$("$dispvm" settings | jq -c '{engine, vpn}')" '{"engine":"firefox","vpn":true}'
"$dispvm" set engine lynx 2>/dev/null; eq 'bad engine refused' "$?" 1
"$dispvm" set engine tor; eq 'tor is an engine' "$("$dispvm" settings | jq -r .engine)" tor
"$dispvm" set vpn yes 2>/dev/null; eq 'bad vpn refused' "$?" 1
"$dispvm" set provider ../../bin 2>/dev/null; eq 'bad provider refused' "$?" 1
"$dispvm" set provider wireguard; eq 'real provider accepted' "$("$dispvm" settings | jq -r .provider)" wireguard
"$dispvm" set provider auto; eq 'auto accepted' "$("$dispvm" settings | jq -r .provider)" auto
"$dispvm" set ramMib 99999999 2>/dev/null; eq 'silly ram refused' "$?" 1
echo 'not json' > "$XDG_CONFIG_HOME/dispvm/settings.json"
eq 'broken settings fall back to defaults' "$("$dispvm" settings | jq -r .engine)" chromium

# --- theme ---
echo "48,36,25" > "$theme/chromium.theme"; printf 'mode = "dark"\nbackground = "#302419"\n' > "$theme/colors.toml"
eq 'theme from chromium.theme' "$("$dispvm" theme)" '{"color":"#302419","scheme":"dark"}'
echo "300,0,0" > "$theme/chromium.theme"
eq 'out of range falls back to colors.toml' "$("$dispvm" theme | jq -r .color)" '#302419'
echo '$(touch /tmp/x)' > "$theme/chromium.theme"; printf 'mode = "light"\nbackground = "red; rm"\n' > "$theme/colors.toml"
eq 'junk gives no colour' "$("$dispvm" theme)" '{"color":"","scheme":"light"}'
rm -f "$theme"/*; touch "$theme/light.mode"
eq 'light.mode means light' "$("$dispvm" theme | jq -r .scheme)" light

# --- launcher input checks (fail before touching podman) ---
"$dispvm" launch -e lynx </dev/null >/dev/null 2>&1; eq 'launch refuses a bad engine' "$?" 1
"$dispvm" launch 'file:///etc/passwd' 2>/dev/null; eq 'launch refuses a non-web URL' "$?" 1
"$dispvm" stop '../x' 2>/dev/null; eq 'stop refuses a bad id' "$?" 1

# --- WireGuard file provider ---
eq 'no configs yet' "$("$wg" status | jq -r .reason)" no-configs
mkdir -p "$tmp/in/mullvad"
K=$(head -c32 /dev/urandom | base64); P=$(head -c32 /dev/urandom | base64)
printf '# Name = Stockholm 1\n[Interface]\nPrivateKey = %s\nAddress = 10.64.1.2/32\nDNS = 10.64.0.1\nPostUp = touch /tmp/pwned\n[Peer]\nPublicKey = %s\nAllowedIPs = 0.0.0.0/0\nEndpoint = 192.0.2.1:51820\n' "$K" "$P" > "$tmp/in/mullvad/se-sto-wg-001.conf"
printf '[Interface]\nPrivateKey = %s\nAddress = 10.0.0.2/32\n[Peer]\nPublicKey = %s\nEndpoint = vpn.example.org:51820\nAllowedIPs = 0.0.0.0/0\n' "$K" "$P" > "$tmp/in/home.conf"
echo junk > "$tmp/in/mullvad/junk.conf"
(cd "$tmp/in" && bsdtar -a -cf "$tmp/in/airvpn.zip" mullvad/se-sto-wg-001.conf home.conf)
"$wg" import "$tmp/in/mullvad" "$tmp/in/home.conf" "$tmp/in/airvpn.zip" >/dev/null
eq 'imports a folder, a file and a zip' "$("$wg" locations | jq -c '[.groups[] | .id + ":" + ([.items[].id] | join(","))]')" '["files:home","airvpn:se-sto-wg-001,home","mullvad:se-sto-wg-001"]'
eq 'name from a comment' "$("$wg" locations | jq -r '.groups[] | select(.id == "mullvad") | .items[0].name')" 'Stockholm 1'
eq 'imported files are mode 600' "$(stat -c %a "$XDG_CONFIG_HOME/dispvm/wireguard/mullvad/se-sto-wg-001.conf")" 600
mkdir -m 700 "$tmp/ex"
DISPVM_EXIT_DIR="$tmp/ex" "$wg" select mullvad se-sto-wg-001 >/dev/null
eq 'select writes wg.conf mode 600' "$(stat -c %a "$tmp/ex/wg.conf")" 600
eq 'PostUp and comments are dropped' "$(grep -cE 'PostUp|^#' "$tmp/ex/wg.conf")" 0
eq 'select output has no key' "$(DISPVM_EXIT_DIR="$tmp/ex" "$wg" select mullvad se-sto-wg-001 | grep -c PrivateKey)" 0
DISPVM_EXIT_DIR="$tmp/ex" "$wg" select files home >/dev/null
eq 'no DNS gets one, inside the tunnel' "$(grep -c '^DNS = 9.9.9.9' "$tmp/ex/wg.conf")" 1
eq 'path in a name refused' "$(DISPVM_EXIT_DIR="$tmp/ex" "$wg" select files ../../etc | jq -r .reason)" usage
eq 'auto picks the first ready provider' "$("$dispvm" status | jq -r .provider)" wireguard
eq 'select saves the choice' "$("$dispvm" vpn select mullvad se-sto-wg-001 | jq -c '{provider, mode, label}')" '{"provider":"wireguard","mode":"item","label":"Stockholm 1, mullvad"}'
eq 'the choice is a setting' "$("$dispvm" settings | jq -c '.locations.wireguard | {mode, group, item}')" '{"mode":"item","group":"mullvad","item":"se-sto-wg-001"}'
eq 'and in the status' "$("$dispvm" status | jq -r .location.itemName)" 'Stockholm 1'
eq 'the next launch goes there' "$("$dispvm" vpn pick | jq -c '{group, item}')" '{"group":"mullvad","item":"se-sto-wg-001"}'
eq 'failed select keeps its reason' "$("$dispvm" vpn select files nope 2>/dev/null | jq -r .reason)" no-server
eq 'and leaves the saved choice alone' "$("$dispvm" settings | jq -r .locations.wireguard.item)" se-sto-wg-001
"$dispvm" vpn select mullvad >/dev/null 2>&1; eq 'no fastest for config files' "$?" 1
"$dispvm" vpn select airvpn --random >/dev/null
eq 'random in a folder' "$("$dispvm" settings | jq -c '.locations.wireguard | {mode, group}')" '{"mode":"group","group":"airvpn"}'
eq 'random in a folder stays in it' "$(for _ in $(seq 12); do "$dispvm" vpn pick | jq -r .group; done | sort -u)" airvpn
"$dispvm" vpn select --random >/dev/null
eq 'random anywhere is saved as random' "$("$dispvm" settings | jq -c .locations.wireguard)" '{"mode":"random"}'
eq 'random anywhere reaches every config' "$(for _ in $(seq 40); do "$dispvm" vpn pick | jq -r '.group + "/" + .item'; done | sort -u | tr '\n' ' ')" 'airvpn/home airvpn/se-sto-wg-001 files/home mullvad/se-sto-wg-001 '

# --- random skips busy servers ---
mkdir -p "$XDG_CONFIG_HOME/dispvm/providers/busy"
cat > "$XDG_CONFIG_HOME/dispvm/providers/busy/provider" <<'EOF2'
#!/bin/sh
case "$1" in
  describe) echo '{"contract":1,"name":"Busy","order":5,"exit":"wireguard","fastest":true,"tunnel":"per-window"}' ;;
  status) echo '{"ok":true,"ready":true}' ;;
  locations) echo '{"ok":true,"groups":[{"id":"AA","name":"A","items":[{"id":"full","name":"Full","load":97},{"id":"calm","name":"Calm","load":20}]},{"id":"BB","name":"B","load":95,"items":[]},{"id":"CC","name":"C","items":[{"id":"x","name":"X"}]}]}' ;;
  *) echo '{"ok":false,"reason":"usage"}'; exit 1 ;;
esac
EOF2
chmod +x "$XDG_CONFIG_HOME/dispvm/providers/busy/provider"
"$dispvm" set provider busy; "$dispvm" vpn select --random >/dev/null
eq 'random never lands on a server above 90% load' "$(for _ in $(seq 40); do "$dispvm" vpn pick | jq -r '.group + "/" + .item'; done | sort -u | tr '\n' ' ')" 'AA/calm CC/x '
"$dispvm" vpn select AA >/dev/null; eq 'fastest where the provider has it' "$("$dispvm" vpn pick | jq -c '{group, item}')" '{"group":"AA","item":""}'
eq 'per-window tunnels are declared' "$("$dispvm" vpn providers | jq -r '.[] | select(.id == "busy") | .tunnel')" per-window
rm -rf "$XDG_CONFIG_HOME/dispvm/providers/busy"; "$dispvm" set provider auto

# --- the last pick from before locations were a setting ---
old="$tmp/oldconf"; mkdir -p "$old/dispvm/vpn"
echo '{"provider":"wireguard","exit":"wireguard","group":"mullvad","item":"se-sto-wg-001","label":"Stockholm 1"}' > "$old/dispvm/vpn/active.json"
cp -r "$XDG_CONFIG_HOME/dispvm/wireguard" "$old/dispvm/"; echo '{"provider":"wireguard"}' > "$old/dispvm/settings.json"
eq 'an old active.json becomes the saved choice' "$(XDG_CONFIG_HOME="$old" "$dispvm" status | jq -c '.location | {mode, item, itemName}')" '{"mode":"item","item":"se-sto-wg-001","itemName":"Stockholm 1"}'

# --- provider options ---
"$dispvm" set provider proton
"$dispvm" vpn option netshield 7 >/dev/null 2>&1; eq 'undeclared option value refused' "$?" 1
"$dispvm" vpn option colour 1 >/dev/null 2>&1; eq 'undeclared option refused' "$?" 1
: > "$tmp/podman.log"
eq 'declared option accepted' "$("$dispvm" vpn option netshield 0 | jq -c .)" '{"ok":true,"key":"netshield","value":"0"}'
eq 'an option never restarts an exit' "$(grep -sE '^(run|rm|restart|start|stop)' "$tmp/podman.log" | wc -l)" 0
eq 'option saved per provider' "$("$dispvm" settings | jq -c .providerOptions)" '{"proton":{"netshield":"0"}}'
"$dispvm" set provider auto

# --- OpenVPN file provider ---
printf 'client\ndev tun\nproto udp\nremote vpn.example.org 1194\nauth-user-pass\n<ca>\nx\n</ca>\n' > "$tmp/in/a.ovpn"
printf 'client\nremote vpn.example.org 1194\nca ca.crt\n' > "$tmp/in/b.ovpn"
"$ovpn" import "$tmp/in/a.ovpn" "$tmp/in/b.ovpn" >/dev/null
eq 'two ovpn locations' "$("$ovpn" locations | jq -c '[.groups[0].items[].id]')" '["a","b"]'
eq 'file references refused' "$(DISPVM_EXIT_DIR="$tmp/ex" "$ovpn" select files b | jq -r .reason)" not-inline
eq 'auth-user-pass without auth.txt refused' "$(DISPVM_EXIT_DIR="$tmp/ex" "$ovpn" select files a | jq -r .reason)" no-auth
printf 'someone\nsecret-pass\n' > "$XDG_CONFIG_HOME/dispvm/openvpn/auth.txt"; chmod 600 "$XDG_CONFIG_HOME/dispvm/openvpn/auth.txt"
out="$(DISPVM_EXIT_DIR="$tmp/ex" "$ovpn" select files a)"
eq 'select with auth' "$(echo "$out" | jq -r .ok)" true
eq 'the password is never printed' "$(echo "$out" | grep -c secret-pass)" 0
eq 'auth.txt copied mode 600' "$(stat -c %a "$tmp/ex/auth.txt")" 600

# --- bring your own VPN: dispvm vpn add ---
# A config dir of its own, so what the provider tests above added is not in
# the way. Made-up keys, and endpoints in 192.0.2.0/24, which goes nowhere.
byo="$tmp/byo"; mkdir -p "$byo/dispvm/providers" "$tmp/add/mullvad" "$tmp/add/both/inner"
cp -r "$XDG_CONFIG_HOME/dispvm/providers/proton" "$byo/dispvm/providers/"
add() { XDG_CONFIG_HOME="$byo" "$dispvm" vpn add "$@"; }
st() { XDG_CONFIG_HOME="$byo" "$dispvm" status | jq -c "$1"; }
wgconf() { printf '[Interface]\nPrivateKey = %s\nAddress = 10.64.1.2/32\n[Peer]\nPublicKey = %s\nEndpoint = 192.0.2.%s:51820\nAllowedIPs = 0.0.0.0/0\n' "$K" "$P" "$1"; }
wgconf 1 > "$tmp/add/home.txt"                 # WireGuard, whatever the name says
printf 'client\nremote 192.0.2.9 1194\n<ca>\nx\n</ca>\n' > "$tmp/add/office.conf"   # OpenVPN, named .conf
wgconf 2 > "$tmp/add/mullvad/se-sto.conf"; wgconf 3 > "$tmp/add/mullvad/se-got.conf"; echo 'see the website' > "$tmp/add/mullvad/README.txt"
wgconf 4 > "$tmp/add/both/inner/de.conf"; printf 'client\nremote 192.0.2.8 1194\nauth-user-pass\n<ca>\nx\n</ca>\n' > "$tmp/add/both/inner/nl.ovpn"
(cd "$tmp/add/both" && bsdtar -a -cf "$tmp/add/both.zip" inner)
echo "$K" > "$tmp/add/key.txt"
echo 'hello' > "$tmp/add/notes.conf"

out="$(add --json "$tmp/add/home.txt")"
eq 'a WireGuard file is found by its content' "$(echo "$out" | jq -c '{provider, added, location}')" '{"provider":"wireguard","added":{"wireguard":1,"openvpn":0},"location":"home"}'
eq 'and switches provider, location and VPN' "$(st '{p: .provider, set: .settings.provider, vpn: .settings.vpn, mode: .location.mode, item: .location.item}')" '{"p":"wireguard","set":"wireguard","vpn":true,"mode":"item","item":"home"}'
eq 'copied mode 600' "$(stat -c %a "$byo/dispvm/wireguard/home.conf")" 600
eq 'no key in what it prints' "$(add "$tmp/add/home.txt" | grep -c "$K")" 0
eq 'no staging left behind' "$(ls -A "$byo/dispvm" | grep -c '^\.add')" 0
out="$(add --json "$tmp/add/office.conf")"
eq 'an OpenVPN file named .conf goes to OpenVPN' "$(echo "$out" | jq -c '{provider, added, needsAuth}')" '{"provider":"openvpn","added":{"wireguard":0,"openvpn":1},"needsAuth":false}'
eq 'and OpenVPN is now the provider' "$(st '[.provider, .location.item] | join("/")')" '"openvpn/office"'
out="$(add --json "$tmp/add/mullvad")"
eq 'a folder is a group, and Random in it' "$(echo "$out" | jq -c '{provider, location, mode}')" '{"provider":"wireguard","location":"Random in mullvad","mode":"group"}'
eq 'only the configs in it' "$(ls "$byo/dispvm/wireguard/mullvad" | tr '\n' ' ')" 'se-got.conf se-sto.conf '
out="$(add --json "$tmp/add/both.zip")"
eq 'a zip with both: WireGuard first' "$(echo "$out" | jq -c '{provider, added, location}')" '{"provider":"wireguard","added":{"wireguard":1,"openvpn":1},"location":"de, both"}'
eq 'and the OpenVPN one is there too' "$(ls "$byo/dispvm/openvpn/both")" nl.ovpn
eq 'no password asked while WireGuard is in use' "$(echo "$out" | jq .needsAuth)" false
out="$(add --json "$tmp/add/key.txt")"; rc=$?
eq 'a lone key is refused' "$rc/$(echo "$out" | jq -r .reason)" 1/key-only
eq 'saying where to get a config' "$(echo "$out" | jq -r .message | grep -c "VPN's website")" 1
eq 'and not printing it' "$(echo "$out" | grep -c "$K")" 0
out="$(add --json "$tmp/add/notes.conf")"; rc=$?
eq 'junk is refused with what was expected' "$rc/$(echo "$out" | jq -r .reason)/$(echo "$out" | jq -r .message | grep -c 'Expected a WireGuard config')" 1/not-vpn/1
eq 'refusing changes nothing' "$(st '.provider')" '"wireguard"'

# OpenVPN passwords: asked only when a config wants one and none is saved.
mkdir -p "$tmp/add/corp"; printf 'client\nremote 192.0.2.7 1194\nauth-user-pass\n<ca>\nx\n</ca>\n' > "$tmp/add/corp/ams.ovpn"
eq 'auth-user-pass and no auth.txt: ask' "$(add --json "$tmp/add/corp" | jq -c '{provider, needsAuth, authGroup}')" '{"provider":"openvpn","needsAuth":true,"authGroup":"corp"}'
printf 'someone\nsecret-pass\n' > "$byo/dispvm/openvpn/corp/auth.txt"
eq 'with an auth.txt: do not ask' "$(add --json "$tmp/add/corp" | jq .needsAuth)" false
eq 'no auth-user-pass: do not ask' "$(add --json "$tmp/add/office.conf" | jq .needsAuth)" false
out="$(script -qec "env XDG_CONFIG_HOME='$byo' bash '$dispvm' vpn add '$tmp/add/both.zip'" /dev/null < /dev/null | tr -d '\r')"
eq 'a terminal is not asked for a password WireGuard does not need' "$(echo "$out" | grep -c 'username')" 0
rm -f "$byo/dispvm/openvpn/corp/auth.txt"
out="$( { sleep 1; printf 'someone\n'; sleep 0.5; printf 'secret-pass\n'; sleep 1; } | script -qec "env XDG_CONFIG_HOME='$byo' bash '$dispvm' vpn add '$tmp/add/corp'" /dev/null | tr -d '\r')"
eq 'in a terminal it asks once' "$(echo "$out" | grep -c 'OpenVPN password')" 1
eq 'the password is not echoed' "$(echo "$out" | grep -c secret-pass)" 0
eq 'and saves it mode 600' "$(stat -c %a "$byo/dispvm/openvpn/corp/auth.txt")" 600

# The file picker (a fake one) and the terminal prompt.
picker="$tmp/bin/omarchy-file-select"
printf '#!/bin/sh\nprintf "%%s\\n" "%s" "%s"\n' "$tmp/add/mullvad/se-sto.conf" "$tmp/add/mullvad/se-got.conf" > "$picker"; chmod +x "$picker"
eq 'files picked together stand for their folder' "$(WAYLAND_DISPLAY=fake add --json | jq -c '{provider, location}')" '{"provider":"wireguard","location":"Random in mullvad"}'
printf '#!/bin/sh\nexit 1\n' > "$picker"
eq 'closing the picker changes nothing' "$(WAYLAND_DISPLAY=fake add --json | jq -r .reason)" cancelled
printf '#!/bin/sh\nexit 2\n' > "$picker"
eq 'a picker that fails sends the panel to a terminal' "$(WAYLAND_DISPLAY=fake add --json </dev/null | jq -r .reason)" needs-terminal
rm -f "$picker"
eq 'no display and no terminal: the same' "$(add --json </dev/null | jq -r .reason)" needs-terminal
P2=$(head -c32 /dev/urandom | base64)
paste="$(printf '# Name = Paste test\n[Interface]\nPrivateKey = %s\nAddress = 10.0.0.9/32\n[Peer]\nPublicKey = %s\nEndpoint = 192.0.2.5:51820\nAllowedIPs = 0.0.0.0/0' "$K" "$P2")"
out="$( { sleep 1; printf '%s\n\004' "$paste"; sleep 1; } | script -qec "env XDG_CONFIG_HOME='$byo' bash '$dispvm' vpn add" /dev/null | tr -d '\r')"
eq 'a pasted WireGuard config is added without a name question' "$(st '[.provider, .location.item, .location.itemName] | join("/")')" '"wireguard/Paste-test/Paste test"'
eq 'and never shown' "$(echo "$out" | grep -c "$K")" 0
eq 'saved mode 600' "$(stat -c %a "$byo/dispvm/wireguard/Paste-test.conf")" 600
out="$( { sleep 1; printf '%s\n\004' "$K"; sleep 1; } | script -qec "env XDG_CONFIG_HOME='$byo' bash '$dispvm' vpn add" /dev/null | tr -d '\r')"
eq 'a pasted key alone is explained' "$(echo "$out" | grep -c 'private key on its own')" 1
eq 'and not shown either' "$(echo "$out" | grep -c "$K")" 0
cp "$tmp/add/home.txt" "$tmp/add/work.conf"
eq 'dispvm vpn import adds through the current provider' "$(XDG_CONFIG_HOME="$byo" "$dispvm" vpn import "$tmp/add/work.conf")" 'added files/work'

# --- setup: installs only what is missing, through sudo, in a terminal ---
# A PATH with just what dispvm needs, plus fakes: podman (logs builds),
# sudo (logs, then runs the command) and pacman (logs). No krun, no waypipe.
min="$tmp/minbin"; mkdir -p "$min"
for c in bash env jq md5sum cut sed grep date stat mkdir mktemp mv rm cat head tr id basename dirname readlink awk sort seq od chmod ls flock shuf printf sleep; do
    p="$(command -v "$c")" && ln -sf "$p" "$min/$c"
done
cat > "$min/podman" <<EOF2
#!/bin/sh
echo "podman \$*" >> "$tmp/setup.log"; [ "\$1" = build ]
EOF2
printf '#!/bin/sh\necho "sudo $*" >> "%s"; exec "$@"\n' "$tmp/setup.log" > "$min/sudo"
printf '#!/bin/sh\necho "pacman $*" >> "%s"\n' "$tmp/setup.log" > "$min/pacman"
chmod +x "$min/podman" "$min/sudo" "$min/pacman"
PATH="$min" "$min/bash" "$dispvm" setup </dev/null >/dev/null 2>&1; eq 'setup without a terminal refuses to ask for a password' "$?" 1
eq 'and installs nothing' "$(grep -s pacman "$tmp/setup.log" | wc -l)" 0
script -qec "env PATH='$min' bash '$dispvm' setup" /dev/null >/dev/null 2>&1
eq 'setup installs what is missing with sudo pacman --needed' "$(grep '^sudo' "$tmp/setup.log")" 'sudo pacman -S --needed krun waypipe'
eq 'then builds every image' "$(grep -c '^podman build' "$tmp/setup.log")" 6

echo
if [ "$fail" -eq 0 ]; then echo "ALL PASS"; else echo "$fail FAILED"; exit 1; fi
