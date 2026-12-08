#!/bin/bash
# OpenVPN exit. The provider puts client.ovpn (and maybe auth.txt) in
# /etc/dispvm, read-only.
set -euo pipefail
conf=/run/dispvm/client.ovpn
src=/run/dispvm/checked.ovpn
mkdir -p /run/dispvm

# The provider checked the profile, but this side checks it again rather than
# trust that: only the allowlisted client options go on, re-quoted from what
# was parsed. Anything else and the exit does not start.
if ! awk -f /opt/dispvm/ovpn-check.awk /etc/dispvm/client.ovpn > "$src" 2> /run/dispvm/why; then
    echo "entry: client.ovpn refused: $(cut -f2- /run/dispvm/why | head -1)" >&2
    exit 1
fi

# Find the servers while the normal resolver still works, then pin them as
# addresses: once the kill switch is up, nothing but the tunnel and these
# addresses can be reached, DNS included.
proto=$(awk '$1=="proto"{print $2; exit}' "$src"); proto=${proto:-udp}
port=$(awk '$1=="port"{print $2; exit}' "$src"); port=${port:-1194}
allow="" remotes=""
while read -r _ host rport rproto; do
    rport=${rport:-$port}; rproto=${rproto:-$proto}
    [[ "$rport" =~ ^[0-9]+$ ]] || continue
    case "$rproto" in udp*|tcp*) ;; *) continue ;; esac
    l4=${rproto%%[0-9-]*}; l4=${l4%-client}
    for ip in $(getent ahostsv4 "$host" | awk '{print $1}' | sort -u); do
        allow+="    ip daddr $ip $l4 dport $rport accept"$'\n'
        remotes+="remote $ip $rport ${rproto}"$'\n'
    done
done < <(awk '$1=="remote"' "$src")
[ -n "$remotes" ] || { echo "entry: no usable remote in client.ovpn" >&2; exit 1; }

# Kill switch. Replies to the VMs (connections they opened to the proxy) are
# allowed by conntrack; anything this container starts goes into the tunnel
# or to a VPN server address, or nowhere.
nft -f - <<NFT
table inet dispvm {
  chain to_world {
    type filter hook output priority 0; policy drop;
    oif "lo" accept
    oifname "tun*" accept
    ct state established,related accept
$allow  }
  chain no_forward {
    type filter hook forward priority 0; policy drop;
  }
}
NFT

# The checked config without its own remotes (pinned above), then the
# process controls, which only ever come from here.
awk '$1 != "remote"' "$src" > "$conf"
printf '%s' "$remotes" >> "$conf"
{
    echo "dev tun0"
    echo "dev-type tun"
    # Data channel offload needs the kernel's ovpn module, which a rootless
    # container may not drive; the plain tun path works everywhere.
    echo "disable-dco"
    echo "script-security 2"
    echo "up /opt/dispvm/up.sh"
    echo "pull-filter ignore route-ipv6"
    echo "pull-filter ignore ifconfig-ipv6"
    [ -f /etc/dispvm/auth.txt ] && echo "auth-user-pass /etc/dispvm/auth.txt"
} >> "$conf"
exec openvpn --config "$conf" --redirect-gateway def1 --verb 3
