#!/usr/bin/env bash
# Tests that need only bash, jq and coreutils: the output cap, the settings,
# the theme colour, and the WireGuard file provider. No podman, no VM.
here="$(cd "$(dirname "$0")/.." && pwd)"
run="$here/bin/dispvm-run"; dispvm="$here/bin/dispvm"; wg="$here/providers/wireguard"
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

# --- settings ---
eq 'default settings' "$("$dispvm" settings | jq -c '{engine, vpn, provider}')" '{"engine":"chromium","vpn":false,"provider":"proton"}'
"$dispvm" set engine firefox; "$dispvm" set vpn true
eq 'set engine and vpn' "$("$dispvm" settings | jq -c '{engine, vpn}')" '{"engine":"firefox","vpn":true}'
"$dispvm" set engine lynx 2>/dev/null; eq 'bad engine refused' "$?" 1
"$dispvm" set vpn yes 2>/dev/null; eq 'bad vpn refused' "$?" 1
"$dispvm" set provider ../../bin 2>/dev/null; eq 'bad provider refused' "$?" 1
"$dispvm" set provider wireguard; eq 'real provider accepted' "$("$dispvm" settings | jq -r .provider)" wireguard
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
mkdir -p "$XDG_CONFIG_HOME/dispvm/wireguard"
printf '[Interface]\nPrivateKey = x\nAddress = 10.0.0.2/32\n[Peer]\nPublicKey = y\nEndpoint = 192.0.2.1:51820\n' > "$XDG_CONFIG_HOME/dispvm/wireguard/home.conf"
echo junk > "$XDG_CONFIG_HOME/dispvm/wireguard/junk.conf"
eq 'only real configs are locations' "$("$wg" locations | jq -c '[.groups[0].items[].id]')" '["home"]'
DISPVM_WG_OUT="$tmp/out.conf" "$wg" select files home >/dev/null
eq 'select copies mode 600' "$(stat -c %a "$tmp/out.conf")" 600
eq 'select output has no key' "$(DISPVM_WG_OUT="$tmp/o2" "$wg" select files home | grep -c PrivateKey)" 0
eq 'path in a name refused' "$(DISPVM_WG_OUT="$tmp/o3" "$wg" select files ../../etc | jq -r .reason)" usage
"$dispvm" set provider wireguard
eq 'select through dispvm' "$("$dispvm" vpn select files home | jq -r .label)" home
eq 'active config is mode 600' "$(stat -c %a "$XDG_CONFIG_HOME/dispvm/vpn/active.conf")" 600
eq 'failed select keeps its reason' "$("$dispvm" vpn select files nope 2>/dev/null | jq -r .reason)" no-server

echo
if [ "$fail" -eq 0 ]; then echo "ALL PASS"; else echo "$fail FAILED"; exit 1; fi
