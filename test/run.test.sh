#!/usr/bin/env bash
# Tests that need only bash, jq and coreutils: the output cap, the settings,
# the theme colour, saved and random locations, setup, and the WireGuard and
# OpenVPN file providers. No podman, no VM, no sudo: fakes stand in for them.
here="$(cd "$(dirname "$0")/.." && pwd)"
run="$here/bin/dispvm-run"; dispvm="$here/bin/dispvm"; wg="$here/providers/wireguard/provider"; ovpn="$here/providers/openvpn/provider"
fail=0
eq() { if [ "$2" = "$3" ]; then echo "ok   $1 = $2"; else echo "FAIL $1"; echo "  got  $2"; echo "  want $3"; fail=$((fail + 1)); fi; }

tmp=$(mktemp -d); trap '[ -n "${KEEP_TMP:-}" ] || rm -rf "$tmp"' EXIT
# Never the real desktop: without these, a test of the file picker could open
# one on the screen of whoever runs the tests.
unset WAYLAND_DISPLAY DISPLAY
export XDG_CONFIG_HOME="$tmp/config" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run"
# The session may export these pointing into the real home; the default
# browser test writes a desktop entry under XDG_DATA_HOME.
export XDG_DATA_HOME="$tmp/home/.local/share" XDG_STATE_HOME="$tmp/home/.local/state" XDG_CACHE_HOME="$tmp/home/.cache" XDG_DATA_DIRS="$tmp/share"
mkdir -p "$HOME/.local/state/omarchy/current/theme" "$XDG_RUNTIME_DIR"
theme="$HOME/.local/state/omarchy/current/theme"
# No shell to ping, and a podman that knows no containers: these tests must
# never touch the real exits or VMs.
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/omarchy-shell"
# A failed launch notifies; here that goes to a file, never to the desktop.
printf '#!/bin/sh\necho "$*" >> "%s"\n' "$tmp/notify.log" > "$tmp/bin/notify-send"; chmod +x "$tmp/bin/notify-send"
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
eq 'and says so in a notification' "$(grep -c 'engine must be chromium, firefox or tor' "$tmp/notify.log")" 1
"$dispvm" launch 'ftp://example.org/x' 2>/dev/null; eq 'launch refuses a non-web URL' "$?" 1
"$dispvm" launch 'file:///etc' 2>/dev/null; eq 'launch refuses a folder' "$?" 1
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
out="$("$ovpn" import "$tmp/in/a.ovpn" "$tmp/in/b.ovpn")"
eq 'a certificate in a separate file is refused when added' "$(echo "$out" | grep -c '^skipped b.ovpn: line 3: ca points at a file (ca.crt)')" 1
eq 'one ovpn location' "$("$ovpn" locations | jq -c '[.groups[0].items[].id]')" '["a"]'
# Put there by hand, it is listed, and refused when picked.
cp "$tmp/in/b.ovpn" "$XDG_CONFIG_HOME/dispvm/openvpn/b.ovpn"
eq 'file references refused when picked' "$(DISPVM_EXIT_DIR="$tmp/ex" "$ovpn" select files b | jq -r .reason)" not-inline
eq 'and no profile is left for the exit' "$(ls -A "$tmp/ex" | grep -c 'ovpn\|why')" 0
rm "$XDG_CONFIG_HOME/dispvm/openvpn/b.ovpn"
eq 'auth-user-pass without auth.txt refused' "$(DISPVM_EXIT_DIR="$tmp/ex" "$ovpn" select files a | jq -r .reason)" no-auth
printf 'someone\nsecret-pass\n' > "$XDG_CONFIG_HOME/dispvm/openvpn/auth.txt"; chmod 600 "$XDG_CONFIG_HOME/dispvm/openvpn/auth.txt"
out="$(DISPVM_EXIT_DIR="$tmp/ex" "$ovpn" select files a)"
eq 'select with auth' "$(echo "$out" | jq -r .ok)" true
eq 'the password is never printed' "$(echo "$out" | grep -c secret-pass)" 0
eq 'auth.txt copied mode 600' "$(stat -c %a "$tmp/ex/auth.txt")" 600
eq 'the exit gets the checked profile, without what the exit sets itself' "$(tr '\n' '|' < "$tmp/ex/client.ovpn")" 'client|proto udp|remote vpn.example.org 1194|<ca>|x|</ca>|'

