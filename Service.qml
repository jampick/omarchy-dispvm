import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// Process handling for the Disposable VM widget. Everything goes through
// bin/dispvm, which owns podman, the exits and the VPN providers; this file
// only runs it and keeps the last good answer.
//
// It polls nothing while idle. The launcher pings the shell over IPC
// (`omarchy-shell jampick.dispvm refresh`) when a VM starts or stops, so the
// bar count follows without a timer. A slow check runs only while VMs are up,
// to catch one that was killed from outside, and a faster one only while the
// panel is open.
Item {
  id: root

  property bool panelOpen: false

  readonly property string pluginDir: decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "")).replace(/\/+$/, "")
  readonly property string dispvm: pluginDir + "/bin/dispvm"
  readonly property string runner: pluginDir + "/bin/dispvm-run"

  property var status: Model.emptyStatus()
  readonly property var vms: status.vms
  readonly property var settingsData: status.settings
  readonly property bool ready: status.valid && status.doctor.ready
  readonly property var setupNeeds: status.valid ? Model.setupNeeds(status.doctor) : []
  readonly property string vpnLabel: status.vpn && status.vpn.provider === status.settings.provider ? status.vpn.label : ""

  property var providers: []
  property var locations: []
  property string locationsReason: ""
  property bool locationsLoaded: false

  // Reason code of the last failed action, translated by the panel.
  property string lastError: ""
  property bool launching: false
  readonly property bool loadingLocations: locationsProc.running
  readonly property bool applying: selectProc.running
  readonly property bool settingBusy: setProc.running

  function refresh() {
    if (statusProc.running) { statusAgain = true; return }
    statusProc.running = true
  }
  property bool statusAgain: false

  function launch(extra) {
    lastError = ""
    launching = true
    launchSettle.restart()
    // Detached: the launcher runs as long as the browser window is open.
    Quickshell.execDetached([root.dispvm, "launch"].concat(extra || []))
  }

  function stopVm(id) {
    if (!/^[0-9a-f]{8}$/.test(String(id)) && id !== "all") return
    Quickshell.execDetached([root.dispvm, "stop", id])
  }

  function setOption(key, value) {
    if (setProc.running) return
    setProc.command = [root.runner, root.dispvm, "set", key, String(value)]
    // Show the change at once; the next status read confirms or reverts it.
    var next = JSON.parse(JSON.stringify(status))
    next.settings[key] = value
    status = next
    setProc.running = true
  }

  function cycleEngine() { setOption("engine", status.settings.engine === "chromium" ? "firefox" : "chromium") }
  function toggleVpn() { setOption("vpn", !status.settings.vpn) }
  function cycleProvider() {
    if (providers.length < 2) return
    var i = 0
    for (var k = 0; k < providers.length; k++) if (providers[k].id === status.settings.provider) i = k
    setOption("provider", providers[(i + 1) % providers.length].id)
    locations = []
    locationsLoaded = false
  }

  function loadLocations() {
    if (locationsProc.running) return
    locationsReason = ""
    locationsProc.running = true
  }

  function selectLocation(group, item) {
    if (selectProc.running) return
    lastError = ""
    selectProc.command = [root.runner, root.dispvm, "vpn", "select", String(group), String(item || "")]
    selectProc.running = true
  }

  // Things that want a real terminal: a build that prints for minutes, and a
  // paste that must never pass through the shell.
  function openTerminal(args) {
    var script = '"$@"; echo; read -rp "Done. Press Enter to close this window. "'
    Quickshell.execDetached(["xdg-terminal-exec", "--", "bash", "-c", script, "dispvm"].concat(args))
  }
  function buildImages() { openTerminal([root.dispvm, "build"]) }
  function addWireguardConfig() { openTerminal([root.pluginDir + "/providers/wireguard", "import"]) }

  Component.onCompleted: { refresh(); providersProc.running = true }

  onPanelOpenChanged: if (panelOpen) refresh()

  Timer {
    // The launcher pings when the VM is up, which takes a few seconds; this
    // only clears "Starting" if it never does (a failed launch notifies).
    id: launchSettle
    interval: 20000
    onTriggered: { root.launching = false; root.refresh() }
  }

  Timer {
    interval: root.panelOpen ? 4000 : 30000
    running: root.panelOpen || root.vms.length > 0
    repeat: true
    onTriggered: root.refresh()
  }

  Process {
    id: statusProc
    command: [root.runner, root.dispvm, "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var next = Model.parseStatus(text)
        if (next.valid) {
          if (next.vms.length > root.status.vms.length) root.launching = false
          root.status = next
        }
      }
    }
    onExited: if (root.statusAgain) { root.statusAgain = false; Qt.callLater(root.refresh) }
  }

  Process {
    id: providersProc
    command: [root.runner, root.dispvm, "vpn", "providers"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var list = []
        try { list = JSON.parse(text) } catch (e) { list = [] }
        var clean = []
        for (var i = 0; list instanceof Array && i < list.length && i < 16; i++) {
          var p = list[i] || {}
          if (/^[a-z0-9-]{1,32}$/.test(String(p.id || "")) && typeof p.name === "string")
            clean.push({ id: p.id, name: p.name.slice(0, 48) })
        }
        root.providers = clean
      }
    }
  }

  Process {
    id: setProc
    stdout: StdioCollector { waitForEnd: true }
    onExited: root.refresh()
  }

  Process {
    id: locationsProc
    command: [root.runner, root.dispvm, "vpn", "locations"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var r = Model.parseLocations(text)
        root.locations = r.groups
        root.locationsReason = r.ok ? "" : r.reason
        root.locationsLoaded = true
      }
    }
  }

  Process {
    id: selectProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var r = Model.parseResult(text)
        if (!r.ok) root.lastError = r.reason
      }
    }
    onExited: function(code) {
      if (code !== 0 && root.lastError === "") root.lastError = "error"
      root.refresh()
    }
  }
}
