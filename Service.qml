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
  // Launches whose window has not mapped yet; they are in vms too, with a stage.
  readonly property int startingCount: status.starting
  readonly property var settingsData: status.settings
  readonly property bool ready: status.valid && status.doctor.ready
  readonly property var setupNeeds: status.valid ? Model.setupNeeds(status.doctor) : []
  // The provider in use (settings, or the first ready one with "auto"), as
  // bin/dispvm decided it, and what that provider declares about itself.
  readonly property var providers: status.providers
  readonly property string providerId: status.provider
  readonly property var provider: Model.findProvider(status, status.provider)
  // The saved location choice for that provider, or null.
  readonly property var location: status.location && status.location.provider === status.provider ? status.location : null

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

  readonly property var engines: ["chromium", "firefox", "tor"]
  function cycleEngine(step) {
    var i = Math.max(0, engines.indexOf(status.settings.engine))
    setOption("engine", engines[(i + (step < 0 ? engines.length - 1 : 1)) % engines.length])
  }
  function toggleVpn() { setOption("vpn", !status.settings.vpn) }

  // The Keys and Coloured borders options: bin/dispvm writes or removes its
  // marked block in ~/.config/hypr and reloads Hyprland. Lines the user wrote
  // by hand ("hand") are theirs, so the switch does nothing then. "browser"
  // makes the disposable browser the desktop's default, and back.
  readonly property bool desktopBusy: desktopProc.running
  function toggleDesktop(option) {
    if (desktopProc.running || ["keys", "borders", "browser"].indexOf(option) === -1) return
    var state = status.desktop[option]
    if (state === "hand") return
    var next = JSON.parse(JSON.stringify(status))
    next.desktop[option] = state === "on" ? "off" : "on"
    status = next
    lastError = ""
    lastErrorMessage = ""
    desktopProc.command = [root.runner, root.dispvm, option === "browser" ? "default-browser" : option, state === "on" ? "off" : "on", "--json"]
    desktopProc.running = true
  }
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

  // mode: "random" (anywhere), "group" (random in group), "fastest" or "item".
  // It is saved and applies to windows opened from now on.
  function selectLocation(mode, group, item) {
    if (selectProc.running) return
    lastError = ""
    lastErrorMessage = ""
    var args = mode === "random" ? ["--random"]
      : mode === "group" ? [String(group), "--random"]
      : mode === "fastest" ? [String(group)]
      : [String(group), String(item)]
    selectProc.command = [root.runner, root.dispvm, "vpn", "select"].concat(args)
    selectProc.running = true
  }

  // Things that want a real terminal: a build that prints for minutes, and a
  // paste that must never pass through the shell.
  function openTerminal(args) {
    var script = '"$@"; echo; read -rp "Done. Press Enter to close this window. "'
    Quickshell.execDetached(["xdg-terminal-exec", "--", "bash", "-c", script, "dispvm"].concat(args))
  }
  // Installs what is missing with sudo pacman, in the terminal so the password
  // prompt is there to see, then builds the images.
  function runSetup() { openTerminal([root.dispvm, "setup"]) }
  // The provider in use asks for what it needs (files, a paste, a password).
  function importForProvider() { openTerminal([root.dispvm, "vpn", "import"]) }

  // "Add your own VPN": the desktop's file picker, then bin/dispvm tells
  // WireGuard from OpenVPN, imports, and switches provider and location. A
  // terminal opens only when there is no picker, or for an OpenVPN password.
  // addDone(reopen) lets the panel come back with the launch row ready.
  readonly property bool adding: addProc.running
  signal addDone(bool reopen)
  function addOwnVpn(title) {
    if (addProc.running) return
    lastError = ""
    lastErrorMessage = ""
    addProc.command = [root.runner, root.dispvm, "vpn", "add", "--json", "--title", String(title)]
    addProc.running = true
  }
  function addFinished(text) {
    var r = Model.parseAddResult(text)
    if (r.ok && r.needsAuth) {
      openTerminal([root.dispvm, "vpn", "import", "--auth"].concat(r.authGroup !== "" ? [r.authGroup] : []))
      addDone(false)
    } else if (r.ok || r.reason === "cancelled") {
      addDone(true)
    } else if (r.reason === "needs-terminal") {
      openTerminal([root.dispvm, "vpn", "add"])
      addDone(false)
    } else {
      lastError = r.reason
      lastErrorMessage = r.message
      addDone(true)
    }
  }

  // Keep the next VPN window's tunnel ready (bin/dispvm warm), so a launch
  // does not wait on the VPN provider. warm does nothing when the VPN is off,
  // the provider shares one tunnel, or a fresh one is already there.
  function warm() { Quickshell.execDetached([root.dispvm, "warm"]) }

  Component.onCompleted: { refresh(); warm() }

  onPanelOpenChanged: if (panelOpen) { refresh(); warm() }

  Timer {
    interval: 3600000
    running: true
    repeat: true
    onTriggered: root.warm()
  }

  Timer {
    // The launcher pings when the VM is up, which takes a few seconds; this
    // only clears "Starting" if it never does (a failed launch notifies).
    id: launchSettle
    interval: 20000
    onTriggered: { root.launching = false; root.refresh() }
  }

  Timer {
    interval: root.panelOpen || root.startingCount > 0 ? 4000 : 30000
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
    id: desktopProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var r = Model.parseResult(text)
        if (!r.ok) { root.lastError = r.reason; root.lastErrorMessage = r.message }
      }
    }
    onExited: root.refresh()
  }

  Process {
    id: addProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.addFinished(text)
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