# --- OpenVPN profiles: an allowlist, checked when added, picked and started ---
# Profiles shaped like the ones Proton, NordVPN, PIA, Mullvad and an OpenVPN
# Access Server hand out (fake keys), plus some that try to run things.
chk() { awk -f "$here/image/openvpn/ovpn-check.awk" "$1" 2>&1 >/dev/null; }
for f in "$here"/test/fixtures/ovpn/*.ovpn; do
    eq "sample profile passes: $(basename "$f")" "$(chk "$f")" ''
done
eq 'quotes and escapes come out re-quoted' "$(printf 'verify-x509-name "C=US, O=a\\"b" subject\n' > "$tmp/in/q.ovpn"; awk -f "$here/image/openvpn/ovpn-check.awk" "$tmp/in/q.ovpn")" 'verify-x509-name "C=US, O=a\"b" subject'
bad() { # name expected-reason-substring lines...
    local n=$1 want=$2; shift 2
    { printf 'client\nremote vpn.example.org 1194\n'; printf '%s\n' "$@"; printf '<ca>\nx\n</ca>\n'; } > "$tmp/in/bad.ovpn"
    got="$(chk "$tmp/in/bad.ovpn")"
    eq "refused: $n" "$(printf '%s' "$got" | grep -cF -- "$want")" 1
}
bad 'up' $'not-allowed\tline 3: up is not accepted' 'up /bin/sh'
bad 'script-security 3' 'line 3: script-security is not accepted' 'script-security 3'
bad 'plugin' 'line 3: plugin is not accepted' 'plugin /usr/lib/openvpn/plugins/x.so'
bad 'management' 'line 3: management is not accepted' 'management 0.0.0.0 7505'
bad 'auth-user-pass /etc/shadow' 'auth-user-pass names a file (/etc/shadow)' 'auth-user-pass /etc/shadow'
bad 'config other.ovpn' 'line 3: config is not accepted' 'config other.ovpn'
bad 'cd' 'line 3: cd is not accepted' 'cd /etc'
bad 'up after leading spaces and tabs' 'line 3: up is not accepted' $' \t  up /bin/sh'
bad 'a quoted up' 'line 3: up is not accepted' '"up" /bin/sh'
bad 'an unknown directive' 'line 3: frobnicate is not on the list' 'frobnicate yes'
bad '--up' 'line 3: --up is not on the list' '--up /bin/sh'
bad 'a tap device' 'only tun devices' 'dev tap0'
bad 'a block that is not a certificate' 'the <connection> block is not accepted' '<connection>' 'remote x' '</connection>'
bad 'a block closed early to hide a line' 'unexpected </ca>x inside <ca>' '<ca>' '</ca>x' 'up /bin/sh' '</ca>'
bad 'a static challenge' 'static-challenge asks for a one-time code' 'static-challenge "Code" 1'
eq "Proton's DNS hook is dropped, not run" "$(awk -f "$here/image/openvpn/ovpn-check.awk" "$here/test/fixtures/ovpn/proton.ovpn" | grep -cE '^(script-security|up|down|setenv|dev|auth-user-pass|resolv-retry)( |$)')" 0
bad 'up with another script' 'line 3: up is not accepted' 'up /etc/openvpn/update-resolv-conf.sh'
bad 'down with another script' 'line 3: down is not accepted' 'down /tmp/x'
bad 'a remote with a shell in it' 'a remote line this plugin cannot read' 'remote $(id) 1194'
printf 'client\nremote x 1194\n<ca>\nx\n' > "$tmp/in/bad.ovpn"
eq 'refused: a block left open' "$(chk "$tmp/in/bad.ovpn" | grep -c 'the <ca> block is not closed')" 1
eq 'a refused profile prints nothing on stdout' "$(awk -f "$here/image/openvpn/ovpn-check.awk" "$tmp/in/bad.ovpn" 2>/dev/null | wc -c)" 0
printf 'client\nremote vpn.example.org 1194\nscript-security 2\nup /tmp/x.sh\n<ca>\nx\n</ca>\n' > "$tmp/in/up.ovpn"
eq 'import names the directive' "$("$ovpn" import "$tmp/in/up.ovpn")" 'skipped up.ovpn: line 4: up is not accepted in a profile. The plugin sets what the exit runs, where it logs and which files it reads; delete that line'
eq 'and does not keep it' "$([ -e "$XDG_CONFIG_HOME/dispvm/openvpn/up.ovpn" ] && echo kept || echo gone)" gone
cp "$tmp/in/up.ovpn" "$XDG_CONFIG_HOME/dispvm/openvpn/up.ovpn"
mkdir -p "$tmp/ex2"
out="$(DISPVM_EXIT_DIR="$tmp/ex2" "$ovpn" select files up)"
eq 'picked anyway (put there by hand): refused, naming it' "$(echo "$out" | jq -r '[.reason, (.message | test("up.ovpn: line 4: up is not accepted"))] | join(" ")')" 'not-allowed true'
eq 'and no profile is left for the exit' "$(ls -A "$tmp/ex2" | wc -l)" 0
rm "$XDG_CONFIG_HOME/dispvm/openvpn/up.ovpn"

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
printf 'client\nremote 192.0.2.6 1194\nplugin /tmp/x.so\n<ca>\nx\n</ca>\n' > "$tmp/add/evil.ovpn"
out="$(add --json "$tmp/add/evil.ovpn")"; rc=$?
eq 'vpn add refuses a profile with a directive off the list, and says which' "$rc/$(echo "$out" | jq -r '.reason, (.notes[] | test("evil.ovpn: line 3: plugin is not accepted"))' | tr '\n' ' ')" '1/nothing-added true '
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

# --- Keys and Coloured borders: marked blocks in ~/.config/hypr ---
# HOME and XDG_CONFIG_HOME are the temporary ones, so this is never the real
# ~/.config/hypr. A fake hyprctl logs reloads and answers configerrors from a
# file; it reports an error while bindings.lua holds the word BREAKME.
hy="$XDG_CONFIG_HOME/hypr"; mkdir -p "$hy"
printf -- '-- my bindings\no.bind("SUPER + B", "Browser", "chromium")\n' > "$hy/bindings.lua"
printf -- '-- my hyprland\nrequire("hypr.bindings")\n' > "$hy/hyprland.lua"
cp "$hy/bindings.lua" "$tmp/bindings.orig"; cp "$hy/hyprland.lua" "$tmp/hyprland.orig"
cat > "$tmp/bin/hyprctl" <<EOF2
#!/bin/sh
echo "\$*" >> "$tmp/hyprctl.log"
case "\$*" in
  *configerrors*) if grep -q BREAKME "$hy/bindings.lua"; then echo '["bindings.lua:9: unexpected symbol"]'
                  elif [ -f "$tmp/old-error" ]; then echo '["looknfeel.lua:3: old trouble"]'; else echo '[""]'; fi ;;
esac
EOF2
chmod +x "$tmp/bin/hyprctl"
export HYPRLAND_INSTANCE_SIGNATURE=fake-test-instance
baks() { ls "$hy" | grep -c "^$1.bak\." ; }
eq 'keys are off on a fresh install' "$("$dispvm" keys status)" off
eq 'and so are borders' "$("$dispvm" borders status)" off
eq 'status carries all three' "$("$dispvm" status | jq -c .desktop)" '{"keys":"off","borders":"off","browser":"off"}'
out="$("$dispvm" keys on --json)"
eq 'keys on' "$(jq -c '{ok, state, changed}' <<< "$out")" '{"ok":true,"state":"on","changed":true}'
eq 'one marked block' "$(grep -c '^-- BEGIN jampick.dispvm keys (managed by the Disposable VM panel)$' "$hy/bindings.lua")/$(grep -c '^-- END jampick.dispvm keys$' "$hy/bindings.lua")" 1/1
eq 'rebind for the browser key, bind for the panel' "$(grep -c '^o.rebind("SUPER + SHIFT + RETURN", "Disposable browser (VM)", ".*/bin/dispvm" .. " launch")$' "$hy/bindings.lua")$(grep -c '^o.bind("SUPER + CTRL + SHIFT + RETURN", "Disposable VM panel", { panel = "jampick.dispvm" })$' "$hy/bindings.lua")" 11
eq 'the user lines are still first' "$(head -2 "$hy/bindings.lua")" "$(cat "$tmp/bindings.orig")"
eq 'backed up first' "$(baks bindings.lua)" 1
eq 'the backup is the file as it was' "$(cat "$hy"/bindings.lua.bak.*)" "$(cat "$tmp/bindings.orig")"
eq 'Hyprland reloaded' "$(grep -c '^reload' "$tmp/hyprctl.log")" 1
luac -p "$hy/bindings.lua" 2>/dev/null; eq 'the file is still Lua' "$?" 0
eq 'status says on' "$("$dispvm" keys status)" on
eq 'on twice' "$("$dispvm" keys on --json | jq -c '{ok, changed}')" '{"ok":true,"changed":false}'
eq 'adds no second block' "$(grep -c 'BEGIN jampick.dispvm keys' "$hy/bindings.lua")" 1
eq 'and no second backup' "$(baks bindings.lua)" 1
eq 'keys off' "$("$dispvm" keys off --json | jq -c '{ok, state, changed}')" '{"ok":true,"state":"off","changed":true}'
eq 'gives back the file exactly as it was' "$(cmp -s "$hy/bindings.lua" "$tmp/bindings.orig" && echo same)" same
eq 'backed up again' "$(baks bindings.lua)" 2
eq 'off twice changes nothing' "$("$dispvm" keys off --json | jq -c '{ok, changed}')" '{"ok":true,"changed":false}'

