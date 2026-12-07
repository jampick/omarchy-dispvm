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
eq('status.provider setting', st.settings.provider, 'auto')
eq('status.provider in use', st.provider, 'wireguard')
eq('status.ready', st.doctor.ready, true)
eq('saved location', [st.location.provider, st.location.mode, st.location.item, st.location.label], ['wireguard', 'item', 'se-sto-wg-001', 'Stockholm 1, mullvad'])
eq('engine tor is kept', M.parseStatus(JSON.stringify({ settings: { engine: 'tor' } })).settings.engine, 'tor')
eq('unknown engine is chromium', M.parseStatus(JSON.stringify({ settings: { engine: 'lynx' } })).settings.engine, 'chromium')

// --- locations as a setting ---
eq('random needs no group', M.parseLocation({ mode: 'random' }).mode, 'random')
eq('group mode needs a group', M.parseLocation({ mode: 'group' }), null)
eq('item mode needs an item', M.parseLocation({ mode: 'item', group: 'SE' }), null)
eq('unknown mode dropped', M.parseLocation({ mode: 'nearest', group: 'SE' }), null)
const rnd = M.parseLocation({ provider: 'proton', mode: 'group', group: 'CH', groupName: 'Switzerland' })
eq('chosen: random in CH', M.isChosen(rnd, 'proton', 'group', 'CH'), true)
eq('not chosen: other provider', M.isChosen(rnd, 'wireguard', 'group', 'CH'), false)
eq('not chosen: fastest in CH', M.isChosen(rnd, 'proton', 'fastest', 'CH'), false)
eq('chosen: the item', M.isChosen(st.location, 'wireguard', 'item', 'mullvad', 'se-sto-wg-001'), true)

// --- running VMs: what each really got ---
eq('vm nets', st.vms.map(v => v.net), ['vpn', 'vpn', 'tor-vpn', 'open'])
eq('vm engines', st.vms.map(v => v.engine), ['chromium', 'firefox', 'tor', 'chromium'])
eq('vm locations', st.vms[2].location, 'Zurich, Switzerland')
eq('two windows share one config file exit', st.vms.map(v => v.sharedWith), [1, 1, 0, 0])
eq('a bad exit name is dropped', M.parseStatus(JSON.stringify({ vms: [{ id: 'deadbeef', exit: '$(x)' }] })).vms[0].exit, '')

// --- providers, as each declares itself ---
eq('three providers', st.providers.map(p => p.id), ['proton', 'wireguard', 'openvpn'])
const proton = M.findProvider(st, 'proton')
eq('proton not ready keeps its reason', [proton.ready, proton.reason], [false, 'signed-out'])
eq('proton declares netshield', proton.options.map(o => o.key), ['netshield'])
eq('netshield default is 2', proton.options[0].def, '2')
eq('saved option value wins', M.optionValue(st, 'proton', proton.options[0]), '1')
eq('option label', M.optionLabel(proton.options[0], '2'), 'Malware, ads, trackers')
eq('next choice wraps', M.nextChoice(proton.options[0], '2', 1), '0')
eq('previous choice wraps', M.nextChoice(proton.options[0], '0', -1), '2')
eq('wireguard has an import label', M.findProvider(st, 'wireguard').importLabel, 'Add WireGuard configs')
eq('openvpn uses the openvpn exit', M.findProvider(st, 'openvpn').exit, 'openvpn')
eq('only proton offers fastest', st.providers.filter(p => p.fastest).map(p => p.id), ['proton'])
eq('tunnel kinds', st.providers.map(p => p.tunnel), ['per-window', 'per-location', 'per-location'])
eq('unknown tunnel kind is per-location', M.parseProvider({ id: 'x', name: 'X', tunnel: 'whatever' }).tunnel, 'per-location')
const bad = M.parseProvider({ id: 'x', name: 'X', options: [
  { key: 'Bad Key', type: 'choice', choices: [{ value: '1' }] },
  { key: 'mode', type: 'text' },
  { key: 'level', type: 'choice', default: '9', choices: [{ value: 'a;b' }, { value: 'hi', label: '<b>x</b>' }] },
] })
eq('bad option keys, types and values dropped', bad.options.map(o => [o.key, o.choices.map(c => c.value)]), [['level', ['hi']]])
eq('a default that is not a choice falls back', bad.options[0].def, 'hi')
eq('provider without a usable id dropped', M.parseProvider({ id: '../x', name: 'n' }), null)
eq('unknown reasons are not translated', M.isKnownReason('signed-out'), false)
eq('generic reasons are', M.isKnownReason('no-configs'), true)
eq('status.theme', st.theme, { color: '#1a1b26', scheme: 'dark' })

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
eq('bad provider name dropped', M.parseStatus(JSON.stringify({ settings: { provider: '../../bin/sh' } })).settings.provider, 'auto')
eq('vpn must be literally true', M.parseStatus(JSON.stringify({ settings: { vpn: 'true' } })).settings.vpn, false)
eq('bad provider setting is auto', M.parseStatus(JSON.stringify({ settings: { provider: '../x' } })).settings.provider, 'auto')

