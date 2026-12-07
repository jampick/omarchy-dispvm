#!/usr/bin/env bash
# Saves a Proton WireGuard config for the disposable browser without it passing
# through the Claude session. Paste the whole .conf here, then press Ctrl-D.
set -euo pipefail
dest="$HOME/.config/browservm/proton.conf"
umask 077
mkdir -p "$(dirname "$dest")"
echo "Paste the contents of your Proton WireGuard .conf below, then press Ctrl-D on an empty line."
echo "(Nothing you paste is shown back or sent anywhere.)"
tmp="$(mktemp "$dest.XXXX")"
stty -echo 2>/dev/null || true
cat > "$tmp"
stty echo 2>/dev/null || true
for k in '^\[Interface\]' '^PrivateKey *=' '^Address *=' '^\[Peer\]' '^PublicKey *=' '^Endpoint *='; do
    grep -Eq "$k" "$tmp" || { rm -f "$tmp"; echo; echo "That doesn't look like a WireGuard config (missing ${k//\\/}). Nothing was saved."; exit 1; }
done
mv "$tmp" "$dest"; chmod 600 "$dest"
echo; echo "Saved to $dest (owner-only). Endpoint: $(grep -E '^Endpoint' "$dest" | cut -d= -f2 | tr -d ' ')"
echo "You can close this tab and tell Bobo it's saved."