# A block the user moved into the middle of the file comes out cleanly too.
"$dispvm" keys on >/dev/null; printf -- '-- after\n' >> "$hy/bindings.lua"
"$dispvm" keys off >/dev/null
eq 'a block followed by other lines' "$(cat "$hy/bindings.lua")" "$(cat "$tmp/bindings.orig"; echo; echo '-- after')"
cp "$tmp/bindings.orig" "$hy/bindings.lua"

# The owner's own lines, written before this option existed.
cat >> "$hy/bindings.lua" <<'EOF2'

-- Disposable VM plugin (jampick.dispvm): a browser in a throwaway micro VM, set up from its panel.
-- The normal browser is still on SUPER+SHIFT+B.
o.rebind("SUPER + SHIFT + RETURN", "Disposable browser (VM)", os.getenv("HOME") .. "/.config/omarchy/plugins/jampick.dispvm/bin/dispvm launch")
o.bind("SUPER + CTRL + SHIFT + RETURN", "Disposable VM panel", { panel = "jampick.dispvm" })
EOF2
cp "$hy/bindings.lua" "$tmp/bindings.hand"; n="$(baks bindings.lua)"
eq 'hand-written lines are seen' "$("$dispvm" keys status)" hand
eq 'and reported in status' "$("$dispvm" status | jq -r .desktop.keys)" hand
out="$("$dispvm" keys on)"
eq 'on then only says so' "$(grep -c 'written by hand' <<< "$out")" 1
eq 'and leaves the file alone' "$(cmp -s "$hy/bindings.lua" "$tmp/bindings.hand" && echo same)" same
eq 'without a backup' "$(baks bindings.lua)" "$n"
"$dispvm" keys off >/dev/null
eq 'off leaves hand-written lines alone too' "$(cmp -s "$hy/bindings.lua" "$tmp/bindings.hand" && echo same)" same
{ cat "$tmp/bindings.hand"; for i in $(seq 3000); do echo "o.bind(\"SUPER + F$i\", \"Filler $i\", \"true\")"; done; } > "$hy/bindings.lua"
eq 'and found in a long file too' "$("$dispvm" keys status)" hand
cp "$tmp/bindings.hand" "$hy/bindings.lua"
sed -i 's/^o\./-- o./' "$hy/bindings.lua"
eq 'commented-out lines do not count' "$("$dispvm" keys status)" off
cp "$tmp/bindings.orig" "$hy/bindings.lua"

# Someone else's bind that runs dispvm is not the Keys option set by hand.
printf 'o.bind("SUPER + X", "Close all VMs", "dispvm stop all")\n' >> "$hy/bindings.lua"
eq 'another dispvm bind is not "set by hand"' "$("$dispvm" keys status)" off
cp "$tmp/bindings.orig" "$hy/bindings.lua"
# A block whose END line is gone: refuse rather than drop the rest of the file.
"$dispvm" keys on >/dev/null; sed -i '/^-- END jampick.dispvm keys/d' "$hy/bindings.lua"; printf -- '-- mine, after\n' >> "$hy/bindings.lua"
cp "$hy/bindings.lua" "$tmp/bindings.broken"
out="$("$dispvm" keys off --json)"; rc=$?
eq 'a block without its END is refused' "$rc/$(jq -r .reason <<< "$out")" 1/broken-block
eq 'and the file is left as it was' "$(cmp -s "$hy/bindings.lua" "$tmp/bindings.broken" && echo same)" same
cp "$tmp/bindings.orig" "$hy/bindings.lua"
# Off when off, on a file with no newline at the end: nothing written.
printf -- '-- no newline' > "$hy/hyprland.lua"; n="$(baks hyprland.lua)"
eq 'off when off writes nothing' "$("$dispvm" borders off --json | jq -c '{ok, changed}')/$(baks hyprland.lua)" "{\"ok\":true,\"changed\":false}/$n"
cp "$tmp/hyprland.orig" "$hy/hyprland.lua"

# Hyprland reports an error after the change: the backup goes back.
sed -i '1i -- BREAKME' "$hy/bindings.lua"; cp "$hy/bindings.lua" "$tmp/bindings.break"; : > "$tmp/hyprctl.log"
# BREAKME makes the fake report an error before the change as well as after:
# an old error, which must not undo the change.
eq 'an error that was there before does not undo the change' "$("$dispvm" keys on --json | jq -c '{ok, state}')" '{"ok":true,"state":"on"}'
cp "$tmp/bindings.break" "$hy/bindings.lua"; sed -i '1d' "$hy/bindings.lua"
cat > "$tmp/bin/hyprctl" <<EOF2
#!/bin/sh
echo "\$*" >> "$tmp/hyprctl.log"
case "\$*" in
  *configerrors*) if grep -q 'BEGIN jampick.dispvm' "$hy/bindings.lua"; then echo '["bindings.lua:9: unexpected symbol"]'; else echo '[""]'; fi ;;
