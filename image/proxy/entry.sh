#!/bin/sh
# The open exit: any public site on ports 80 and 443, never a private address.
exec squid -N -f /etc/squid/squid.conf
