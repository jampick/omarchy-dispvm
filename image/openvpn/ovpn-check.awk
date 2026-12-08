# Reads an OpenVPN client profile and writes it back out with only the
# directives on the list below, each one re-quoted from what was parsed, so
# OpenVPN reads exactly what was checked. Anything not on the list stops it:
# nothing is printed on stdout, and stderr gets "REASON<TAB>line N: why", where
# REASON is not-inline (a certificate in a separate file) or not-allowed.
#
#   awk -f ovpn-check.awk profile.ovpn > checked.ovpn
#
# The provider runs it when a profile is added and when one is picked, and the
# exit container runs it again before openvpn starts, so neither side trusts
# the other's check. Process controls (scripts, plugins, management, logging,
# user and group, the tun device, where the password file is) are never taken
# from a profile; entry.sh sets them.

BEGIN {
    # Kept, with their arguments.
    split("client tls-client pull nobind persist-key persist-tun persist-remote-ip remote-random float " \
          "proto port remote " \
          "cipher data-ciphers data-ciphers-fallback ncp-ciphers auth tls-cipher tls-ciphersuites tls-groups " \
          "tls-version-min tls-version-max remote-cert-tls ns-cert-type verify-x509-name remote-cert-ku remote-cert-eku " \
          "key-direction reneg-sec reneg-bytes reneg-pkts hand-window tls-timeout " \
          "comp-lzo compress allow-compression ping ping-restart ping-timer-rem keepalive " \
          "mute-replay-warnings replay-window tun-mtu tun-mtu-extra mssfix fragment sndbuf rcvbuf fast-io " \
          "auth-nocache explicit-exit-notify push-peer-info disable-occ " \
          "server-poll-timeout connect-retry connect-retry-max connect-timeout", a, " ")
    for (i in a) keep[a[i]] = 1
    # Accepted and left out: the exit sets these itself, or they do nothing on
    # Linux. auth-user-pass only without a file name; the exit gives its own.
    split("dev dev-type auth-user-pass resolv-retry remote-random-hostname redirect-gateway verb mute " \
          "setenv setenv-safe ignore-unknown-option block-outside-dns register-dns route-method route-delay tun-ipv6", a, " ")
    for (i in a) drop[a[i]] = 1
    # Certificates and keys: inline only, as a <tag> block or "[inline]".
    split("ca cert key tls-auth tls-crypt tls-crypt-v2 extra-certs crl-verify", a, " ")
    for (i in a) inline[a[i]] = 1
    # Named so the message can say why.
    split("up down route-up route-pre-down ipchange script-security plugin management management-client-auth " \
          "management-hold management-query-passwords daemon log log-append syslog status cd chroot user group " \
          "writepid config tls-verify tls-export-cert client-connect client-disconnect learn-address " \
          "auth-user-pass-verify iproute ifconfig ifconfig-ipv6 route route-ipv6 route-nopull pull-filter " \
          "dhcp-option dev-node lladdr echo machine-readable-output", a, " ")
    for (i in a) control[a[i]] = 1
    split("udp tcp udp4 udp6 tcp4 tcp6 tcp-client tcp4-client tcp6-client", a, " ")
    for (i in a) protos[a[i]] = 1
    out = ""; block = ""; bad = 0
}

function fail(reason, msg) {
    if (!bad) printf "%s\tline %d: %s\n", reason, NR, msg > "/dev/stderr"
    bad = 1
    exit 1
}

# Splits a line the way OpenVPN does: whitespace between arguments, "double"
# and 'single' quotes, backslash escapes outside single quotes, and # or ; at
# the start of an argument ending the line. Fills tok[1..ntok].
function tokenize(s,    i, c, n, cur, st, have) {
    split("", tok); ntok = 0; cur = ""; st = 0; have = 0; n = length(s)
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (st == 0) {
            if (c == " " || c == "\t") { if (have) { tok[++ntok] = cur; cur = ""; have = 0 } continue }
            if (!have && (c == "#" || c == ";")) break
            if (c == "\"") { st = 1; have = 1; continue }
            if (c == "'") { st = 2; have = 1; continue }
            if (c == "\\" && i < n) { i++; cur = cur substr(s, i, 1); have = 1; continue }
            cur = cur c; have = 1
        } else if (st == 1) {
            if (c == "\\" && i < n) { i++; cur = cur substr(s, i, 1); continue }
            if (c == "\"") { st = 0; continue }
            cur = cur c
        } else {
            if (c == "'") { st = 0; continue }
            cur = cur c
        }
    }
    if (st != 0) fail("not-allowed", "a quote is not closed")
    if (have) tok[++ntok] = cur
}