esac
EOF2
: > "$tmp/hyprctl.log"
out="$("$dispvm" keys on --json)"; rc=$?
eq 'a new config error fails' "$rc/$(jq -c '{ok, reason, state}' <<< "$out")" '1/{"ok":false,"reason":"config-errors","state":"off"}'
eq 'and names the error' "$(jq -r .message <<< "$out" | grep -c 'unexpected symbol')" 1
eq 'the backup is put back' "$(cmp -s "$hy/bindings.lua" "$tmp/bindings.orig" && echo same)" same
eq 'and Hyprland reloaded twice' "$(grep -c '^reload' "$tmp/hyprctl.log")" 2

# Without a running Hyprland the change is made, for its next start.
out="$(env -u HYPRLAND_INSTANCE_SIGNATURE "$dispvm" keys on)"
eq 'no Hyprland: written, and said so' "$(grep -c 'not running here' <<< "$out")/$("$dispvm" keys status)" 1/on
env -u HYPRLAND_INSTANCE_SIGNATURE "$dispvm" keys off >/dev/null

# bindings.lua kept in a dotfiles folder and linked: the link stays a link.
mkdir -p "$tmp/dots"; mv "$hy/bindings.lua" "$tmp/dots/bindings.lua"; ln -s "$tmp/dots/bindings.lua" "$hy/bindings.lua"
env -u HYPRLAND_INSTANCE_SIGNATURE "$dispvm" keys on >/dev/null
eq 'written through a symlink' "$([ -L "$hy/bindings.lua" ] && grep -c 'BEGIN jampick.dispvm keys' "$tmp/dots/bindings.lua")" 1
env -u HYPRLAND_INSTANCE_SIGNATURE "$dispvm" keys off >/dev/null
rm "$hy/bindings.lua"; mv "$tmp/dots/bindings.lua" "$hy/bindings.lua"

# Installed where the README puts it, the lines use $HOME, like the manual ones.
inst="$HOME/.config/omarchy/plugins/jampick.dispvm"; mkdir -p "$inst"
cp -r "$here/bin" "$here/hypr" "$inst/"
env -u HYPRLAND_INSTANCE_SIGNATURE "$inst/bin/dispvm" keys on >/dev/null
eq 'paths from $HOME' "$(grep -c '^o.rebind("SUPER + SHIFT + RETURN", "Disposable browser (VM)", os.getenv("HOME") .. "/.config/omarchy/plugins/jampick.dispvm/bin/dispvm" .. " launch")$' "$hy/bindings.lua")" 1
env -u HYPRLAND_INSTANCE_SIGNATURE "$inst/bin/dispvm" borders on >/dev/null
eq 'borders: a marked block in hyprland.lua' "$(grep -c '^-- BEGIN jampick.dispvm borders ' "$hy/hyprland.lua")" 1
eq 'that loads hypr/dispvm.lua' "$(grep -c '^  local f = os.getenv("HOME") .. "/.config/omarchy/plugins/jampick.dispvm/hypr/dispvm.lua"$' "$hy/hyprland.lua")" 1
luac -p "$hy/hyprland.lua" 2>/dev/null; eq 'hyprland.lua is still Lua' "$?" 0
# Run the block under plain Lua: it loads dispvm.lua when it is there, and
# skips it once the plugin is removed, rather than breaking the config.
blk="$(sed -n '/^-- BEGIN jampick.dispvm borders/,/^-- END/p' "$hy/hyprland.lua")"
lua_run() { lua -e "hl = { window_rule = function() n = (n or 0) + 1 end }"$'\n'"$blk"$'\n'"print(n or 0)"; }
eq 'the block loads the six border rules' "$(lua_run)" 6
mv "$inst/hypr" "$inst/hypr.gone"
eq 'and nothing, without error, once the plugin is gone' "$(lua_run 2>&1)" 0
mv "$inst/hypr.gone" "$inst/hypr"
env -u HYPRLAND_INSTANCE_SIGNATURE "$inst/bin/dispvm" borders off >/dev/null
env -u HYPRLAND_INSTANCE_SIGNATURE "$inst/bin/dispvm" keys off >/dev/null
eq 'borders off restores hyprland.lua' "$(cmp -s "$hy/hyprland.lua" "$tmp/hyprland.orig" && echo same)" same
printf 'dofile(os.getenv("HOME") .. "/.config/omarchy/plugins/jampick.dispvm/hypr/dispvm.lua")\n' >> "$hy/hyprland.lua"
eq 'a hand-written dofile line is seen' "$("$dispvm" borders status)" hand
cp "$tmp/hyprland.orig" "$hy/hyprland.lua"
rm -rf "$HOME/.config/omarchy"
unset HYPRLAND_INSTANCE_SIGNATURE

# --- the disposable browser as the default browser ---
# A fake xdg-settings keeps the default in the temporary mimeapps.list, where
# Omarchy's omarchy-cmd-default-browser (when installed) reads it back.
cat > "$tmp/bin/xdg-settings" <<EOF2
#!/bin/sh
f="\$XDG_CONFIG_HOME/mimeapps.list"
case "\$1 \$2" in
  "get default-web-browser") sed -n 's/^x-scheme-handler\/http=//p' "\$f" 2>/dev/null | cut -d';' -f1 ;;
  "set default-web-browser") printf '[Default Applications]\nx-scheme-handler/http=%s\nx-scheme-handler/https=%s\n' "\$3" "\$3" > "\$f" ;;
  *) exit 1 ;;
