import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Bar button and panel for disposable browser VMs.
//
// The panel is one list of rows driven by a single cursor, shared by mouse
// and keyboard, the way the first-party panels work. In its main view the
// rows are: setup (only when something is missing), launch, browser, VPN,
// provider, location and the provider's own options (only with the VPN on),
// "Add your own VPN" (always), the running VMs (and launches still starting),
// then the Desktop options. The location picker swaps
// the same list for the provider's groups (countries, or folders of configs),
// then their items.
Panel {
  id: root
  moduleName: "jampick.dispvm"
  ipcTarget: "jampick.dispvm"
  manageIpc: false

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property var st: svc.status
  readonly property bool vpnOn: st.settings.vpn
  // Everything provider-specific comes from what the provider declares.
  readonly property var prov: svc.provider
  readonly property bool provReady: prov !== null && prov.ready
  readonly property bool torOn: st.settings.engine === "tor"
  readonly property bool needsLocation: vpnOn && svc.location === null

  // Items inside the lazily built content, null until it first exists.
  readonly property Item filterField: panel.loadedContent ? panel.loadedContent.filterField : null
  readonly property Item rowList: panel.loadedContent ? panel.loadedContent.rowList : null

  property bool cursorActive: false
  property int cursor: 0
  property bool picking: false
  property string pickGroup: ""
  property string query: ""
  property double now: Date.now()

  readonly property var filteredGroups: Model.filterGroups(svc.locations, query)
  readonly property var pickedGroup: {
    for (var i = 0; i < svc.locations.length; i++) if (svc.locations[i].id === pickGroup) return svc.locations[i]
    return null
  }
  readonly property var rows: picking ? pickerRows() : mainRows()

  function providerName(id) {
    for (var i = 0; i < svc.providers.length; i++) if (svc.providers[i].id === id) return svc.providers[i].name
    return id
  }

  // A provider's failure: the panel's own text for reasons it knows, the
  // provider's message for the rest.
  function reasonText(reason, message) {
    if (Model.isKnownReason(reason) || message === "") return strings.t(Model.reasonKey(reason))
    return message
  }

  // The saved location as words: random ones say so, the rest by name.
  function locationText(loc) {
    if (!loc) return ""
    if (loc.mode === "random") return strings.t("location.random")
    if (loc.mode === "group") return strings.t("location.randomIn").arg(loc.groupName || loc.group)
    if (loc.mode === "fastest") return strings.t("picker.fastest").arg(loc.groupName || loc.group)
    return loc.label || loc.itemName || loc.item
  }

  function mainRows() {
    var r = []
    var torMissing = st.valid && torOn && st.doctor.images && !st.doctor.tor
    if (st.valid && (svc.setupNeeds.length > 0 || torMissing)) {
      r.push({ kind: "header", text: strings.t("setup.title") })
      for (var s = 0; s < svc.setupNeeds.length; s++) r.push({ kind: "note", text: strings.t(svc.setupNeeds[s]) })
      if (torMissing) r.push({ kind: "note", text: strings.t("setup.tor") })
      r.push({ kind: "setup" })
    }
    r.push({ kind: "launch" })
    r.push({ kind: "header", text: strings.t("section.options") })
    r.push({ kind: "engine" })
    r.push({ kind: "vpn" })
    if (vpnOn) {
      if (svc.providers.length > 1) r.push({ kind: "provider" })
      if (svc.providers.length === 0) r.push({ kind: "note", text: strings.t("provider.none") })
      else if (prov && !prov.ready) {
        r.push({ kind: "note", text: reasonText(prov.reason, prov.message) })
        if (Model.showsImport(prov)) r.push({ kind: "addConfig" })
      }
      if (provReady) {
        r.push({ kind: "location" })
        for (var o = 0; o < prov.options.length; o++) r.push({ kind: "provOption", option: prov.options[o] })
        r.push({ kind: "note", text: prov.tunnel === "per-window" ? strings.t("tunnel.per-window").arg(prov.name) : strings.t("tunnel.per-location") })
      }
    }
    // Whatever provider is selected, and with the VPN off: a file from any VPN
    // is one step from a ready launch row.
    r.push({ kind: "addOwn" })
    if (svc.lastError !== "") r.push({ kind: "error", text: reasonText(svc.lastError, svc.lastErrorMessage) })
    if (svc.vms.length > 0) {
      r.push({ kind: "header", text: strings.t("section.running") })
      for (var i = 0; i < svc.vms.length; i++) r.push({ kind: "vm", vm: svc.vms[i] })
    }
    // Key bindings, borders and the default browser live in the user's own
    // config, so they are options here rather than lines to paste from the
    // README. Set once, so they go last, after what is running.
    r.push({ kind: "header", text: strings.t("section.desktop") })
    r.push({ kind: "desktop", option: "keys" })
    r.push({ kind: "desktop", option: "borders" })
    r.push({ kind: "desktop", option: "browser" })
    return r
  }

  function pickerRows() {
    var r = []
    if (svc.applying) return [{ kind: "note", text: strings.t("picker.applying") }]
    if (!svc.locationsLoaded) return [{ kind: "note", text: strings.t("picker.loading") }]
    if (svc.locationsReason !== "") {
      r.push({ kind: "error", text: reasonText(svc.locationsReason, svc.locationsMessage) })
      addRow(r)
      return r
    }
    // A provider with one group (config files) goes straight to its items.
    var single = svc.locations.length === 1
    var group = pickedGroup || (single ? svc.locations[0] : null)
    if (group) {
      if (pickedGroup && !single) r.push({ kind: "back" })
      if (single) r.push({ kind: "random" })
      else r.push({ kind: "randomGroup", group: group })
      if (prov && prov.fastest) r.push({ kind: "fastest", group: group })
      for (var i = 0; i < group.items.length; i++) r.push({ kind: "item", group: group, item: group.items[i] })
      addRow(r)
      return r
    }
    if (query === "") r.push({ kind: "random" })
    // The country in use goes first, so changing city there is one step.
    var current = svc.location ? svc.location.group : ""
    for (var c = 0; c < filteredGroups.length; c++) if (filteredGroups[c].id === current) r.push({ kind: "group", group: filteredGroups[c] })
    for (var g = 0; g < filteredGroups.length; g++) if (filteredGroups[g].id !== current) r.push({ kind: "group", group: filteredGroups[g] })
    if (filteredGroups.length === 0) r.push({ kind: "note", text: strings.t("picker.none") })
    if (query === "") addRow(r)
    return r
  }

  // The picker's last row: the provider's own import, or for the file
  // providers "Add your own VPN".
  function addRow(r) {
    if (Model.showsImport(prov)) r.push({ kind: "addConfig" })
    else if (prov && prov.byo) r.push({ kind: "addOwn" })
  }

  // The file picker is a window of its own, so the panel steps aside for it,
  // and comes back afterwards on the launch row.
  function addOwnVpn() {
    if (svc.adding) return
    if (picking) closePicker()
    root.close()
    svc.addOwnVpn(strings.t("add.own"))
  }

  function selectable(row) { return row && row.kind !== "header" && row.kind !== "note" && row.kind !== "error" }

  function firstSelectable() {
    for (var i = 0; i < rows.length; i++) if (selectable(rows[i])) return i
    return 0
  }

  function clampCursor() {
    if (cursor >= rows.length || !selectable(rows[cursor])) cursor = firstSelectable()
  }

  function moveCursor(dy) {
    cursorActive = true
    var i = cursor
    for (var n = 0; n < rows.length; n++) {
      i += dy
      if (i < 0 || i >= rows.length) return
      if (selectable(rows[i])) { cursor = i; if (rowList) rowList.positionViewAtIndex(i, ListView.Contain); return }
    }
  }

  function launchNow() {
    if (!svc.ready || (torOn && !st.doctor.tor)) return
    if (needsLocation) { openPicker(); return }
    svc.launch()
  }

  function openPicker() {
    picking = true
    pickGroup = ""
    query = ""
    cursor = 0
    svc.loadLocations()
    Qt.callLater(function() { if (root.filterField && root.filterField.visible) root.filterField.forceActiveFocus() })
  }

  function closePicker() {
    picking = false
    pickGroup = ""
    query = ""
    cursor = 0
    if (panel.loadedContent) panel.loadedContent.forceActiveFocus()
  }

  function back() {
    if (picking && pickGroup !== "" && svc.locations.length > 1) { pickGroup = ""; cursor = 0; return }
    if (picking) { closePicker(); return }
    root.close()
  }

  function choose(mode, group, item) {
    svc.selectLocation(mode, group ? group.id : "", item ? item.id : "")
  }

  function activate(row, dx) {
    if (!row) return
    switch (row.kind) {
    case "setup": svc.runSetup(); break
    case "launch": launchNow(); break
    case "engine": svc.cycleEngine(dx === undefined ? 1 : dx); break
    case "vpn": svc.toggleVpn(); break
    case "provider": svc.cycleProvider(dx === undefined ? 1 : dx); break
    case "provOption":
      svc.setProviderOption(row.option.key, Model.nextChoice(row.option, Model.optionValue(st, svc.providerId, row.option), dx === undefined ? 1 : dx))
      break
    case "location": openPicker(); break
    case "vm": break  // closing takes x, Delete or the row's button, never Enter
    case "back": back(); break
    case "group":
      pickGroup = row.group.id
      cursor = 0
      Qt.callLater(function() { root.cursor = root.firstSelectable() })
      break
    case "random": choose("random", null, null); break
    case "randomGroup": choose("group", row.group, null); break
    case "fastest": choose("fastest", row.group, null); break
    case "item": choose("item", row.group, row.item); break
    case "desktop": svc.toggleDesktop(row.option); break
    case "addConfig": svc.importForProvider(); break
    case "addOwn": addOwnVpn(); break
    }
  }

  function engineGlyph(engine) {
    return engine === "firefox" ? "\u{F0239}" : engine === "tor" ? "\u{F371}" : "\u{F02AF}"
  }

  // What a row shows. Glyphs are Material Design icons from the Nerd Font.
  function view(row) {
    var v = { glyph: "", label: "", detail: "", value: "", toggle: false, checked: false, busy: false, action: "", tone: "normal" }
    switch (row.kind) {
    case "header": v.label = row.text; break
    case "note": v.label = row.text; v.tone = "dim"; break
    case "error": v.label = row.text; v.tone = "urgent"; break
    case "setup":
      v.glyph = "\u{F05B7}"
      v.label = strings.t(st.doctor.podman && st.doctor.krun && st.doctor.secctx ? "setup.build" : "setup.run")
      break
    case "launch":
      v.glyph = svc.launching ? "\u{F14DE}" : "\u{F0415}"
      v.label = svc.launching ? strings.t("launching") : strings.t("launch")
      var where = (prov ? prov.name + ", " : "") + locationText(svc.location)
      if (torOn) v.detail = !vpnOn ? strings.t("launch.tor") : (svc.location ? strings.t("launch.torVpn").arg(where) : strings.t("launch.noLocation"))
      else v.detail = !vpnOn ? strings.t("launch.open") : (svc.location ? strings.t("launch.vpn").arg(where) : strings.t("launch.noLocation"))
      break
    case "engine":
      v.glyph = engineGlyph(st.settings.engine)
      v.label = strings.t("option.browser")
      v.value = strings.t("engine." + st.settings.engine)
      v.detail = torOn ? strings.t("engine.tor.detail") : ""
      break
    case "vpn":
      v.glyph = vpnOn ? "\u{F099D}" : "\u{F059F}"
      v.label = strings.t("option.vpn")
      v.detail = strings.t(torOn ? (vpnOn ? "option.vpn.tor.on" : "option.vpn.tor.off") : (vpnOn ? "option.vpn.on" : "option.vpn.off"))
      v.toggle = true
      v.checked = vpnOn
      v.busy = svc.settingBusy
      break
    case "provider":
      v.glyph = "\u{F0582}"
      v.label = strings.t("option.provider")
      v.value = prov ? prov.name : ""
      v.detail = st.settings.provider === "auto" && provReady ? strings.t("provider.auto") : ""
      v.tone = provReady ? "normal" : "urgent"
      break
    case "provOption":
      v.glyph = "\u{F099D}"
      v.label = row.option.label
      v.detail = row.option.help
      v.value = Model.optionLabel(row.option, Model.optionValue(st, svc.providerId, row.option))
      break
    case "location":
      v.glyph = "\u{F0352}"
      v.label = strings.t("option.location")
      v.value = svc.location ? locationText(svc.location) : strings.t("option.location.none")
      v.detail = svc.location ? strings.t("option.location.detail") : ""
      v.tone = svc.location ? "normal" : "urgent"
      break
    case "desktop":
      var dstate = st.desktop[row.option]
      v.glyph = row.option === "keys" ? "\u{F030C}" : row.option === "borders" ? "\u{F00CE}" : "\u{F059F}"
      v.label = strings.t("desktop." + row.option)
      v.detail = dstate === "hand" ? strings.t("desktop." + row.option + ".hand")
        // With the default browser disposable too, Super+Shift+B is no longer the normal one.
        : row.option === "keys" && st.desktop.browser === "on" ? strings.t("desktop.keys.detail.allDisposable")
        : strings.t("desktop." + row.option + ".detail")
      v.toggle = true
      v.checked = dstate !== "off"
      v.busy = svc.desktopBusy
      break
    case "vm":
      v.glyph = engineGlyph(row.vm.engine)
      v.label = (row.vm.num ? row.vm.num + " · " : "") + strings.t("engine." + row.vm.engine) + " · " + strings.t("net." + row.vm.net)
      // Still starting: what it is doing, in place of where it went and its age.
      var stage = Model.stageText(row.vm)
      if (stage) {
        var stext = strings.t(stage.key)
        for (var sa = 0; sa < stage.args.length; sa++)
          stext = stext.arg(typeof stage.args[sa] === "number" ? Commons.I18n.formatNumber(stage.args[sa]) : stage.args[sa])
        v.detail = stext
        v.value = strings.t("vm.starting")
        v.action = "\u{F0156}"
        break
      }
      // Where it really went: "random" is a new place every launch.
      v.detail = row.vm.location
      if (row.vm.sharedWith > 0) v.detail += (v.detail !== "" ? " · " : "") + strings.tn("vm.shared", row.vm.sharedWith).arg(Commons.I18n.formatNumber(row.vm.sharedWith))
      var m = Model.minutesSince(row.vm.started, root.now)
      v.value = m < 1 ? strings.t("vm.justNow") : strings.tn("vm.age", m).arg(Commons.I18n.formatNumber(m))
      v.action = "\u{F0156}"
      break
    case "back": v.glyph = Commons.I18n.rightToLeft ? "\u{F0142}" : "\u{F0141}"; v.label = strings.t("picker.back"); break
    case "group":
      v.glyph = "\u{F01E7}"
      v.label = row.group.name
      v.value = row.group.items.length > 0 ? Commons.I18n.formatNumber(row.group.items.length) + " " + (Commons.I18n.rightToLeft ? "\u{F0141}" : "\u{F0142}") : ""
      break
    case "random":
      v.glyph = "\u{F049D}"
      v.label = strings.t("picker.random")
      v.detail = strings.t("picker.randomDetail")
      if (Model.isChosen(svc.location, svc.providerId, "random")) v.action = "\u{F012C}"
      break
    case "randomGroup":
      v.glyph = "\u{F049D}"
      v.label = strings.t("picker.randomIn").arg(row.group.name)
      v.detail = strings.t("picker.randomDetail")
      if (Model.isChosen(svc.location, svc.providerId, "group", row.group.id)) v.action = "\u{F012C}"
      break
    case "fastest":
      v.glyph = "\u{F14DE}"
      v.label = strings.t("picker.fastest").arg(row.group.name)
      if (Model.isChosen(svc.location, svc.providerId, "fastest", row.group.id)) v.action = "\u{F012C}"
      break
    case "item":
      v.glyph = "\u{F0352}"
      v.label = row.item.name
      v.value = row.item.load >= 0 ? strings.t("picker.load").arg(Commons.I18n.formatNumber(row.item.load)) : ""
      if (Model.isChosen(svc.location, svc.providerId, "item", row.group.id, row.item.id)) v.action = "\u{F012C}"
      break
    case "addConfig": v.glyph = "\u{F0415}"; v.label = prov ? prov.importLabel : ""; break
    case "addOwn":
      v.glyph = "\u{F0415}"
      v.label = strings.t("add.own")
      v.detail = svc.adding ? strings.t("add.own.waiting") : strings.t("add.own.detail")
      break
    }
    return v
  }

  onRowsChanged: clampCursor()
  onOpenedChanged: {
    if (opened) {
      cursorActive = false
      if (picking) closePicker()
      now = Date.now()
      cursor = firstSelectable()
      Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
    }
  }

  // For test/look-panel.sh: builds the panel's content without opening the
  // layer-shell window, so it can be drawn somewhere that takes no focus.
  function previewContent() { return panel.ensureContent() }
  property alias service: svc

  Service {
    id: svc
    panelOpen: root.opened
    // A location chosen in the picker takes the panel back to the main view.
    onApplyingChanged: if (!applying && root.picking && lastError === "") root.closePicker()
    onAddDone: function(reopen) {
      if (!reopen) return
      root.open()
      Qt.callLater(function() { root.cursorActive = true; root.cursor = root.firstSelectable() })
    }
  }

  Timer {
    interval: 30000
    running: root.opened && svc.vms.length > 0
    repeat: true
    onTriggered: root.now = Date.now()
  }

  property bool pulse: false
  Timer {
    interval: 600
    repeat: true
    running: svc.startingCount > 0 && !Style.reduceMotion
    onTriggered: root.pulse = !root.pulse
    onRunningChanged: if (!running) root.pulse = false
  }

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function launch(): string { root.launchNow(); return "ok" }
    function refresh(): string { svc.refresh(); return "ok" }
    function status(): string { return String(svc.vms.length) + " running, " + String(svc.startingCount) + " starting" }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F05F9}"
    labelText: svc.vms.length > 0 && !vertical ? Commons.I18n.formatNumber(svc.vms.length) : ""
    tooltipText: svc.startingCount > 0 ? strings.tn("tooltip.starting", svc.startingCount).arg(Commons.I18n.formatNumber(svc.startingCount))
      : svc.vms.length > 0 ? strings.tn("tooltip.running", svc.vms.length).arg(Commons.I18n.formatNumber(svc.vms.length)) : strings.t("tooltip")
    // While a VM starts the mark breathes, through the button's own dimmed
    // state and its fade. With reduced motion it stays dimmed instead.
    dimmed: svc.startingCount > 0 && (Style.reduceMotion || root.pulse)
    onPressed: function(b) {
      if (b === Qt.RightButton) root.launchNow()
      else if (b === Qt.MiddleButton) svc.refresh()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(600))

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias filterField: filter
      property alias rowList: list
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      blocked: filter.activeFocus
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) { root.cursorActive = true; root.clampCursor(); return }
        if (dy !== 0) { root.moveCursor(dy); return }
        var row = root.rows[root.cursor]
        if (root.picking && dx < 0) root.back()
        else if (row && (row.kind === "engine" || row.kind === "provider" || row.kind === "provOption" || row.kind === "group")) root.activate(row, dx)
        else if (row && row.kind === "vpn" && (dx > 0) !== root.vpnOn) svc.toggleVpn()
      }
      onActivateRequested: { if (!root.cursorActive) { root.cursorActive = true; root.clampCursor() } root.activate(root.rows[root.cursor]) }
      onCloseRequested: root.back()
      onDeleteRequested: {
        var row = root.rows[root.cursor]
        if (row && row.kind === "vm") svc.stopVm(row.vm.id)
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (root.picking) {
          if (t === "/") filter.forceActiveFocus()
          return
        }
        if (t === "n" || t === "N") root.launchNow()
        else if (t === "v" || t === "V") svc.toggleVpn()
        else if (t === "b" || t === "B") svc.cycleEngine(1)
        else if (t === "p" || t === "P") root.openPicker()
        else if (t === "a" || t === "A") root.addOwnVpn()
        else if (t === "r" || t === "R") svc.refresh()
      }

      Column {
        id: column
        width: parent.width
        spacing: Style.space(10)

        PanelHero {
          id: hero
          width: parent.width
          title: root.picking ? strings.t("picker.title") : strings.t("title")
          meta: root.picking ? (root.prov ? root.prov.name : "")
            : (svc.vms.length > 0 ? strings.tn("meta.running", svc.vms.length).arg(Commons.I18n.formatNumber(svc.vms.length)) : strings.t("meta.idle"))
          foreground: root.foreground
          fontFamily: root.fontFamily
          iconComponent: Component {
            Text {
              textFormat: Text.PlainText
              text: "\u{F05F9}"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.display
            }
          }
        }

        TextField {
          id: filter
          visible: root.picking && root.pickGroup === "" && svc.locations.length > 1 && !svc.applying
          width: parent.width
          foreground: root.foreground
          placeholderText: strings.t("picker.search")
          text: root.query
          onTextChanged: { root.query = text; root.cursor = 0; root.clampCursor() }
          onVisibleChanged: if (!visible && text !== "") text = ""
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
              root.cursorActive = true
              root.moveCursor(event.key === Qt.Key_Down ? 1 : -1)
              event.accepted = true
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              root.cursorActive = true
              root.activate(root.rows[root.cursor])
              event.accepted = true
            } else if (event.key === Qt.Key_Escape) {
              keyCatcher.forceActiveFocus()
              root.back()
              event.accepted = true
            }
          }
        }

        ListView {
          id: list
          width: parent.width
          height: Math.min(contentHeight, Style.space(440))
          clip: true
          interactive: contentHeight > height
          boundsBehavior: Flickable.StopAtBounds
          spacing: Style.space(2)
          model: root.rows
          ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
          delegate: Row_ {
            required property var modelData
            required property int index
            width: list.width
            row: modelData
            rowIndex: index
          }
        }

        Text {
          textFormat: Text.PlainText
          visible: !root.picking
          width: parent.width
          text: strings.t("keys")
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          horizontalAlignment: Text.AlignHCenter
          elide: Text.ElideRight
        }
      }
    }
  }

  // One row of the list. Headers and notes are plain text; everything else is
  // a cursor target with a glyph, a label, an optional detail line, and on the
  // trailing edge a value, a switch, or an action button.
  component Row_: Item {
    id: rowItem
    property var row: ({})
    property int rowIndex: 0
    readonly property var v: root.view(row)
    readonly property bool isText: row.kind === "header" || row.kind === "note" || row.kind === "error"

    implicitHeight: isText ? textLine.implicitHeight + Style.space(row.kind === "header" ? 10 : 4) : surface.implicitHeight

    PanelSectionHeader {
      visible: rowItem.row.kind === "header"
      anchors.bottom: parent.bottom
      width: parent.width
      text: rowItem.row.kind === "header" ? rowItem.v.label : ""
      foreground: root.foreground
      fontFamily: root.fontFamily
    }

    Text {
      id: textLine
      visible: rowItem.row.kind === "note" || rowItem.row.kind === "error"
      width: parent.width
      textFormat: Text.PlainText
      text: rowItem.v.label
      color: rowItem.v.tone === "urgent" ? root.urgent : root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      wrapMode: Text.WordWrap
      leftPadding: Style.space(10)
      rightPadding: Style.space(10)
    }

    CursorSurface {
      id: surface
      visible: !rowItem.isText
      anchors.fill: parent
      implicitHeight: content.implicitHeight + Style.spacing.rowPaddingX
      hasCursor: root.cursorActive && root.cursor === rowItem.rowIndex
      foreground: root.foreground

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: { root.cursorActive = true; root.cursor = rowItem.rowIndex }
        onClicked: if (rowItem.row.kind !== "vm") root.activate(rowItem.row)
      }

      RowLayout {
        id: content
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        spacing: Style.space(10)

        Text {
          textFormat: Text.PlainText
          text: rowItem.v.glyph
          visible: text !== ""
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.icon
          Layout.alignment: Qt.AlignVCenter
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: Style.space(1)

          Text {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: rowItem.v.label
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            elide: Text.ElideRight
          }

          Text {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            visible: text !== ""
            text: rowItem.v.detail
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }
        }

        Text {
          textFormat: Text.PlainText
          visible: text !== ""
          text: rowItem.v.value
          color: rowItem.v.tone === "urgent" ? root.urgent : root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideRight
          Layout.maximumWidth: rowItem.width * 0.5
          Layout.alignment: Qt.AlignVCenter
        }

        ToggleSwitch {
          visible: rowItem.v.toggle
          checked: rowItem.v.checked
          busy: rowItem.v.busy
          interactive: false
          foreground: root.foreground
          Layout.alignment: Qt.AlignVCenter
        }

        PanelActionButton {
          visible: rowItem.v.action !== ""
          iconText: rowItem.v.action
          tooltipText: rowItem.row.kind === "vm" ? strings.t("vm.close") : ""
          foreground: root.foreground
          fontFamily: root.fontFamily
          Layout.alignment: Qt.AlignVCenter
          onClicked: if (rowItem.row.kind === "vm") svc.stopVm(rowItem.row.vm.id)
        }
      }
    }
  }
}