// --- locations (real Proton output, loads change daily) ---
const loc = M.parseLocations(read('proton-locations.json'))
eq('locations.ok', loc.ok, true)
eq('locations has countries', loc.groups.length > 50, true)
const ch = loc.groups.find(g => g.id === 'CH')
eq('Switzerland is there', ch.name, 'Switzerland')
eq('Zurich is a city in it', ch.items.some(i => i.name === 'Zurich'), true)
eq('loads are 0..100', loc.groups.every(g => g.load >= -1 && g.load <= 100), true)

eq('provider failure keeps its reason', M.parseLocations('{"ok":false,"reason":"signed-out","message":"x"}'), { ok: false, reason: 'signed-out', message: 'x', groups: [] })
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
eq('result ok', M.parseResult('{"ok":true,"provider":"proton","mode":"item","label":"Zurich, Switzerland"}'), { ok: true, reason: '', message: '', label: 'Zurich, Switzerland' })
eq('result failure', M.parseResult('{"ok":false,"reason":"certificate"}'), { ok: false, reason: 'certificate', message: '' })
eq('reason key known', M.reasonKey('no-auth'), 'reason.no-auth')
eq('reason key unknown', M.reasonKey('$(rm -rf)'), 'reason.error')
eq('setup all good', M.setupNeeds(st.doctor), [])
eq('setup nothing', M.setupNeeds(M.emptyStatus().doctor), ['setup.podman', 'setup.krun', 'setup.waypipe', 'setup.kvm'])
eq('setup old waypipe', M.setupNeeds({ podman: true, krun: true, waypipe: true, secctx: false, images: true }), ['setup.secctx'])
eq('setup images', M.setupNeeds({ podman: true, krun: true, waypipe: true, secctx: true, images: false }), ['setup.images'])
eq('minutes', M.minutesSince(1000, 1000 * 1000 + 185000), 3)
eq('minutes never negative', M.minutesSince(2000, 1000 * 1000), 0)

// --- bring your own VPN ---
eq('file providers are fed by vpn add', st.providers.map(p => p.byo), [false, true, true])
eq('so their own import rows give way to it', st.providers.map(p => M.showsImport(p)), [false, false, false])
eq('a user provider keeps its import row', M.showsImport(M.parseProvider({ id: 'mine', name: 'Mine', import: { label: 'Add keys' } })), true)
eq('byo must be literally true', M.parseProvider({ id: 'x', name: 'X', byo: 'yes' }).byo, false)
eq('add result', M.parseAddResult('{"ok":true,"provider":"wireguard","location":"Random in mullvad","mode":"group","added":{"wireguard":12,"openvpn":3},"needsAuth":false,"authGroup":"","notes":[]}'),
  { ok: true, reason: '', message: '', provider: 'wireguard', location: 'Random in mullvad', wireguard: 12, openvpn: 3, needsAuth: false, authGroup: '' })