esac
EOF2
chmod +x "$tmp/bin/xdg-settings"
"$tmp/bin/xdg-settings" set default-web-browser firefox.desktop
mkdir -p "$HOME/.local/share/applications"
printf '[Desktop Entry]\nType=Application\nName=Firefox\nExec=sh %%u\n' > "$HOME/.local/share/applications/firefox.desktop"
eq 'not the default browser to begin with' "$("$dispvm" default-browser status)/$("$dispvm" status | jq -r .desktop.browser)" off/off
eq 'default-browser on' "$("$dispvm" default-browser on --json | jq -c '{ok, state, changed}')" '{"ok":true,"state":"on","changed":true}'
entry="$HOME/.local/share/applications/jampick.dispvm-browser.desktop"
eq 'a desktop entry that runs dispvm-browser' "$(grep -c "^Exec=$here/bin/dispvm-browser %U$" "$entry")" 1
eq 'set as the default' "$("$dispvm" default-browser status)" on
eq 'the previous one is remembered' "$("$dispvm" settings | jq -r .previousBrowser)" firefox.desktop
eq 'on twice changes nothing' "$("$dispvm" default-browser on --json | jq -c '{ok, changed}')/$("$dispvm" settings | jq -r .previousBrowser)" '{"ok":true,"changed":false}/firefox.desktop'
eq 'off puts it back' "$("$dispvm" default-browser off --json | jq -c '{ok, state}')/$("$tmp/bin/xdg-settings" get default-web-browser)" '{"ok":true,"state":"off"}/firefox.desktop'
eq 'and removes the entry' "$([ -e "$entry" ] && echo left || echo gone)/$("$dispvm" settings | jq -r '.previousBrowser // "none"')" gone/none
rm -f "$XDG_CONFIG_HOME/mimeapps.list"
"$dispvm" default-browser on >/dev/null; "$dispvm" default-browser off >/dev/null
eq 'with nothing to go back to, Chromium' "$("$tmp/bin/xdg-settings" get default-web-browser)" chromium.desktop
# The launcher a link reaches: the first http(s) URL, flags dropped, --help silent.
printf '#!/bin/sh\necho "$*"\n' > "$tmp/fakedispvm"; chmod +x "$tmp/fakedispvm"
mkdir -p "$tmp/dbb"; cp "$here/bin/dispvm-browser" "$tmp/dbb/"; cp "$tmp/fakedispvm" "$tmp/dbb/dispvm"
eq 'a link opens in a new VM' "$("$tmp/dbb/dispvm-browser" --incognito https://example.org/a 'https://example.org/b')" 'launch -- https://example.org/a'
eq 'no link, a blank one' "$("$tmp/dbb/dispvm-browser" --new-window)" launch
eq 'a file goes to launch, which checks it' "$("$tmp/dbb/dispvm-browser" '/x/my page.html')" 'launch -- /x/my page.html'
eq 'a file:// link too' "$("$tmp/dbb/dispvm-browser" --new-window file:///x/a%20b.html)" 'launch -- file:///x/a%20b.html' 
eq '--help starts nothing' "$("$tmp/dbb/dispvm-browser" --help)" ''
rm -f "$tmp/bin/xdg-settings"

# --- a launch shows what it is doing until its window maps ---
# Everything a launch touches is faked in its own bin folder: podman (networks,
# exits, the relay and the VM), waypipe (a socket), notify-send (a log). The
# VPN is a provider whose select takes two seconds, tor's log climbs from 0
# to 45 to 100%, and the relay logs the browser's connection a second after
# the VM starts. Nothing here reaches a real container or the desktop.
lb="$tmp/launchbin"; mkdir -p "$lb"; lt="$tmp/launch"; mkdir -p "$lt"
cat > "$lb/podman" <<EOF2
#!/bin/bash
echo "\$*" >> "$lt/podman.log"
case "\$1 \$2" in
  "network exists") [ "\$3" = dispvm-out ] ;;
  "network inspect") echo "10.89.7.0/24" ;;
  "network ls"|"ps -a") ;;
  "ps --filter") echo "[]" ;;
  "container exists") exit 1 ;;
  "image exists") exit 0 ;;
  "inspect "*) echo true ;;
  "logs dispvm-exit-tor-"*)
      n=\$(( \$(cat "$lt/torlog" 2>/dev/null || echo 0) + 1 )); echo \$n > "$lt/torlog"
      echo "Bootstrapped 0% (starting): Starting"
      [ \$n -ge 5 ] && echo "Bootstrapped 45% (requesting_descriptors): Asking for relay descriptors"
      [ \$n -ge 11 ] && echo "Bootstrapped 100% (done): Done"
      exit 0 ;;
  "logs dispvm-bridge-"*)
      echo "socat[1] N listening on AF=2 0.0.0.0:7000"
      [ -f "$lt/vm" ] && [ \$(( \$(date +%s) - \$(stat -c %Y "$lt/vm") )) -ge 1 ] && echo "socat[1] N accepting connection from AF=2 10.89.7.10:4242"
      # A real relay logs on after that, enough that a reader that stops at
      # the first match leaves podman writing into a closed pipe.
      # Like podman, die of the broken pipe rather than carry on.
      [ -f "$lt/vm" ] && { head -c 300000 /dev/zero | tr '\\0' 'x' | fold -w 100 || exit 141; }
      exit 0 ;;
  "run --rm")
      [ -f "$lt/vm-fails" ] && exit 125
      # A local file: what the VM would see at /page, and the URL it opens.
      for a in "\$@"; do case "\$a" in *:/page:ro)
          src="\${a%:/page:ro}"; echo "\$src" > "$lt/page.src"; stat -c %a "\$(dirname "\$src")" > "$lt/page.mode"
          (cd "\$src" && find . -mindepth 1 -printf '%m %y %P\\n' | LC_ALL=C sort) > "$lt/page.files"
          printf '%s\\n' "\${@: -1}" > "$lt/page.url" ;; esac; done
      [ -f "$lt/vm-noise" ] && { echo "[1:2:3/4:ERROR:dbus/bus.cc:405] Failed to connect to the bus"; echo "[1:2:3/4:ERROR:dbus/object_proxy.cc:572] Failed to call method" >&2; echo "kept: a real error"; }
      touch "$lt/vm"; sleep "\$(cat "$lt/vm-secs" 2>/dev/null || echo 4)"; rm -f "$lt/vm" ;;
  *) exit 0 ;;
