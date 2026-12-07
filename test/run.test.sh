#!/usr/bin/env bash
# Tests that need only bash, jq and coreutils: the output cap, the settings,
# the theme colour, saved and random locations, setup, and the WireGuard and
# OpenVPN file providers. No podman, no VM, no sudo: fakes stand in for them.
here="$(cd "$(dirname "$0")/.." && pwd)"
run="$here/bin/dispvm-run"; dispvm="$here/bin/dispvm"; wg="$here/providers/wireguard/provider"; ovpn="$here/providers/openvpn/provider"
fail=0
eq() { if [ "$2" = "$3" ]; then echo "ok   $1 = $2"; else echo "FAIL $1"; echo "  got  $2"; echo "  want $3"; fail=$((fail + 1)); fi; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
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