eq('add asks for a password only when told', M.parseAddResult('{"ok":true,"provider":"openvpn","needsAuth":true,"authGroup":"corp"}').needsAuth, true)
eq('needsAuth must be literally true', M.parseAddResult('{"ok":true,"needsAuth":"yes"}').needsAuth, false)
eq('a bad auth folder is dropped', M.parseAddResult('{"ok":true,"needsAuth":true,"authGroup":"../x"}').authGroup, '')
eq('a dotted auth folder is dropped', M.parseAddResult('{"ok":true,"needsAuth":true,"authGroup":".hidden"}').authGroup, '')
eq('a lone key keeps its reason', M.parseAddResult('{"ok":false,"reason":"key-only","message":"only a key"}'), { ok: false, reason: 'key-only', message: 'only a key' })
eq('junk add output', M.parseAddResult('PrivateKey = x').reason, 'error')
eq('a bad reason becomes error', M.parseAddResult('{"ok":false,"reason":"$(x)"}').reason, 'error')
eq('add reasons are translated', ['not-vpn', 'key-only', 'nothing-added'].map(M.isKnownReason), [true, true, true])
eq('cancel and needs-terminal are handled, not shown', ['cancelled', 'needs-terminal'].map(M.isKnownReason), [false, false])

// --- launches still starting ---
const starting = M.parseStatus(JSON.stringify({
  vms: [{ id: 'aaaaaaaa', engine: 'chromium', net: 'vpn', num: '1234', location: 'Zurich' }],
  starting: [
    { id: 'aaaaaaaa', stage: 'window', since: 100 },
    { id: 'bbbbbbbb', stage: 'tor', percent: 45, engine: 'tor', net: 'tor-vpn', num: '5678', providerName: 'Proton VPN', place: 'Zurich', since: 200 },
    { id: 'cccccccc', stage: 'reboot-the-host' },
    { id: '../x', stage: 'vm' },
    { id: 'dddddddd', stage: 'vpn', providerName: 'Proton VPN<img src=x>', place: 'Zurich\u0000', percent: 'lots' }
  ]
}))
eq('a starting launch with a VM gets its stage', [starting.vms[0].id, starting.vms[0].stage], ['aaaaaaaa', 'window'])
eq('one without a VM yet is a row of its own', starting.vms.map(v => v.id), ['aaaaaaaa', 'bbbbbbbb', 'dddddddd'])
eq('unknown stages and bad ids are dropped', starting.starting, 3)
eq('a VM that is up has no stage', M.parseStatus(JSON.stringify({ vms: [{ id: 'aaaaaaaa' }] })).vms[0].stage, '')
eq('tor with its percentage', M.stageText(starting.vms[1]), { key: 'stage.tor.percent', args: [45] })
eq('tor without one', M.stageText({ stage: 'tor', percent: -1 }), { key: 'stage.tor', args: [] })
eq('vpn with provider and place', M.stageText(starting.vms[2]), { key: 'stage.vpn.place', args: ['Proton VPN<img src=x>', 'Zurich'] })
eq('a percentage that is not a number is dropped', starting.vms[2].percent, -1)
eq('vpn without a place', M.stageText({ stage: 'vpn', providerName: 'Proton VPN', place: '' }), { key: 'stage.vpn.provider', args: ['Proton VPN'] })
eq('the other stages', ['prepare', 'vm', 'window'].map(s => M.stageText({ stage: s }).key), ['stage.prepare', 'stage.vm', 'stage.window'])
eq('no stage, no text', M.stageText({ stage: '' }), null)
eq('a percentage over 100 is dropped', M.parseStarting({ id: 'eeeeeeee', stage: 'tor', percent: 400 }).percent, -1)

// --- Keys and Coloured borders ---
eq('desktop options default to off', M.parseStatus('{}').desktop, { keys: 'off', borders: 'off', browser: 'off' })
eq('hand-written is its own state', M.parseStatus('{"desktop":{"keys":"hand","borders":"on","browser":"on"}}').desktop, { keys: 'hand', borders: 'on', browser: 'on' })
eq('anything else is off', M.parseStatus('{"desktop":{"keys":true,"borders":"yes","browser":"hand"}}').desktop, { keys: 'off', borders: 'off', browser: 'off' })

console.log()
if (fail === 0) console.log('ALL PASS')
else { console.log(`${fail} FAILED`); process.exit(1) }
