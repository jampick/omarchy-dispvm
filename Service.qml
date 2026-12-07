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
  // The provider in use (settings, or the first ready one with "auto"), as
  // bin/dispvm decided it, and what that provider declares about itself.
  readonly property var providers: status.providers
  readonly property string providerId: status.provider
  readonly property var provider: Model.findProvider(status, status.provider)
  readonly property string vpnLabel: status.vpn && status.vpn.provider === status.provider ? status.vpn.label : ""

  property var locations: []
  property string locationsReason: ""
  property string locationsMessage: ""
  property bool locationsLoaded: false

  // Reason code of the last failed action, translated by the panel, and the
  // provider's own message for reasons the panel does not know.
  property string lastError: ""
  property string lastErrorMessage: ""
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
  function cycleProvider(step) {
    if (providers.length < 2) return
    var i = 0
    for (var k = 0; k < providers.length; k++) if (providers[k].id === providerId) i = k
    var next = providers[(i + (step < 0 ? providers.length - 1 : 1)) % providers.length].id
    var copy = JSON.parse(JSON.stringify(status))
    copy.provider = next
    status = copy
    setOption("provider", next)
    locations = []
    locationsLoaded = false
  }

  // A provider-declared option (NetShield, say). bin/dispvm checks it against
  // the provider's own list, and restarts only the VPN exit if it must.
  function setProviderOption(key, value) {
    if (setProc.running || !provider) return
    lastError = ""
    setProc.command = [root.runner, root.dispvm, "vpn", "option", String(key), String(value)]
    var next = JSON.parse(JSON.stringify(status))
    if (!next.settings.providerOptions[providerId]) next.settings.providerOptions[providerId] = {}
    next.settings.providerOptions[providerId][key] = String(value)
    status = next
    setProc.running = true
  }

  function loadLocations() {
    if (locationsProc.running) return
    locationsReason = ""
    locationsMessage = ""
    locationsProc.running = true
  }

  function selectLocation(group, item) {
    if (selectProc.running) return
    lastError = ""
    lastErrorMessage = ""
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
  // The provider in use asks for what it needs (files, a paste, a password).
  function importForProvider() { openTerminal([root.dispvm, "vpn", "import"]) }

  Component.onCompleted: refresh()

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
    id: setProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var r = Model.parseResult(text)
        if (!r.ok && text.trim() !== "") { root.lastError = r.reason; root.lastErrorMessage = r.message }
      }
    }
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
        root.locationsMessage = r.ok ? "" : r.message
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
        if (!r.ok) { root.lastError = r.reason; root.lastErrorMessage = r.message }
      }
    }
    onExited: function(code) {
      if (code !== 0 && root.lastError === "") root.lastError = "error"
      root.refresh()
    }
  }
}
