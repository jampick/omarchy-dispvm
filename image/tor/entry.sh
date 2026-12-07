#!/bin/bash
# Writes a torrc from the environment and runs tor in the foreground.
#   SOCKS_ALLOW=a.b.c.0/24   the VM's network: the only clients it accepts
#   UPSTREAM=ip:port         optional: reach the Tor network through this HTTP
#                            proxy (a VPN exit), for Tor over the VPN
set -euo pipefail
[[ "${SOCKS_ALLOW:-}" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}$ ]] || { echo "entry: bad SOCKS_ALLOW" >&2; exit 1; }
data=/tmp/tor; mkdir -p -m 700 "$data"
{
    echo "DataDirectory $data"
    echo "SocksPort 0.0.0.0:9050 IsolateSOCKSAuth"
    echo "SocksPolicy accept $SOCKS_ALLOW"
    echo "SocksPolicy reject *"
    # No control port: the VM gets SOCKS and nothing that could reconfigure tor.
    echo "ControlPort 0"
    echo "ClientOnly 1"
    echo "AvoidDiskWrites 1"
    echo "Log notice stdout"
    if [ -n "${UPSTREAM:-}" ]; then
        [[ "$UPSTREAM" =~ ^[0-9.]+:[0-9]+$ ]] || { echo "entry: bad UPSTREAM" >&2; exit 1; }
        # Every connection to the Tor network goes through the VPN exit's proxy,
        # which only allows ports 80 and 443 on some exits, so only use relays there.
        echo "HTTPSProxy $UPSTREAM"
        echo "ReachableAddresses accept *:80, accept *:443, reject *:*"
    fi
} > "$data/torrc"
exec tor -f "$data/torrc"
