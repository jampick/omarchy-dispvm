// Pure parsing and formatting for the Disposable VM panel. No QML, no I/O, so
// it runs under Node for the tests in test/model.test.js.
//
// Everything parsed here comes from bin/dispvm and the VPN providers, which
// may be any program the user installed, and whose location lists can come
// from data a VPN service serves over the network. So
// every field is checked for type and bounded in size before the panel shows
// it, and anything that fails a check is dropped rather than guessed at.

var MAX_GROUPS = 300
var MAX_ITEMS = 200
var MAX_VMS = 64
var MAX_NAME = 64
var MAX_PROVIDERS = 16
var MAX_OPTIONS = 8
var MAX_CHOICES = 12
var ENGINES = ["chromium", "firefox", "tor"]
var NETS = ["open", "vpn", "tor", "tor-vpn"]
var LOCATION_MODES = ["random", "group", "fastest", "item"]
// What a launch is doing before its window maps; see "launch progress" in bin/dispvm.
var STAGES = ["prepare", "vpn", "tor", "vm", "window"]
var DESKTOP_STATES = ["on", "off", "hand"]

function _json(text) {
  try { return JSON.parse(String(text || "")) } catch (e) { return null }
}

function _str(value, max) {
  if (typeof value !== "string") return ""
  var s = value.replace(/[\u0000-\u001f\u007f]/g, "")
  return s.length > max ? s.slice(0, max) : s
}

function _int(value, lo, hi, fallback) {
  var n = Number(value)
  if (!isFinite(n)) return fallback
  n = Math.round(n)
  return n < lo || n > hi ? fallback : n
}

function emptyStatus() {
  return {
    valid: false,
    settings: { engine: "chromium", vpn: false, provider: "auto", providerOptions: {} },
    doctor: { podman: false, krun: false, waypipe: false, secctx: false, images: false, tun: false, kvm: false, tor: false, ready: false },
    providers: [],
    provider: "",
    location: null,
    vms: [],
    starting: 0,
    desktop: { keys: "off", borders: "off", browser: "off" },
    theme: { color: "", scheme: "dark" }
  }
}

// `dispvm status`: one JSON object.
function parseStatus(text) {
  var raw = _json(text)
  var s = emptyStatus()
  if (!raw || typeof raw !== "object") return s
  s.valid = true

  var set = raw.settings || {}
  s.settings.engine = ENGINES.indexOf(set.engine) !== -1 ? set.engine : "chromium"
  s.settings.vpn = set.vpn === true
  s.settings.provider = /^[a-z0-9-]{1,32}$/.test(String(set.provider || "")) ? set.provider : "auto"
  var po = set.providerOptions && typeof set.providerOptions === "object" ? set.providerOptions : {}
  for (var pid in po) {
    if (!/^[a-z0-9-]{1,32}$/.test(pid) || !po[pid] || typeof po[pid] !== "object") continue
    s.settings.providerOptions[pid] = {}
    for (var ok in po[pid]) if (/^[a-z][a-z0-9_]{0,31}$/.test(ok)) s.settings.providerOptions[pid][ok] = _str(String(po[pid][ok]), 64)
  }

  var plist = raw.providers instanceof Array ? raw.providers : []
  for (var pi = 0; pi < plist.length && s.providers.length < MAX_PROVIDERS; pi++) {
    var pv = parseProvider(plist[pi])
    if (pv) s.providers.push(pv)
  }
  s.provider = /^[a-z0-9-]{1,32}$/.test(String(raw.provider || "")) ? raw.provider : ""

  var doc = raw.doctor || {}
  for (var k in s.doctor) s.doctor[k] = doc[k] === true

  s.location = parseLocation(raw.location)

  var vms = raw.vms instanceof Array ? raw.vms : []
  for (var i = 0; i < vms.length && s.vms.length < MAX_VMS; i++) {
    var v = vms[i] || {}
    if (!/^[0-9a-f]{8}$/.test(String(v.id || ""))) continue
    s.vms.push({
      id: v.id,
      net: NETS.indexOf(v.net) !== -1 ? v.net : "open",
      engine: ENGINES.indexOf(v.engine) !== -1 ? v.engine : "chromium",
      num: /^[0-9]{4}$/.test(String(v.num || "")) ? String(v.num) : "",
      location: _str(v.location, MAX_NAME * 2),
      exit: /^dispvm-exit-[a-z0-9-]{1,40}$/.test(String(v.exit || "")) ? v.exit : "",
      started: _int(v.started, 0, 4102444800, 0),
      sharedWith: 0,
      stage: "", percent: -1, providerName: "", place: ""
    })
  }
  // Launches still on their way. One whose VM already runs gets its stage;
  // the rest are rows of their own, so the panel shows a launch at once.
  var starting = raw.starting instanceof Array ? raw.starting : []
  for (var si = 0; si < starting.length && si < MAX_VMS; si++) {
    var st = parseStarting(starting[si])
    if (!st) continue
    var found = null
    for (var vi = 0; vi < s.vms.length; vi++) if (s.vms[vi].id === st.id) found = s.vms[vi]
    if (!found) {
      if (s.vms.length >= MAX_VMS) continue
      found = { id: st.id, net: st.net, engine: st.engine, num: st.num, location: "", exit: "", started: st.since, sharedWith: 0 }
      s.vms.push(found)
    }
    found.stage = st.stage
    found.percent = st.percent
    found.providerName = st.providerName
    found.place = st.place
    s.starting++
  }
  // A VPN exit that more than one window uses: a config file carries one
  // tunnel, so windows on the same file share it.
  for (var a = 0; a < s.vms.length; a++) {
    if (s.vms[a].exit.indexOf("dispvm-exit-vpn-") !== 0) continue
    for (var b = 0; b < s.vms.length; b++) if (a !== b && s.vms[b].exit === s.vms[a].exit) s.vms[a].sharedWith++
  }

  var desk = raw.desktop || {}
  s.desktop.keys = DESKTOP_STATES.indexOf(desk.keys) !== -1 ? desk.keys : "off"
  s.desktop.borders = DESKTOP_STATES.indexOf(desk.borders) !== -1 ? desk.borders : "off"
  s.desktop.browser = desk.browser === "on" ? "on" : "off"

  var th = raw.theme || {}
  s.theme.color = /^#[0-9a-fA-F]{6}$/.test(String(th.color || "")) ? th.color : ""
  s.theme.scheme = th.scheme === "light" ? "light" : "dark"
  return s
}

