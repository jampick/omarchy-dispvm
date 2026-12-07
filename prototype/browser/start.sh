#!/bin/bash
# Runs inside the VM as root, then drops to the unprivileged "web" user.
#   ENGINE=chromium|firefox   DISPLAY_BRIDGE=ip:port   PROXY_HOSTPORT=ip:port
set -u
ENGINE="${ENGINE:-firefox}"
rt=/run/user/1000
# Local sockets do not work on the VM's shared root filesystem, so the runtime
# directory has to be a real in-memory filesystem inside the guest.
mkdir -p "$rt" && mount -t tmpfs -o mode=700,uid=1000,gid=1000 tmpfs "$rt" || exit 1
# A disposable VM gets a fresh in-memory home; a kept one has its volume here.
mountpoint -q /home/web || mount -t tmpfs -o mode=700,uid=1000,gid=1000,size=2g tmpfs /home/web
chown web:web /home/web
sed -i "s|PROXY_HOSTPORT|${PROXY_HOSTPORT}|" /usr/lib/firefox/distribution/policies.json 2>/dev/null || true
setpriv --reuid web --regid web --init-groups socat UNIX-LISTEN:"$rt/wp.sock",fork TCP:"${DISPLAY_BRIDGE}" &
for i in $(seq 50); do [ -S "$rt/wp.sock" ] && break; sleep 0.1; done

case "$ENGINE" in
  chromium)
    browser=(chromium --ozone-platform=wayland --user-data-dir=/home/web/chromium
             --proxy-server="http://${PROXY_HOSTPORT}" --no-first-run --no-default-browser-check
             --password-store=basic --force-webrtc-ip-handling-policy=disable_non_proxied_udp
             --disable-gpu "$@") ;;
  *)
    browser=(firefox --no-remote "$@") ;;
esac
exec setpriv --reuid web --regid web --init-groups env HOME=/home/web XDG_RUNTIME_DIR="$rt" \
    waypipe --no-gpu -s "$rt/wp.sock" server -- "${browser[@]}"
