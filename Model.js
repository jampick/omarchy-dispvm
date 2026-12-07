// Pure parsing and formatting for the Disposable VM panel. No QML, no I/O, so
// it runs under Node for the tests in test/model.test.js.
//
// Everything parsed here comes from bin/dispvm and the VPN providers, and the
// Proton location list is built from data Proton serves over the network. So
// every field is checked for type and bounded in size before the panel shows
// it, and anything that fails a check is dropped rather than guessed at.

var MAX_GROUPS = 300
var MAX_ITEMS = 200
var MAX_VMS = 64
var MAX_NAME = 64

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
    settings: { engine: "chromium", vpn: false, provider: "proton" },
    doctor: { podman: false, krun: false, waypipe: false, secctx: false, images: false, protonLib: false, ready: false },
    vpn: null,
    tunnelUp: false,
    vms: [],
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
  s.settings.engine = set.engine === "firefox" ? "firefox" : "chromium"
  s.settings.vpn = set.vpn === true
  s.settings.provider = /^[a-z0-9-]{1,32}$/.test(String(set.provider || "")) ? set.provider : "proton"

  var doc = raw.doctor || {}
  for (var k in s.doctor) s.doctor[k] = doc[k] === true

  if (raw.vpn && typeof raw.vpn === "object") {
    s.vpn = {
      provider: _str(raw.vpn.provider, 32),
      group: _str(raw.vpn.group, MAX_NAME),
      item: _str(raw.vpn.item, MAX_NAME),
      label: _str(raw.vpn.label, MAX_NAME * 2),
      server: _str(raw.vpn.server, MAX_NAME)
    }
  }
  s.tunnelUp = raw.tunnelUp === true

  var vms = raw.vms instanceof Array ? raw.vms : []
  for (var i = 0; i < vms.length && s.vms.length < MAX_VMS; i++) {
    var v = vms[i] || {}
    if (!/^[0-9a-f]{8}$/.test(String(v.id || ""))) continue
    s.vms.push({
      id: v.id,
      net: v.net === "vpn" ? "vpn" : "open",
      engine: v.engine === "firefox" ? "firefox" : "chromium",
      num: /^[0-9]{4}$/.test(String(v.num || "")) ? String(v.num) : "",
      started: _int(v.started, 0, 4102444800, 0)
    })
  }

  var th = raw.theme || {}
  s.theme.color = /^#[0-9a-fA-F]{6}$/.test(String(th.color || "")) ? th.color : ""
  s.theme.scheme = th.scheme === "light" ? "light" : "dark"
  return s
}

// A provider's `locations`: {"ok": true, "groups": [{id, name, load, items: [{id, name, load}]}]}
// or {"ok": false, "reason": "..."}.
function parseLocations(text) {
  var raw = _json(text)
  if (!raw || typeof raw !== "object") return { ok: false, reason: "error", groups: [] }
  if (raw.ok !== true) return { ok: false, reason: _str(raw.reason, 32) || "error", groups: [] }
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
  return { ok: true, reason: "", groups: groups }
}

// Providers answer failures with a reason code; anything else is "error".
function parseResult(text) {
  var raw = _json(text)
  if (!raw || typeof raw !== "object") return { ok: false, reason: "error" }
  if (raw.ok === false) return { ok: false, reason: _str(raw.reason, 32) || "error" }
  return { ok: true, reason: "", label: _str(raw.label, MAX_NAME * 2) }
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
  return needs
}

// i18n key for a provider failure reason.
function reasonKey(reason) {
  var known = ["signed-out", "no-library", "unreachable", "certificate", "no-server", "bad-server", "no-configs"]
  return known.indexOf(reason) !== -1 ? "reason." + reason : "reason.error"
}

if (typeof module !== "undefined") {
  module.exports = { parseStatus: parseStatus, parseLocations: parseLocations, parseResult: parseResult,
    filterGroups: filterGroups, minutesSince: minutesSince, setupNeeds: setupNeeds, reasonKey: reasonKey,
    emptyStatus: emptyStatus }
}