function parseStarting(v) {
  if (!v || typeof v !== "object") return null
  if (!/^[0-9a-f]{8}$/.test(String(v.id || "")) || STAGES.indexOf(v.stage) === -1) return null
  return {
    id: v.id,
    stage: v.stage,
    percent: v.percent === null || v.percent === undefined ? -1 : _int(v.percent, 0, 100, -1),
    net: NETS.indexOf(v.net) !== -1 ? v.net : "open",
    engine: ENGINES.indexOf(v.engine) !== -1 ? v.engine : "chromium",
    num: /^[0-9]{4}$/.test(String(v.num || "")) ? String(v.num) : "",
    providerName: _str(v.providerName, 48),
    place: _str(v.place, MAX_NAME),
    since: _int(v.since, 0, 4102444800, 0)
  }
}

// What a starting VM's row says, as an i18n key and its arguments, or null
// for a VM that is up.
function stageText(vm) {
  if (!vm || STAGES.indexOf(vm.stage) === -1) return null
  if (vm.stage === "vpn") {
    if (vm.providerName !== "" && vm.place !== "") return { key: "stage.vpn.place", args: [vm.providerName, vm.place] }
    if (vm.providerName !== "") return { key: "stage.vpn.provider", args: [vm.providerName] }
    return { key: "stage.vpn", args: [] }
  }
  if (vm.stage === "tor") return vm.percent >= 0 ? { key: "stage.tor.percent", args: [vm.percent] } : { key: "stage.tor", args: [] }
  return { key: "stage." + vm.stage, args: [] }
}

// The saved location choice: random anywhere, random in a group, the
// provider's fastest in a group, or one item. Null when nothing is chosen.
function parseLocation(raw) {
  if (!raw || typeof raw !== "object" || LOCATION_MODES.indexOf(raw.mode) === -1) return null
  var l = {
    provider: /^[a-z0-9-]{1,32}$/.test(String(raw.provider || "")) ? raw.provider : "",
    mode: raw.mode,
    group: _str(raw.group, MAX_NAME),
    item: _str(raw.item, MAX_NAME),
    groupName: _str(raw.groupName, MAX_NAME),
    itemName: _str(raw.itemName, MAX_NAME),
    label: _str(raw.label, MAX_NAME * 2)
  }
  if (l.mode !== "random" && l.group === "") return null
  if (l.mode === "item" && l.item === "") return null
  return l
}

// Whether a picker row is the saved choice.
function isChosen(location, providerId, mode, group, item) {
  if (!location || location.provider !== providerId || location.mode !== mode) return false
  if (mode === "random") return true
  if (location.group !== group) return false
  return mode !== "item" || location.item === item
}