function q(t,    r) {
    if (t ~ /^[A-Za-z0-9_.:@\/+=,%-]+$/) return t
    r = t; gsub(/\\/, "\\\\", r); gsub(/"/, "\\\"", r)
    return "\"" r "\""
}

function emit(    i, l) {
    l = q(tok[1])
    for (i = 2; i <= ntok; i++) l = l " " q(tok[i])
    out = out l "\n"
}

function port_ok(p) { return p ~ /^[0-9]+$/ && p + 0 >= 1 && p + 0 <= 65535 }

{
    sub(/\r$/, "")
    if ($0 ~ /[\001-\010\013-\037\177]/) fail("not-allowed", "a control character")
    line = $0; t = line; gsub(/^[ \t]+|[ \t]+$/, "", t)

    # Inside a <tag> block: certificate text, passed through as it is, up to
    # the closing tag on a line of its own. Any other line that starts with "<"
    # stops it, so nothing can end the block early and hide a directive.
    if (block != "") {
        if (t == "</" block ">") { out = out t "\n"; block = ""; next }
        if (substr(t, 1, 1) == "<") fail("not-allowed", "unexpected " t " inside <" block ">")
        out = out line "\n"; next
    }
    if (substr(t, 1, 1) == "<") {
        if (t !~ /^<[a-z0-9-]+>$/) fail("not-allowed", "unexpected " t)
        b = substr(t, 2, length(t) - 2)
        if (!(b in inline)) fail("not-allowed", "the <" b "> block is not accepted")
        block = b; out = out t "\n"; next
    }

    tokenize(line)
    if (ntok == 0) next
    d = tok[1]
    for (i = 1; i <= ntok; i++) if (tok[i] ~ /[\001-\037\177]/) fail("not-allowed", "a control character")

    if (d in drop) {
        if (d == "auth-user-pass" && ntok > 1) fail("not-allowed", "auth-user-pass names a file (" tok[2] "). Delete the file name; the plugin gives OpenVPN its own auth.txt")
        if (d == "dev" && tok[2] !~ /^tun/) fail("not-allowed", "dev " tok[2] ": only tun devices work here")
        if (d == "dev-type" && tok[2] != "tun") fail("not-allowed", "dev-type " tok[2] ": only tun devices work here")
        next
    }
    if (d in inline) {
        if (tok[2] != "[inline]") fail("not-inline", d " points at a file (" tok[2] "). Certificates and keys must be inline, as <" d "> blocks")
        emit(); next
    }
    # Proton's profiles (and older Mullvad ones) ship the Debian DNS hook:
    # script-security 2 with up/down /etc/openvpn/update-resolv-conf. Exactly
    # that is dropped, since the exit sets DNS itself and runs no hook but its
    # own; any other script-security, up or down refuses the profile.
    if (d == "script-security" && ntok == 2 && tok[2] == "2") next
    if ((d == "up" || d == "down") && ntok == 2 && tok[2] == "/etc/openvpn/update-resolv-conf") next
    if (d in control) fail("not-allowed", d " is not accepted in a profile. The plugin sets what the exit runs, where it logs and which files it reads; delete that line")
    if (d == "static-challenge") fail("not-allowed", "static-challenge asks for a one-time code when connecting, which the exit cannot answer")
    if (!(d in keep)) fail("not-allowed", d " is not on the list of client options this plugin passes to OpenVPN")

    if (d == "remote") {
        if (ntok < 2 || ntok > 4 || tok[2] !~ /^[A-Za-z0-9][A-Za-z0-9.:-]*$/ || (ntok >= 3 && !port_ok(tok[3])) || (ntok == 4 && !(tok[4] in protos)))
            fail("not-allowed", "a remote line this plugin cannot read")
    }
    if (d == "proto" && !(tok[2] in protos)) fail("not-allowed", "proto " tok[2] " is not udp or tcp")
    if (d == "port" && !port_ok(tok[2])) fail("not-allowed", "port " tok[2] " is not a port number")
    emit()
}

END {
    if (bad) exit 1
    if (block != "") { NR++; fail("not-allowed", "the <" block "> block is not closed") }
    printf "%s", out
}