esac
EOF2
cat > "$lb/waypipe" <<'EOF2'
#!/bin/bash
case "$*" in *--help*) echo "--secctx"; exit 0 ;; esac
sock=""; while [ $# -gt 0 ]; do [ "$1" = -s ] && sock=$2; shift; done
[ -n "$sock" ] || exit 1
exec /usr/bin/python3 -I -c 'import socket, sys, time; s = socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(1); time.sleep(60)' "$sock"
EOF2
printf '#!/bin/sh\nprintf "%%s|" "$@" >> "%s"; echo >> "%s"\n' "$lt/notify.log" "$lt/notify.log" > "$lb/notify-send"
chmod +x "$lb"/*
lc="$tmp/launchconf"; mkdir -p "$lc/dispvm/providers/slow"
cat > "$lc/dispvm/providers/slow/provider" <<EOF2
#!/bin/sh
case "\$1" in
  describe) echo '{"contract":1,"name":"Slow VPN","order":1,"exit":"wireguard"}' ;;
  status) echo '{"ok":true,"ready":true}' ;;
  locations) echo '{"ok":true,"groups":[{"id":"CH","name":"Switzerland","items":[{"id":"zrh","name":"Zurich"}]}]}' ;;
  select) sleep 2
          if [ -f "$lt/select-fails" ]; then echo '{"ok":false,"reason":"unreachable","message":"the VPN service did not answer"}'; exit 1; fi
          printf '[Interface]\nPrivateKey = x\n[Peer]\nEndpoint = 192.0.2.1:51820\n' > "\$DISPVM_EXIT_DIR/wg.conf"; echo '{"ok":true,"label":"Zurich"}' ;;
  *) echo '{"ok":true,"changed":false}' ;;
esac
EOF2
chmod +x "$lc/dispvm/providers/slow/provider"
lrun() { XDG_CONFIG_HOME="$lc" PATH="$lb:$PATH" "$dispvm" "$@"; }
lrun set provider slow; lrun set vpn true; lrun set engine tor; lrun vpn select CH zrh >/dev/null
# Every stage the status shows, sampled while the launch runs, in order.
watch_stages() {
    local last="" s
    for _ in $(seq 120); do
        s="$(lrun status | jq -r '.starting[0] // empty | [.stage, (.percent // "" | tostring)] | join(" ")')"
        [ -n "$s" ] && [ "$s" != "$last" ] && { echo "$s"; last=$s; }
        [ -z "$s" ] && [ -n "$last" ] && ! kill -0 "$1" 2>/dev/null && break
        [ -z "$s" ] && [ -n "$last" ] && [ "${last%% *}" = window ] && break
        sleep 0.15
    done
}
lrun launch </dev/null >/dev/null 2>&1 & lp=$!
# "tor" before tor has logged anything is too short to sample reliably.
stages="$(watch_stages $lp | sed 's/ *$//' | grep -vx tor | uniq | tr '\n' ',')"
eq 'stages of a Tor over VPN launch' "$stages" 'prepare,vpn,tor 0,tor 45,vm,window,'
wait $lp; rc=$?
eq 'the window maps and the state goes' "$(lrun status | jq -c .starting)" '[]'
eq 'a launch that worked' "$rc" 0
eq 'sends no notification' "$(cat "$lt/notify.log" 2>/dev/null)" ''

# The VPN stage names the provider and the place.
lrun set engine chromium
lrun launch </dev/null >/dev/null 2>&1 & lp=$!
for _ in $(seq 40); do v="$(lrun status | jq -r '.starting[0] // empty | select(.stage == "vpn") | "\(.providerName), \(.place)"')"; [ -n "$v" ] && break; sleep 0.1; done
eq 'connecting to the VPN, and where' "$v" 'Slow VPN, Zurich'
id="$(lrun status | jq -r '.starting[0].id')"
# Stopped from the panel while still starting: gone, and not a failure.
lrun stop "$id"; wait $lp
eq 'a launch stopped while starting leaves nothing' "$(lrun status | jq -c .starting)/$(ls "$XDG_RUNTIME_DIR/dispvm" | grep -c '^[0-9a-f]\{8\}$')" '[]/0'
eq 'and sends no notification' "$(cat "$lt/notify.log" 2>/dev/null)" ''

# A launch that fails says why, once, in plain words.
touch "$lt/select-fails"
lrun launch </dev/null >/dev/null 2>&1; rc=$?
eq 'a failed launch exits non-zero' "$rc" 1
eq 'one notification' "$(grep -c . "$lt/notify.log")" 1
eq 'with the reason' "$(grep -c 'Slow VPN could not connect to Zurich: the VPN service did not answer' "$lt/notify.log")" 1
eq 'and no state left behind' "$(lrun status | jq -c .starting)" '[]'
rm -f "$lt/select-fails"; : > "$lt/notify.log"
touch "$lt/vm-fails"; lrun set vpn false
lrun launch </dev/null >/dev/null 2>&1
eq 'a VM that does not start is reported too' "$(grep -c 'did not start' "$lt/notify.log")" 1
eq 'saying so' "$(grep -c 'The VM stopped before its window opened' "$lt/notify.log")" 1
rm -f "$lt/vm-fails"
eq 'the log says what happened at each stage' "$(grep -c '^stage: ' "$XDG_RUNTIME_DIR/dispvm.log" | awk '$1 > 10 { print "yes" }')" yes

# --- a spare tunnel, made ahead, so a VPN launch skips the provider ---
# A provider with a tunnel per window (like Proton) gets one config made ahead
# by `dispvm warm`; the next launch takes it and makes the next one.
mkdir -p "$lc/dispvm/providers/perwin"
cat > "$lc/dispvm/providers/perwin/provider" <<EOF2
#!/bin/sh
case "\$1" in
  describe) echo '{"contract":1,"name":"Per Window VPN","order":2,"exit":"wireguard","tunnel":"per-window"}' ;;
  status) echo '{"ok":true,"ready":true}' ;;
  locations) echo '{"ok":true,"groups":[{"id":"CH","name":"Switzerland","items":[{"id":"zrh","name":"Zurich"}]},{"id":"SE","name":"Sweden","items":[{"id":"sto","name":"Stockholm"}]}]}' ;;
  select) echo "\$2 \$3" >> "$lt/perwin.selects"
          printf '[Interface]\nPrivateKey = k%s\n[Peer]\nEndpoint = 192.0.2.1:51820\n' "\$(date +%N)" > "\$DISPVM_EXIT_DIR/wg.conf"; echo '{"ok":true,"label":"Zurich #7"}' ;;
  *) echo '{"ok":true,"changed":false}' ;;
esac
EOF2
chmod +x "$lc/dispvm/providers/perwin/provider"
sp="$XDG_RUNTIME_DIR/dispvm/spare"; selects() { cat "$lt/perwin.selects" 2>/dev/null | grep -c . || true; }
wait_spare() { for _ in $(seq 100); do [ -f "$sp/made" ] && ! flock -n "$XDG_RUNTIME_DIR/dispvm/spare.lock" true 2>/dev/null || { [ -f "$sp/made" ] && break; }; sleep 0.05; done; flock "$XDG_RUNTIME_DIR/dispvm/spare.lock" true; }
lrun set engine chromium; lrun set vpn false; lrun set provider perwin
rm -rf "$sp"; : > "$lt/perwin.selects"
lrun warm
eq 'warm does nothing with the VPN off' "$(selects)/$([ -d "$sp" ] && echo spare || echo none)" '0/none'
lrun set vpn true; lrun vpn select CH zrh >/dev/null; wait_spare
eq 'turning the VPN on or picking a place makes a spare' "$([ -f "$sp/files/wg.conf" ] && echo yes)" yes
eq 'its files are private' "$(stat -c %a "$sp/files/wg.conf")" 600
n=$(selects)
lrun warm
eq 'a fresh spare is not made again' "$(selects)" "$n"
echo 1 > "$lt/vm-secs"; : > "$lt/podman.log"
lrun launch </dev/null >/dev/null 2>&1; rc=$?
eq 'a launch with the spare works' "$rc" 0
eq 'and says it used the spare' "$(grep -c 'spare tunnel, made ahead' "$XDG_RUNTIME_DIR/dispvm.log")" 1
eq 'its exit gets the spare config' "$(grep -c 'run -d --name dispvm-exit-vpn-.*/exit/wg.conf:/opt/wireproxy/wg.conf:ro' "$lt/podman.log")" 1
wait_spare
eq 'and the next spare is made (two selects in all, none while launching)' "$(( $(selects) - n ))" 1
eq 'the log times every stage' "$(grep '^stage: ' "$XDG_RUNTIME_DIR/dispvm.log" | tail -4 | grep -cE ' \+[0-9]+\.[0-9]{2}s$')" 4
eq 'and the window' "$(grep -cE '^window shown \+[0-9]+\.[0-9]{2}s$' "$XDG_RUNTIME_DIR/dispvm.log")" "$(grep -c '^window shown' "$XDG_RUNTIME_DIR/dispvm.log")"
# A spare made for another place is not used: the saved choice changed
# without the launcher hearing of it (settings edited by hand).
jq '.locations.perwin = {mode: "item", group: "SE", item: "sto", itemName: "Stockholm", groupName: "Sweden"}' "$lc/dispvm/settings.json" > "$tmp/s.json" && mv "$tmp/s.json" "$lc/dispvm/settings.json"
n=$(selects)
lrun launch </dev/null >/dev/null 2>&1
eq 'a spare for another place is not used' "$(grep -c 'spare tunnel, made ahead' "$XDG_RUNTIME_DIR/dispvm.log")" 1
eq 'the launch asks the provider itself, for the new place' "$(sed -n "$((n + 1))p" "$lt/perwin.selects")" 'SE sto'
wait_spare
# Too old: not used, and thrown away.
echo $(( $(date +%s) - 30000 )) > "$sp/made"
lrun launch </dev/null >/dev/null 2>&1
eq 'a spare past its age is not used' "$(grep -c 'spare tunnel, made ahead' "$XDG_RUNTIME_DIR/dispvm.log")" 1
wait_spare
eq 'and nothing is left half taken' "$(ls -A "$XDG_RUNTIME_DIR/dispvm" | grep -c '^\.spare')" 0
lrun set vpn false; lrun set provider slow; rm -f "$lt/vm-secs"
# Chromium's complaints about the missing D-Bus are left out of the log;
# anything else the VM prints stays.
touch "$lt/vm-noise"; echo 1 > "$lt/vm-secs"
lrun launch </dev/null >/dev/null 2>&1
eq 'D-Bus noise is left out of the log' "$(grep -c 'ERROR:dbus/' "$XDG_RUNTIME_DIR/dispvm.log")" 0
eq 'other VM output stays' "$(grep -c '^kept: a real error' "$XDG_RUNTIME_DIR/dispvm.log")" 1
rm -f "$lt/vm-noise" "$lt/vm-secs"

# --- a local file opens as a copy ---
# The page, what it loads from its own folder, and nothing else: no sibling
# files, no symlinks, nothing reached by ../, and a cap on the size.
pg="$tmp/pages"; mkdir -p "$pg/outside" "$pg/site dir/img" "$pg/site dir/css"
echo 'top secret' > "$pg/outside/secret.txt"
echo 'sibling secret' > "$pg/site dir/secret.txt"
printf 'PNG' > "$pg/site dir/img/bg one.png"
printf 'body{}' > "$pg/site dir/css/a.css"
printf 'font' > "$pg/site dir/font.woff2"
ln -s "$pg/outside/secret.txt" "$pg/site dir/img/link.png"
ln -s "$pg/outside" "$pg/site dir/linkdir"
cat > "$pg/site dir/my page.html" <<'EOF2'
<html><head><link rel="stylesheet" href="css/a.css?v=2">
<style>@font-face { src: url('font.woff2') } body { background: url(img/bg%20one.png) }</style></head>
<body><img src="img/bg one.png"><img src='img/link.png'><img src=linkdir/secret.txt>
<a href="../outside/secret.txt">up</a><a href="#top">top</a><a href="https://example.org/">web</a>
<img src="data:image/png;base64,AAAA"><img src="/etc/passwd"><img src="missing.png"><img src="img">
<img src="img/../../outside/secret.txt"></body></html>
EOF2
echo 1 > "$lt/vm-secs"; : > "$lt/notify.log"; rm -f "$lt"/page.*
lrun set engine chromium; lrun set vpn false
lrun launch "$pg/site dir/my page.html" </dev/null >/dev/null 2>&1; rc=$?
eq 'a local file launches' "$rc" 0
eq 'the VM opens the copy' "$(cat "$lt/page.url" 2>/dev/null)" 'file:///page/my%20page.html'
eq 'copied: the page and what it loads, files 644 and folders 755' "$(tr '\n' ',' < "$lt/page.files" 2>/dev/null)" \
    '644 f css/a.css,644 f font.woff2,644 f img/bg one.png,644 f my page.html,755 d css,755 d img,'
eq 'not copied: the sibling secret, symlinks, ../ and the rest' "$(grep -c 'secret\|link' "$lt/page.files")" 0
eq 'the copy sits in a folder only its owner can open' "$(cat "$lt/page.mode" 2>/dev/null)" 700
eq 'and goes when the window closes' "$([ -e "$(cat "$lt/page.src")" ] && echo left || echo gone)" gone
eq 'the log says what was skipped' "$(grep -c '^page: skipped' "$XDG_RUNTIME_DIR/dispvm.log")" 6
eq 'and nothing is notified' "$(cat "$lt/notify.log")" ''
rm -f "$lt"/page.*
lrun launch "file://$(printf %s "$pg/site dir/my page.html" | sed 's/ /%20/g')" </dev/null >/dev/null 2>&1
eq 'a file:// URL with %20 works the same' "$(cat "$lt/page.url" 2>/dev/null)/$(grep -c . "$lt/page.files")" 'file:///page/my%20page.html/6'
rm -f "$lt"/page.*
lrun launch "file://localhost$pg/site%20dir/my%20page.html#frag" </dev/null >/dev/null 2>&1
eq 'file://localhost, a fragment dropped' "$(cat "$lt/page.url" 2>/dev/null)" 'file:///page/my%20page.html'
# The copier itself, given paths bin/dispvm already checked, as if a folder
# were swapped for a symlink after the check: it opens every component below
# the held folder without following links, so it refuses rather than reads.
cp_helper="$here/bin/dispvm-copy-page"; hd="$tmp/helper"; mkdir -p "$hd/site/real" "$hd/out-of-reach"
printf '<p>' > "$hd/site/p.html"; printf 'PNG' > "$hd/site/real/a.png"; printf 'SECRET' > "$hd/out-of-reach/a.png"
ln -s "$hd/out-of-reach" "$hd/site/swapped"
hout="$(printf 'p.html\0p.html\0swapped/a.png\0swapped/a.png\0../out-of-reach/a.png\0../out-of-reach/a.png\0real/a.png\0real/a.png\0' |
    /usr/bin/python3 -I "$cp_helper" "$hd/site" "$hd/dest" 1000 10 '1000 bytes')"