// One entry of `dispvm vpn providers`: the provider's describe output plus
// its readiness. Anything a provider declares is checked here, since a
// provider can be any program the user dropped into ~/.config/dispvm/providers.
function parseProvider(p) {
  if (!p || typeof p !== "object") return null
  var id = String(p.id || "")
  if (!/^[a-z0-9-]{1,32}$/.test(id)) return null
  var name = _str(p.name, 48)
  if (name === "") return null
  var options = []
  var src = p.options instanceof Array ? p.options : []
  for (var i = 0; i < src.length && options.length < MAX_OPTIONS; i++) {
    var o = src[i] || {}
    var key = String(o.key || "")
    if (!/^[a-z][a-z0-9_]{0,31}$/.test(key) || o.type !== "choice") continue
    var choices = []
    var cs = o.choices instanceof Array ? o.choices : []
    for (var j = 0; j < cs.length && choices.length < MAX_CHOICES; j++) {
      var c = cs[j] || {}
      var value = String(c.value === undefined ? "" : c.value)
      if (!/^[A-Za-z0-9._-]{1,64}$/.test(value)) continue
      choices.push({ value: value, label: _str(c.label, 48) || value })
    }
    if (choices.length === 0) continue
    var def = String(o["default"] === undefined ? choices[0].value : o["default"])
    options.push({ key: key, label: _str(o.label, 48) || key, help: _str(o.help, 160), choices: choices,
                   def: choices.some(function(x) { return x.value === def }) ? def : choices[0].value })
  }
  var imp = p["import"] && typeof p["import"] === "object" ? _str(p["import"].label, 48) : ""
  return {
    id: id, name: name,
    ready: p.ready === true,
    reason: /^[a-z0-9-]{1,32}$/.test(String(p.reason || "")) ? p.reason : "",
    message: _str(p.message, 200),
    exit: p.exit === "openvpn" ? "openvpn" : "wireguard",
    fastest: p.fastest === true,
    tunnel: p.tunnel === "per-window" ? "per-window" : "per-location",
    importLabel: imp,
    // `dispvm vpn add` feeds this provider, so the panel's one "Add your own
    // VPN" row stands in for its own import row.
    byo: p.byo === true,
    options: options
  }
}

// The value an option has now: the saved one if it is still a choice, else
// the provider's default.
function optionValue(status, providerId, option) {
  var saved = (status.settings.providerOptions[providerId] || {})[option.key]
  for (var i = 0; i < option.choices.length; i++) if (option.choices[i].value === saved) return saved
  return option.def
}

function optionLabel(option, value) {
  for (var i = 0; i < option.choices.length; i++) if (option.choices[i].value === value) return option.choices[i].label
  return value
}

function nextChoice(option, value, step) {
  var n = option.choices.length, at = 0
  for (var i = 0; i < n; i++) if (option.choices[i].value === value) at = i
  return option.choices[(at + (step < 0 ? n - 1 : 1)) % n].value
}

function findProvider(status, id) {
  for (var i = 0; i < status.providers.length; i++) if (status.providers[i].id === id) return status.providers[i]
  return null
}

// A provider's `locations`: {"ok": true, "groups": [{id, name, load, items: [{id, name, load}]}]}
// or {"ok": false, "reason": "..."}.
function parseLocations(text) {
  var raw = _json(text)
  if (!raw || typeof raw !== "object") return { ok: false, reason: "error", message: "", groups: [] }
  if (raw.ok !== true) return { ok: false, reason: _str(raw.reason, 32) || "error", message: _str(raw.message, 200), groups: [] }
  var groups = []
  var src = raw.groups instanceof Array ? raw.groups : []
  for (var i = 0; i < src.length && groups.length < MAX_GROUPS; i++) {
    var g = src[i] || {}
    var gid = _str(g.id, MAX_NAME)
    var gname = _str(g.name, MAX_NAME)
    if (gid === "" || gname === "") continue
    var items = []
    var isrc = g.items instanceof Array ? g.items : []
    for (var j = 0; j < isrc.length && items.length < MAX_ITEMS; j++) {
      var it = isrc[j] || {}
      var iid = _str(it.id, MAX_NAME)
      var iname = _str(it.name, MAX_NAME)
      if (iid === "" || iname === "") continue
      items.push({ id: iid, name: iname, load: _int(it.load, 0, 100, -1) })
    }
    groups.push({ id: gid, name: gname, load: _int(g.load, 0, 100, -1), items: items })
  }
  return { ok: true, reason: "", message: "", groups: groups }
}

