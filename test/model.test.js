const fs = require('fs')
const M = require('../Model.js')
const D = __dirname + '/fixtures'
const read = f => fs.readFileSync(`${D}/${f}`, 'utf8')

let fail = 0
const eq = (label, got, want) => {
  const g = JSON.stringify(got), w = JSON.stringify(want)
  if (g !== w) { console.log(`FAIL ${label}\n  got  ${g}\n  want ${w}`); fail++ }
  else console.log(`ok   ${label} = ${g}`)
}

// --- status ---
const st = M.parseStatus(read('status.json'))
eq('status.valid', st.valid, true)
eq('status.engine', st.settings.engine, 'chromium')
eq('status.provider', st.settings.provider, 'proton')
eq('status.ready', st.doctor.ready, true)
eq('status.vpn.label', st.vpn.label, 'Zurich, Switzerland')
eq('status.theme', st.theme, { color: '#302419', scheme: 'dark' })

eq('garbage is invalid', M.parseStatus('not json').valid, false)
eq('empty is invalid', M.parseStatus('').valid, false)
eq('array is valid but empty', M.parseStatus('[]').vms.length, 0)

const vms = M.parseStatus(JSON.stringify({ vms: [
  { id: 'deadbeef', net: 'vpn', engine: 'firefox', started: 1796624496 },
  { id: '../etc', net: 'vpn' },
  { id: 'cafef00d', net: 'weird', engine: 'lynx', started: 'soon' },
] })).vms
eq('vm ids are checked', vms.map(v => v.id), ['deadbeef', 'cafef00d'])
eq('unknown net falls back to open', vms[1].net, 'open')
eq('unknown engine falls back to chromium', vms[1].engine, 'chromium')
eq('bad start time is 0', vms[1].started, 0)

const many = { vms: [] }
for (let i = 0; i < 500; i++) many.vms.push({ id: ('0000000' + i.toString(16)).slice(-8) })
eq('vm list is capped', M.parseStatus(JSON.stringify(many)).vms.length, 64)

eq('bad theme colour dropped', M.parseStatus(JSON.stringify({ theme: { color: 'red; x', scheme: 'light' } })).theme, { color: '', scheme: 'light' })
eq('bad provider name dropped', M.parseStatus(JSON.stringify({ settings: { provider: '../../bin/sh' } })).settings.provider, 'proton')
eq('vpn must be literally true', M.parseStatus(JSON.stringify({ settings: { vpn: 'true' } })).settings.vpn, false)

// --- locations (real Proton output, loads change daily) ---
const loc = M.parseLocations(read('proton-locations.json'))
eq('locations.ok', loc.ok, true)
eq('locations has countries', loc.groups.length > 50, true)
const ch = loc.groups.find(g => g.id === 'CH')
eq('Switzerland is there', ch.name, 'Switzerland')
eq('Zurich is a city in it', ch.items.some(i => i.name === 'Zurich'), true)
eq('loads are 0..100', loc.groups.every(g => g.load >= -1 && g.load <= 100), true)

eq('provider failure keeps its reason', M.parseLocations('{"ok":false,"reason":"signed-out","message":"x"}'), { ok: false, reason: 'signed-out', groups: [] })
eq('garbage locations', M.parseLocations('<html>').ok, false)

const hostile = M.parseLocations(JSON.stringify({ ok: true, groups: [
  { id: 'XX', name: '<img src="https://example.invalid/t">\u0007' + 'A'.repeat(500), items: [{ id: '', name: 'no id' }, { id: 'c', name: 'City', load: 900 }] },
  { id: '', name: 'nameless' },
] }))
eq('control chars stripped and names capped', hostile.groups[0].name.length, 64)
eq('markup is kept as text, not dropped (QML shows it as PlainText)', hostile.groups[0].name.startsWith('<img'), true)
eq('items without ids dropped', hostile.groups[0].items.length, 1)
eq('out-of-range load becomes -1', hostile.groups[0].items[0].load, -1)
eq('groups without ids dropped', hostile.groups.length, 1)

const big = { ok: true, groups: [] }
for (let i = 0; i < 1000; i++) big.groups.push({ id: 'G' + i, name: 'G' + i, items: [] })
eq('group list is capped', M.parseLocations(JSON.stringify(big)).groups.length, 300)

// --- filter ---
eq('filter by country', M.filterGroups(loc.groups, 'switz').map(g => g.id), ['CH'])
eq('filter by code', M.filterGroups(loc.groups, 'ch').some(g => g.id === 'CH'), true)
eq('filter by city', M.filterGroups(loc.groups, 'zurich').map(g => g.id), ['CH'])
eq('empty filter returns all', M.filterGroups(loc.groups, '  ').length, loc.groups.length)

// --- results, reasons, setup ---
eq('result ok', M.parseResult('{"provider":"proton","label":"Zurich, Switzerland"}'), { ok: true, reason: '', label: 'Zurich, Switzerland' })
eq('result failure', M.parseResult('{"ok":false,"reason":"certificate"}'), { ok: false, reason: 'certificate' })
eq('reason key known', M.reasonKey('signed-out'), 'reason.signed-out')
eq('reason key unknown', M.reasonKey('$(rm -rf)'), 'reason.error')
eq('setup all good', M.setupNeeds(st.doctor), [])
eq('setup nothing', M.setupNeeds(M.emptyStatus().doctor), ['setup.podman', 'setup.krun', 'setup.waypipe'])
eq('setup old waypipe', M.setupNeeds({ podman: true, krun: true, waypipe: true, secctx: false, images: true }), ['setup.secctx'])
eq('setup images', M.setupNeeds({ podman: true, krun: true, waypipe: true, secctx: true, images: false }), ['setup.images'])
eq('minutes', M.minutesSince(1000, 1000 * 1000 + 185000), 3)
eq('minutes never negative', M.minutesSince(2000, 1000 * 1000), 0)

console.log()
if (fail === 0) console.log('ALL PASS')
else { console.log(`${fail} FAILED`); process.exit(1) }