eq 'copier: a symlinked folder is refused' "$(grep -c '^page: skipped swapped/a.png (a symlink)$' <<< "$hout")" 1
eq 'copier: .. is refused' "$(grep -c "^page: skipped ../out-of-reach/a.png (outside the page's folder)$" <<< "$hout")" 1
eq 'copier: only the page and real/a.png reach the copy' "$(cd "$hd/dest" && find . -type f | LC_ALL=C sort | tr '\n' ,)" './p.html,./real/a.png,'
eq 'copier: nothing from outside' "$(grep -rc SECRET "$hd/dest" | grep -vc ':0$')" 0
# The cap counts the bytes read from the open file, not an earlier size.
hout="$(printf 'p.html\0p.html\0real/a.png\0real/a.png\0' | /usr/bin/python3 -I "$cp_helper" "$hd/site" "$hd/dest2" 5 10 '5 bytes')"
eq 'copier: over the cap by what was read' "$hout" $'page: skipped real/a.png (over 5 bytes)\npage: copied 1 file(s), 3 bytes\ncapped'

# Over the cap: the page goes in, the big file does not, and that is said.
rm -f "$lt"/page.*; mkdir -p "$pg/big"; head -c 2000 /dev/zero > "$pg/big/large.png"; printf 'x' > "$pg/big/small.png"
printf '<img src="large.png"><img src="small.png">' > "$pg/big/index.htm"
DISPVM_PAGE_MAX_BYTES=1000 lrun launch "$pg/big/index.htm" </dev/null >/dev/null 2>&1
eq 'over the size cap: left out' "$(cut -d' ' -f3 "$lt/page.files" | tr '\n' ,)" 'index.htm,small.png,'
eq 'and the notification says so' "$(grep -c 'Part of the page was left out' "$lt/notify.log")" 1
: > "$lt/notify.log"; rm -f "$lt"/page.*
for f in "$pg/nothing.html" "$pg/site dir" /dev/null; do
    lrun launch "$f" </dev/null >/dev/null 2>&1; rc=$?
    eq "refused: $f" "$rc/$([ -e "$lt/page.url" ] && echo started || echo no-vm)" '1/no-vm'
done
eq 'each with a notification saying why' "$(grep -c 'no file\|is not a file' "$lt/notify.log")" 3
eq 'and no copy left behind' "$(ls "$XDG_RUNTIME_DIR/dispvm" | grep -c '^[0-9a-f]\{8\}$')" 0
DISPVM_PAGE_MAX_BYTES=10 lrun launch "$pg/big/index.htm" </dev/null >/dev/null 2>&1
eq 'a page over the cap by itself is refused' "$?/$(grep -c 'bigger than' "$lt/notify.log")" 1/1
# Only web file types go in, whatever the page names.
rm -f "$lt"/page.*; mkdir -p "$pg/dl"
for f in tax-return.pdf accounts.csv notes.txt data.json README Photo.JPG app.MJS a.webp; do echo x > "$pg/dl/$f"; done
printf '<img src="tax-return.pdf"><a href="accounts.csv">x</a><img src="README"><img src="notes.txt">\n<script src="data.json"></script><img src="Photo.JPG"><script src="app.MJS"></script><img src="a.webp">' > "$pg/dl/x.HTML"
: > "$XDG_RUNTIME_DIR/dispvm.log"
lrun launch "$pg/dl/x.HTML" </dev/null >/dev/null 2>&1
eq 'web types copied, any case; pdf, csv, txt, json and no extension not' "$(cut -d' ' -f3 "$lt/page.files" | tr '\n' ,)" 'Photo.JPG,a.webp,app.MJS,x.HTML,'
eq 'each skip logged as not a web file type' "$(grep -c 'not a web file type' "$XDG_RUNTIME_DIR/dispvm.log")" 5
rm -f "$lt"/page.*
for f in "$pg/dl/tax-return.pdf" "$pg/dl/README"; do
    lrun launch "$f" </dev/null >/dev/null 2>&1; rc=$?
    eq "not a web page, refused: ${f##*/}" "$rc/$([ -e "$lt/page.url" ] && echo started || echo no-vm)" '1/no-vm'
done
eq 'saying it must be a web page' "$(grep -c 'only web pages' "$lt/notify.log")" 2
rm -f "$lt/vm-secs"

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
