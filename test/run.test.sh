#!/usr/bin/env bash
# Tests that need only bash, jq and coreutils: the output cap, the settings,
# the theme colour, and the WireGuard file provider. No podman, no VM.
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
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/podman"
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
eq 'doctor says nothing about any VPN' "$("$dispvm" doctor | jq -c 'keys')" '["images","krun","podman","ready","secctx","tun","waypipe"]'
"$dispvm" set engine firefox; "$dispvm" set vpn true
eq 'set engine and vpn' "$("$dispvm" settings | jq -c '{engine, vpn}')" '{"engine":"firefox","vpn":true}'
"$dispvm" set engine lynx 2>/dev/null; eq 'bad engine refused' "$?" 1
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
eq 'select through dispvm' "$("$dispvm" vpn select mullvad se-sto-wg-001 | jq -c '{provider, exit, label}')" '{"provider":"wireguard","exit":"wireguard","label":"Stockholm 1"}'
eq 'active config is mode 600' "$(stat -c %a "$XDG_CONFIG_HOME/dispvm/vpn/active/wg.conf")" 600
eq 'failed select keeps its reason' "$("$dispvm" vpn select files nope 2>/dev/null | jq -r .reason)" no-server
eq 'and leaves the active location alone' "$(jq -r .label "$XDG_CONFIG_HOME/dispvm/vpn/active.json")" 'Stockholm 1'

# --- provider options ---
"$dispvm" set provider proton
"$dispvm" vpn option netshield 7 >/dev/null 2>&1; eq 'undeclared option value refused' "$?" 1
"$dispvm" vpn option colour 1 >/dev/null 2>&1; eq 'undeclared option refused' "$?" 1
eq 'declared option accepted' "$("$dispvm" vpn option netshield 0 | jq -c .)" '{"ok":true,"key":"netshield","value":"0"}'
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

echo
if [ "$fail" -eq 0 ]; then echo "ALL PASS"; else echo "$fail FAILED"; exit 1; fi
