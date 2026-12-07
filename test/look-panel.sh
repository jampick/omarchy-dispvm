#!/bin/bash
# Draws the panel's content in a plain window and saves a picture of it.
# `omarchy agent look plugin` draws only the bar button, and opening the real
# panel would take the keyboard. Run it inside a headless compositor so nothing
# shows on your desktop:
#
#   WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman sway -c CONF &
#   env -u HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY=wayland-N test/look-panel.sh
#
# where CONF holds one line, `output HEADLESS-1 resolution 1920x1080`.
#
#   test/look-panel.sh [--wait SECONDS] [--call 'js'] [--call-step N] [--pill]
#                      [--full] [--max-height PX] [--pad PX] [--out file.png]
#
# The picture is the panel on the theme's popup background, --pad pixels on
# each side (30 by default), and at most --max-height pixels of panel (720 by
# default). The panel's own row list scrolls past 440; --full lets it grow to
# all its rows, and then --max-height needs raising too. Colours come from the current Omarchy
# theme, read through qs.Commons from ~/.local/state/omarchy/current/theme, so
# keep HOME pointing at your own home. Set the sway output's scale to 2 for a
# 2x picture.
#
# --call runs JavaScript with `w` bound to the widget once its status has
# loaded, e.g. --call 'w.openPicker()' or --call 'w.picking = true; w.pickGroup = "CH"'.
# It runs at step 2 (a step is half a second); --call-step runs it later, after
# the first status has arrived, for example to put demo data in w.service.status.
# --pill draws the bar button instead of the panel.
set -uo pipefail
plugin=$(cd "$(dirname "$0")/.." && pwd)
out="${TMPDIR:-/tmp}/dispvm-panel.png" wait=3 call="" callstep=2 pill=false full=false maxh=720 pad=30
while (( $# )); do case $1 in
  --out) out=$2; shift 2 ;; --wait) wait=$2; shift 2 ;; --call) call=$2; shift 2 ;;
  --call-step) callstep=$2; shift 2 ;;
  --pill) pill=true; shift ;; --full) full=true; shift ;;
  --max-height) maxh=$2; shift 2 ;; --pad) pad=$2; shift 2 ;;
  *) echo "usage: $0 [--wait S] [--call JS] [--call-step N] [--pill] [--full] [--max-height PX] [--pad PX] [--out file]" >&2; exit 2 ;;
esac; done
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/config"
for item in "$OMARCHY_PATH"/shell/*; do
  [[ $(basename "$item") == "shell.qml" ]] || ln -s "$item" "$work/config/$(basename "$item")"
done
url=$(jq -Rn --arg p "$plugin/Panel.qml" '"file://" + ($p | split("/") | map(@uri) | join("/"))')
shot=$(jq -Rn --arg p "$work/shot.png" '$p')
steps=$(( wait * 2 + 2 ))
cat > "$work/config/shell.qml" <<QML
import QtQuick
import Quickshell
import qs.Commons as Commons
ShellRoot {
  id: root
  property var w
  property var c
  property int step: 0
  FloatingWindow {
    implicitWidth: 420 + 2 * $pad; implicitHeight: $maxh + 2 * $pad
    color: Commons.Color.popups.background
    // The grab is of this frame, not the window, so it carries the background
    // itself; without it the picture is transparent around the text.
    Rectangle {
      id: frame
      width: host.width + 2 * $pad; height: host.height + 2 * $pad
      color: Commons.Color.popups.background
      Item { id: host; x: $pad; y: $pad; width: $pill ? Math.max(40, root.c ? root.c.implicitWidth : 40) : 420; height: root.c ? Math.min($maxh, root.c.implicitHeight) : 100 }
    }
  }
  Item { id: hidden; visible: false }
  Timer {
    interval: 500; repeat: true; running: true
    onTriggered: {
      if (root.step === 0) {
        var comp = Qt.createComponent($url)
        if (comp.status !== Component.Ready) { console.log("LOOK_ERROR " + comp.errorString()); Qt.quit(); return }
        root.w = comp.createObject(hidden, { moduleName: "preview" })
      } else if (root.step === $callstep) {
        var w = root.w
        $call
      } else if (root.step === 3) {
        if ($pill) { root.w.parent = host; root.w.width = root.w.implicitWidth; root.w.height = root.w.implicitHeight; root.c = root.w }
        else { root.c = root.w.previewContent(); root.c.parent = host }
        if ($full && root.c.rowList) root.c.rowList.height = Qt.binding(function() { return root.c.rowList.contentHeight })
      } else if (root.step === $steps) {
        frame.grabToImage(function(r) { r.saveToFile($shot); console.log("LOOK_SAVED"); Qt.quit() })
      }
      root.step++
    }
  }
}
QML
if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
  echo "look-panel.sh: run this inside a headless compositor, not on the desktop (see the top of this file)" >&2
  exit 2
fi
QT_QPA_PLATFORMTHEME= QT_STYLE_OVERRIDE= timeout 40 quickshell -p "$work/config" --no-color >"$work/log" 2>&1 </dev/null &
for _ in $(seq 80); do grep -qE "LOOK_SAVED|LOOK_ERROR" "$work/log" 2>/dev/null && break; sleep 0.5; done
sleep 0.3
pgrep -f -- "quickshell -p $work/config" | xargs -r kill 2>/dev/null
grep -E "WARN|ERROR" "$work/log" | grep -F "$plugin" | sed -E 's/^ *(WARN|ERROR)[^:]*: //' | sort -u | head -20
grep "LOOK_ERROR" "$work/log"
[ -s "$work/shot.png" ] && cp "$work/shot.png" "$out" && echo "screenshot: $out"
