#!/bin/bash
# Download Tor Browser for Linux and check its signature. Runs at image build
# time only. Fails the build on any doubt.
#   fetch.sh [VERSION] FINGERPRINT
set -euo pipefail
version=${1:-} want=${2:?fingerprint}
dist=https://dist.torproject.org/torbrowser
work=$(mktemp -d); cd "$work"

if [ -z "$version" ]; then
    version=$(curl -fsSL --proto '=https' https://aus1.torproject.org/torbrowser/update_3/release/downloads.json | jq -r .version)
fi
[[ "$version" =~ ^[0-9]+(\.[0-9]+){1,3}[a-z0-9]*$ ]] || { echo "fetch: odd version '$version'" >&2; exit 1; }
tarball="tor-browser-linux-x86_64-$version.tar.xz"
curl -fsSL --proto '=https' -o "$tarball" "$dist/$version/$tarball"
curl -fsSL --proto '=https' -o "$tarball.asc" "$dist/$version/$tarball.asc"

# The signing key, by the Web Key Directory lookup torproject.org documents,
# into a keyring of its own. Only accept it if its primary key is the pinned one.
export GNUPGHOME="$work/gnupg"; mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --auto-key-locate nodefault,wkd --locate-keys torbrowser@torproject.org >/dev/null
got=$(gpg --batch --with-colons --fingerprint | awk -F: '$1 == "pub" { p = 1; next } p && $1 == "fpr" { print $10; p = 0 }')
[ "$got" = "$want" ] || { echo "fetch: the key from torproject.org is $got, expected $want" >&2; exit 1; }
gpg --batch --export "$want" > tor.keyring

# VALIDSIG's last field is the primary key's fingerprint: the signature must
# come from the pinned key (any of its signing subkeys), and nothing else.
status=$(gpgv --keyring "$work/tor.keyring" --status-fd 1 "$tarball.asc" "$tarball" 2>/dev/null) ||
    { echo "fetch: the signature on $tarball does not verify" >&2; exit 1; }
echo "$status" | awk -v k="$want" '$2 == "VALIDSIG" && $NF == k { ok = 1 } END { exit !ok }' ||
    { echo "fetch: $tarball is not signed by $want" >&2; exit 1; }
echo "fetch: $tarball signed by $want"

mkdir -p /opt
tar -xJf "$tarball" -C /opt --no-same-owner
mv /opt/tor-browser* /opt/tor-browser 2>/dev/null || true
[ -x /opt/tor-browser/Browser/firefox ] || [ -x /opt/tor-browser/Browser/firefox.real ] ||
    { echo "fetch: unexpected layout in $tarball" >&2; ls /opt >&2; exit 1; }
# Readable by the unprivileged user in the VM, who runs a copy of it.
chmod -R u=rwX,go=rX /opt/tor-browser
echo "$version" > /opt/tor-browser.version
rm -rf "$work"
