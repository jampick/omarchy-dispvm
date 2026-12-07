#!/bin/bash
# Runs when the tunnel is up: use the DNS the server pushed (through the
# tunnel), or Quad9 through the tunnel if it pushed none, then start the proxy.
dns=""
for v in $(compgen -v foreign_option_); do
    set -- ${!v}
    [ "${1:-}" = dhcp-option ] && [ "${2:-}" = DNS ] && dns+="nameserver $3"$'\n'
done
[ -n "$dns" ] || dns="nameserver 9.9.9.9"$'\n'
printf '%s' "$dns" > /etc/resolv.conf
pgrep -x tinyproxy >/dev/null || tinyproxy -c /opt/dispvm/tinyproxy.conf
exit 0
