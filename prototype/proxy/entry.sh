#!/bin/sh
# MODE=allow: only domains in /etc/squid/allow.txt. MODE=open: any public site.
if [ "${MODE:-allow}" = open ]; then
    echo "http_access allow all" > /run/mode.conf
else
    printf 'acl allowed dstdomain "/etc/squid/allow.txt"\nhttp_access allow allowed\n' > /run/mode.conf
fi
exec squid -N -f /etc/squid/squid.conf