// Providers answer failures with a reason code; anything else is "error".
function parseResult(text) {
  var raw = _json(text)
  if (!raw || typeof raw !== "object") return { ok: false, reason: "error" }
  if (raw.ok === false) return { ok: false, reason: _str(raw.reason, 32) || "error", message: _str(raw.message, 200) }
  return { ok: true, reason: "", message: "", label: _str(raw.label, MAX_NAME * 2) }
}

// Whether the panel shows a provider's own "Add ..." row. The file providers
// are covered by "Add your own VPN"; one of the user's own keeps its row.
function showsImport(provider) {
  return !!provider && provider.importLabel !== "" && !provider.byo
}

// `dispvm vpn add --json`: what was added and where the VPN now goes, or why
// not. needs-terminal and needsAuth send the panel to a terminal.
function parseAddResult(text) {
  var raw = _json(text)
  if (!raw || typeof raw !== "object") return { ok: false, reason: "error", message: "" }
  if (raw.ok !== true) return { ok: false, reason: /^[a-z0-9-]{1,32}$/.test(String(raw.reason || "")) ? raw.reason : "error", message: _str(raw.message, 400) }
  var added = raw.added && typeof raw.added === "object" ? raw.added : {}
  return {
    ok: true, reason: "", message: "",
    provider: /^[a-z0-9-]{1,32}$/.test(String(raw.provider || "")) ? raw.provider : "",
    location: _str(raw.location, MAX_NAME * 2),
    wireguard: _int(added.wireguard, 0, 100000, 0),
    openvpn: _int(added.openvpn, 0, 100000, 0),
    needsAuth: raw.needsAuth === true,
    authGroup: /^[A-Za-z0-9_.@+-]{1,64}$/.test(String(raw.authGroup || "")) && String(raw.authGroup).charAt(0) !== "." ? raw.authGroup : ""
  }
}

// Case-insensitive match on the country name, its code, or any city in it.
function filterGroups(groups, query) {
  var q = String(query || "").trim().toLowerCase()
  if (q === "") return groups
  var out = []
  for (var i = 0; i < groups.length; i++) {
    var g = groups[i]
    if (g.name.toLowerCase().indexOf(q) !== -1 || g.id.toLowerCase() === q) { out.push(g); continue }
    for (var j = 0; j < g.items.length; j++) {
      if (g.items[j].name.toLowerCase().indexOf(q) !== -1) { out.push(g); break }
    }
  }
  return out
}

// Whole minutes a VM has run, for "3 min". Never negative.
function minutesSince(startedSec, nowMs) {
  if (!startedSec) return 0
  return Math.max(0, Math.floor((nowMs / 1000 - startedSec) / 60))
}

// What the setup section should ask for, most basic first. Keys are i18n keys.
function setupNeeds(doctor) {
  var needs = []
  if (!doctor.podman) needs.push("setup.podman")
  if (!doctor.krun) needs.push("setup.krun")
  if (!doctor.waypipe) needs.push("setup.waypipe")
  else if (!doctor.secctx) needs.push("setup.secctx")
  if (doctor.podman && !doctor.images) needs.push("setup.images")
  if (doctor.kvm === false) needs.push("setup.kvm")
  return needs
}

// i18n key for a provider failure reason.
// Generic reasons any provider may give have a translated text; anything
// else is the provider's own, and the panel shows the provider's message.
var KNOWN_REASONS = ["unreachable", "certificate", "no-server", "bad-server", "no-configs", "no-auth", "not-inline", "no-image", "no-tun",
                     "not-vpn", "key-only", "nothing-added"]
function reasonKey(reason) {
  return KNOWN_REASONS.indexOf(reason) !== -1 ? "reason." + reason : "reason.error"
}
function isKnownReason(reason) { return KNOWN_REASONS.indexOf(reason) !== -1 }

if (typeof module !== "undefined") {
  module.exports = { parseLocation: parseLocation, isChosen: isChosen, parseStatus: parseStatus, parseLocations: parseLocations, parseResult: parseResult,
    filterGroups: filterGroups, minutesSince: minutesSince, setupNeeds: setupNeeds, reasonKey: reasonKey,
    emptyStatus: emptyStatus, parseProvider: parseProvider, optionValue: optionValue, optionLabel: optionLabel,
    nextChoice: nextChoice, findProvider: findProvider, isKnownReason: isKnownReason,
    showsImport: showsImport, parseAddResult: parseAddResult, parseStarting: parseStarting, stageText: stageText }
}
