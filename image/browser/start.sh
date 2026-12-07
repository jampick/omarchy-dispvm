#!/bin/bash
# Runs inside the VM as root, then drops to the unprivileged "web" user.
#   ENGINE=chromium|firefox|tor   DISPLAY_BRIDGE=ip:port   PROXY_HOSTPORT=ip:port
#                             (for tor, the SOCKS address of the window's tor exit)
#   THEME_COLOR=#rrggbb       COLOR_SCHEME=dark|light
set -u
ENGINE="${ENGINE:-chromium}"
THEME_COLOR="${THEME_COLOR:-}"
COLOR_SCHEME="${COLOR_SCHEME:-dark}"
[[ "$THEME_COLOR" =~ ^#[0-9a-fA-F]{6}$ ]] || THEME_COLOR=""
[[ "$COLOR_SCHEME" == light ]] || COLOR_SCHEME=dark
[[ "${PROXY_HOSTPORT:-}" =~ ^[0-9.]+:[0-9]+$ ]] || { echo "start.sh: bad PROXY_HOSTPORT" >&2; exit 1; }

rt=/run/user/1000
# Local sockets do not work on the VM's shared root filesystem, so the runtime
# directory has to be a real in-memory filesystem inside the guest.
mkdir -p "$rt" && mount -t tmpfs -o mode=700,uid=1000,gid=1000 tmpfs "$rt" || exit 1
# A fresh in-memory home every time: nothing the browser writes survives the VM.
mount -t tmpfs -o mode=700,uid=1000,gid=1000,size=2g tmpfs /home/web
chown web:web /home/web

# Per-launch policy: the Omarchy theme colour and light or dark, written as
# root so the browser treats it as managed and the page cannot change it.
if [ -n "$THEME_COLOR" ]; then
    printf '{"BrowserThemeColor": "%s", "BrowserColorScheme": "%s"}\n' "$THEME_COLOR" "$COLOR_SCHEME" \
        > /etc/chromium/policies/managed/theme.json
fi
sed -i "s|PROXY_HOSTPORT|${PROXY_HOSTPORT}|" /usr/lib/firefox/distribution/policies.json
# Firefox has no policy for a theme colour, so it gets light or dark only,
# through the GTK theme it reads its own colour scheme from.
gtk=Adwaita; [ "$COLOR_SCHEME" = dark ] && gtk=Adwaita:dark

setpriv --reuid web --regid web --init-groups socat UNIX-LISTEN:"$rt/wp.sock",fork TCP:"${DISPLAY_BRIDGE}" &
for _ in $(seq 50); do [ -S "$rt/wp.sock" ] && break; sleep 0.1; done

env=(HOME=/home/web XDG_RUNTIME_DIR="$rt" GTK_THEME="$gtk")
case "$ENGINE" in
  tor)
    # Stock Tor Browser: no theme, no policies, no flags, so it looks like
    # every other Tor Browser. It does not start a tor of its own; the window's
    # tor exit offers SOCKS at PROXY_HOSTPORT. It writes its profile next to
    # itself, so it runs from a copy in the in-memory home.
    [ -d /opt/tor-browser ] || { echo "start.sh: this image has no Tor Browser" >&2; exit 1; }
    setpriv --reuid web --regid web --init-groups cp -a /opt/tor-browser /home/web/tor-browser
    # TOR_PROVIDER=none: Tor Browser only sets its proxy and does not look for
    # a control port, which the VM is not given.
    env=(HOME=/home/web XDG_RUNTIME_DIR="$rt" TOR_PROVIDER=none TOR_SKIP_LAUNCH=1
         TOR_SOCKS_HOST="${PROXY_HOSTPORT%:*}" TOR_SOCKS_PORT="${PROXY_HOSTPORT#*:}")
    browser=(/home/web/tor-browser/Browser/start-tor-browser "$@") ;;
  firefox)
    browser=(firefox --no-remote "$@") ;;
  *)
    dark=(); [ "$COLOR_SCHEME" = dark ] && dark=(--force-dark-mode)
    browser=(chromium --ozone-platform=wayland --user-data-dir=/home/web/chromium
             --proxy-server="http://${PROXY_HOSTPORT}" --no-first-run --no-default-browser-check
             --password-store=basic --force-webrtc-ip-handling-policy=disable_non_proxied_udp --disable-gpu "${dark[@]}" "$@") ;;
esac
exec setpriv --reuid web --regid web --init-groups env "${env[@]}" \
    waypipe --no-gpu -s "$rt/wp.sock" server -- "${browser[@]}"
