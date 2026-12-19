#!/usr/bin/env node
// CF-247 UNTETHER-01 phase 1 (Untether-Inventory; Platform Admin approval 19 Dec 2026 20:15 AEDT, V743-UNTETHER-PROGRAMME.md section 6).
// Generates the one inventory of every database function, table and view, scheduled job, edge function, setting, admin screen, test spec and
// guide, with its callers, schedules, UI references, G3 membership, last-call evidence and literal kinds, and gives each exactly one class:
// CORE, CONSUMER, ADMIN-READ, REGISTER, CONFIG-SOURCE, RETIRE or CORE-GAP (UNPLACED when the reviewed rules in scripts/untether/classes.json
// cannot place it; gate A decides those). It changes nothing.
//
// Inputs: a live snapshot (the one row returned by scripts/untether/snapshot.sql, read-only) and this repository. Literal VALUES are never
// written out, only their kinds and counts: the output goes to the public admin repository.
//
// Usage:
//   node scripts/untether-inventory.mjs --sql                                   print the snapshot SQL
//   node scripts/untether-inventory.mjs --snapshot s.json [--deployed d.json] [--commit sha] --out <dir>
//                                                                               write INVENTORY.md and INVENTORY.csv
//   node scripts/untether-inventory.mjs --snapshot s.json ... --check <INVENTORY.csv>
//                                                                               exit 1 when any object or class differs (volatile columns ignored)
import fs from 'node:fs'
import path from 'node:path'
import crypto from 'node:crypto'
import { pathToFileURL } from 'node:url'

const ROOT = process.cwd()
export const CLASSES = ['CORE', 'CONSUMER', 'ADMIN-READ', 'REGISTER', 'CONFIG-SOURCE', 'RETIRE', 'CORE-GAP', 'UNPLACED']
const KEPT = new Set(['CORE', 'CONSUMER', 'ADMIN-READ', 'REGISTER'])
const ID = /[a-z_][a-z0-9_]{2,}/g
const EDGE_ID = /[a-z0-9]+(?:-[a-z0-9]+)+/g

export function loadRules(file = path.join(ROOT, 'scripts/untether/classes.json')) {
  const r = JSON.parse(fs.readFileSync(file, 'utf8'))
  const rx = (s) => new RegExp(s)
  return {
    ...r,
    retireFamilies: r.retire_families.map((f) => ({ re: rx(f.re), reason: f.reason })),
    configEdge: r.config_source_edge.map((f) => ({ re: rx(f.re), reason: f.reason })),
    registerFn: rx(r.register_functions),
    registerEdge: rx(r.register_edge),
    adminName: rx(r.admin_read.name),
    consumerNames: r.consumer_name_patterns.map(rx),
    moduleRx: r.modules.map((m) => ({ module: m.module, re: rx(m.re) })),
  }
}

// The snapshot is either the bare object, the management API answer ([{snapshot: {...}}]) or {snapshot: {...}}.
export function readSnapshot(file) {
  let s = JSON.parse(fs.readFileSync(file, 'utf8'))
  if (Array.isArray(s)) s = s[0]
  if (s && s.snapshot) s = s.snapshot
  if (typeof s === 'string') s = JSON.parse(s)
  for (const k of ['functions', 'relations', 'jobs']) if (!Array.isArray(s?.[k])) throw new Error(`snapshot has no ${k} list`)
  return s
}

function walk(dir, keep) {
  const out = []
  if (!fs.existsSync(dir)) return out
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.name === 'node_modules' || e.name.startsWith('.')) continue
    const p = path.join(dir, e.name)
    if (e.isDirectory()) out.push(...walk(p, keep))
    else if (keep(p)) out.push(p)
  }
  return out.sort()
}
const rel = (p) => path.relative(ROOT, p).split(path.sep).join('/')

// Repository side: edge functions, screens, specs and guides, each with the names of database objects and edge functions it uses.
export function readRepo() {
  const fnDir = path.join(ROOT, 'supabase/functions')
  const edges = fs.existsSync(fnDir) ? fs.readdirSync(fnDir, { withFileTypes: true }).filter((d) => d.isDirectory() && !d.name.startsWith('_')).map((d) => d.name).sort() : []
  const filesOf = (dirs, keep) => dirs.flatMap((d) => walk(path.join(ROOT, d), keep))
  const read = (f) => fs.readFileSync(f, 'utf8')
  const srcFiles = filesOf(['src'], (p) => /\.(jsx?|tsx?)$/.test(p))
  const guideFiles = srcFiles.filter((f) => rel(f).startsWith('src/guide/')).concat(filesOf(['docs/sops'], (p) => p.endsWith('.md')))
  const specFiles = filesOf(['tests'], (p) => /\.spec\.(mjs|js|ts)$/.test(p))
  const edgeFiles = Object.fromEntries(edges.map((e) => [e, filesOf([`supabase/functions/${e}`], (p) => /\.(ts|js)$/.test(p))]))
  const shared = filesOf(['supabase/functions/_shared'], (p) => /\.(ts|js)$/.test(p))
  return { edges, srcFiles: srcFiles.map((f) => ({ file: rel(f), text: read(f) })), guideFiles: guideFiles.map((f) => ({ file: rel(f), text: read(f) })),
    specFiles: specFiles.map((f) => ({ file: rel(f), text: read(f) })),
    edgeText: Object.fromEntries(edges.map((e) => [e, edgeFiles[e].map(read).join('\n')])), sharedText: shared.map(read).join('\n') }
}

const tokens = (text, rx, known) => { const s = new Set(); for (const m of text.matchAll(rx)) if (known.has(m[0])) s.add(m[0]); return s }
export const normSig = (s) => String(s).replace(/,\s+/g, ',').trim()
const litKinds = (lit, kinds) => kinds.filter((k) => lit && lit[k] > 0)
// The same literal kinds as scripts/untether/snapshot.sql, for edge function sources (counts only).
const LIT_RX = {
  uuid: /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi,
  host: /https?:\/\/[a-z0-9.-]+|[a-z0-9-]+\.(edu|ac|edu\.au|ac\.nz|ac\.uk)\b/gi,
  country_branch: /(iso_alpha2|country_code|country)\s*(===?|!==?|in)\s*\(?\s*['"][A-Z]{2}['"]/gi,
  institution_name: /['"`][^'"`\n]{0,60}(University|College|Institute|TAFE|Polytechnic|Academy)[^'"`\n]{0,60}['"`]/g,
  course_code: /['"][0-9]{6}[A-Z]['"]/g,
  pattern: /\/[^/\n]{3,}\/[gimsuy]*\.(test|exec)\(|new RegExp\(/g,
  word_list: /\[\s*['"][^'"]*['"]\s*,\s*['"][^'"]*['"]\s*,\s*['"]/g,
  amount: /[^0-9a-z_][0-9]{3,}\.[0-9]{2}[^0-9]/g,
  date: /['"]20[0-9]{2}-[01][0-9]-[0-3][0-9]/g,
}
export const literalCounts = (text) => Object.fromEntries(Object.entries(LIT_RX).map(([k, rx]) => [k, (String(text).match(rx) || []).length]).filter(([, n]) => n > 0))

export function buildInventory(snap, repo, rules, opts = {}) {
  const fnNames = new Set(snap.functions.map((f) => f.n))
  const relNames = new Set(snap.relations.map((r) => r.n))
  const known = new Set([...fnNames, ...relNames])
  const edgeSet = new Set([...repo.edges, ...(opts.deployed || [])])
  const callers = new Map() // bare name -> Set of "kind:object"
  const add = (name, who) => { if (!callers.has(name)) callers.set(name, new Set()); callers.get(name).add(who) }
  const regIndex = new Map()
  for (const r of snap.register || []) regIndex.set(`${r.kind}|${r.n}`, r)
  const regOf = (kinds, names) => { for (const k of kinds) for (const n of names) { const r = regIndex.get(`${k}|${n}`); if (r) return r } return null }
  // Signatures compare with the space after each comma removed only (types such as "character varying" keep their own space).
  const consumer = new Set((snap.consumer || []).map((c) => normSig(c.n)))

  for (const f of snap.functions) for (const r of f.refs || []) add(r, `fn:${f.s}.${f.n}`)
  for (const j of snap.jobs) { for (const r of j.refs || []) add(r, `job:${j.n}${j.active ? '' : ' (paused)'}`); if (j.edge_fn) add(`edge:${j.edge_fn}`, `job:${j.n}${j.active ? '' : ' (paused)'}`) }
  for (const t of snap.triggers || []) add(t.fn, `trigger:${t.rel}`)
  for (const v of snap.view_refs || []) add(v.ref, `view:${v.view}`)
  for (const t of snap.rollup_targets || []) for (const r of t.refs || []) add(r, `rollup:${t.n}${t.enabled ? '' : ' (off)'}`)
  for (const a of snap.admission_rules || []) for (const r of a.refs || []) add(r, `rule:${a.n}${a.enabled ? '' : ' (off)'}`)
  const ui = new Map(); const specs = new Map(); const addTo = (m, k, v) => { if (!m.has(k)) m.set(k, new Set()); m.get(k).add(v) }
  for (const { file, text } of repo.srcFiles) {
    for (const n of tokens(text, ID, known)) addTo(ui, n, file)
    for (const e of tokens(text, EDGE_ID, edgeSet)) addTo(ui, `edge:${e}`, file)
  }
  for (const e of repo.edges) {
    const text = repo.edgeText[e]
    for (const n of tokens(text, ID, known)) add(n, `edge:${e}`)
    for (const x of tokens(text, EDGE_ID, edgeSet)) if (x !== e) add(`edge:${x}`, `edge:${e}`)
  }
  for (const n of tokens(repo.sharedText || '', ID, known)) add(n, 'edge:_shared')
  for (const { file, text } of repo.specFiles) { for (const n of tokens(text, ID, known)) addTo(specs, n, file); for (const e of tokens(text, EDGE_ID, edgeSet)) addTo(specs, `edge:${e}`, file) }
  const lastCall = new Map((snap.edge_calls || []).map((c) => [c.fn, c]))

  const rows = []
  // Edge function names use hyphens; the rules are written with underscores.
  const u = (name) => String(name).replace(/-/g, '_')
  const mod = (name) => (rules.moduleRx.find((m) => m.re.test(u(name))) || {}).module || ''
  const fam = (name) => rules.retireFamilies.find((f) => f.re.test(u(name)))

  for (const f of snap.functions) {
    const sig = normSig(`${f.s}.${f.n}(${f.a})`)
    rows.push({ kind: 'function', schema: f.s, name: f.n, sig, key: `function|${sig}`, refName: f.n,
      lit: litKinds(f.lit, rules.strong_literals), weak: litKinds(f.lit, rules.weak_literals), litCounts: f.lit || {},
      g3: consumer.has(sig) || rules.consumer_schemas.includes(f.s) || rules.consumerNames.some((r) => r.test(f.n)),
      reg: regOf(['function'], [sig, `${f.s}.${f.n}`, f.n]) })
  }
  for (const r of snap.relations) {
    const nm = `${r.s}.${r.n}`
    rows.push({ kind: { r: 'table', p: 'table', v: 'view', m: 'view', f: 'table' }[r.k] || 'table', schema: r.s, name: r.n, sig: nm, key: `relation|${nm}`, refName: r.n,
      lit: [], weak: [], litCounts: {}, est: r.est, g3: consumer.has(nm), reg: regOf(['table', 'view'], [nm, r.n]) })
  }
  for (const e of [...edgeSet].sort()) {
    const lc = lastCall.get(e)
    const lc0 = literalCounts(repo.edgeText[e] || '')
    rows.push({ kind: 'edge_function', schema: '', name: e, sig: e, key: `edge_function|${e}`, refName: `edge:${e}`, lit: litKinds(lc0, rules.strong_literals), weak: litKinds(lc0, rules.weak_literals), litCounts: lc0,
      g3: rules.consumer_edge.includes(e), reg: regOf(['edge_function'], [e]), inRepo: repo.edges.includes(e), deployed: (opts.deployed || []).includes(e),
      last: lc ? `${lc.calls} calls, last ${String(lc.last).slice(0, 10)}` : '' })
  }
  for (const j of snap.jobs) rows.push({ kind: 'job', schema: 'cron', name: j.n, sig: j.n, key: `job|${j.n}`, refName: null, job: j, lit: [], weak: [], litCounts: {}, g3: false,
    reg: regOf(['job'], [j.n]) })

  const byRef = new Map(); for (const r of rows) if (r.refName) { if (!byRef.has(r.refName)) byRef.set(r.refName, []); byRef.get(r.refName).push(r) }
  const callerObj = (who) => { // the row a caller string names, when it is a database function or an edge function
    const [k, v] = [who.slice(0, who.indexOf(':')), who.slice(who.indexOf(':') + 1).replace(/ \((paused|off)\)$/, '')]
    if (k === 'fn') return (byRef.get(v.split('.').slice(1).join('.')) || []).filter((r) => r.kind === 'function' && `${r.schema}.${r.name}` === v)
    if (k === 'edge') return byRef.get(`edge:${v}`) || []
    return null
  }

  const jobRow = new Map(rows.filter((x) => x.kind === 'job').map((x) => [x.name, x]))
  // A caller is live unless it is a RETIRE object, a RETIRE job, or a switched-off rollup target or admission rule.
  const isLive = (w) => {
    if (/^(rollup|rule):.* \(off\)$/.test(w)) return false
    if (w.startsWith('job:')) { const j = jobRow.get(w.slice(4).replace(/ \(paused\)$/, '')); return !j || j.cls !== 'RETIRE' }
    const o = callerObj(w); return o === null || o.length === 0 || o.some((x) => x.cls !== 'RETIRE')
  }
  // Classify, then repeat: an object whose only callers are RETIRE objects is itself unused. A fixed point is reached in a few passes.
  const classify = (r) => {
    const live = [...(callers.get(r.refName) || [])].filter(isLive)
    const uiRefs = ui.get(r.refName) || new Set()
    r.callers = [...(callers.get(r.refName) || [])].sort(); r.ui = [...uiRefs].sort(); r.specs = [...(specs.get(r.refName) || [])].sort()
    const status = r.reg?.status
    if (r.kind === 'job') return classifyJob(r)
    if (r.g3) return ['CONSUMER', 'g3', 'frozen consumer API (G3)']
    if (status === 'retiring' || status === 'retired') return ['RETIRE', 'register', `component register: ${status}${r.reg.replaced_by ? `, replaced by ${r.reg.replaced_by}` : ''}`]
    if (r.schema === 'archive') return ['RETIRE', 'archive', 'kept in schema archive for recovery only']
    if (r.kind === 'edge_function') {
      const c = rules.configEdge.find((x) => x.re.test(r.name)); if (c) return ['CONFIG-SOURCE', 'decided', c.reason]
      if (rules.registerEdge.test(r.name)) return ['REGISTER', 'register-loader', 'generic register loader']
    }
    const f = fam(r.name); if (f) return ['RETIRE', 'family', f.reason]
    if (r.kind === 'function' && rules.registerFn.test(r.name)) return r.lit.length ? ['CONFIG-SOURCE', 'literals', `register code holding ${r.lit.join(', ')}`] : ['REGISTER', 'register-loader', 'generic register loader']
    if (r.lit.length) return ['CONFIG-SOURCE', 'literals', `holds catalogue literals: ${r.lit.join(', ')}`]
    if (live.length === 0 && uiRefs.size === 0 && !(r.kind === 'edge_function' && r.last)) return ['RETIRE', 'unused', r.specs.length ? 'no live caller, schedule, screen or call (named only by tests)' : 'no live caller, schedule, screen or call']
    if (r.kind !== 'edge_function' && (rules.adminName.test(r.name) || rules.admin_read.schemas.includes(r.schema))) return ['ADMIN-READ', 'admin', 'admin or portal read']
    const m = mod(r.name); if (m) return ['CORE', 'module', m]
    return ['UNPLACED', 'none', 'no rule places it; gate A decides']
  }
  const classifyJob = (r) => {
    const j = r.job, status = r.reg?.status
    const targets = [...(j.refs || []).flatMap((n) => (byRef.get(n) || [])), ...(j.edge_fn ? byRef.get(`edge:${j.edge_fn}`) || [] : [])].filter((x) => x.kind !== 'job')
    r.callers = []; r.ui = []; r.specs = []; r.calls = [...new Set(targets.map((t) => t.sig))].sort()
    const paused = !j.active && !(status === 'retiring' || status === 'retired')
    r.decision = paused ? 'gate A: paused-job list' : ''
    if (status === 'retiring' || status === 'retired') return ['RETIRE', 'register', `component register: ${status}`]
    const cls = new Set(targets.map((t) => t.cls))
    const pick = ['CONSUMER', 'CORE', 'REGISTER', 'ADMIN-READ', 'CONFIG-SOURCE', 'UNPLACED'].find((c) => cls.has(c))
    if (!targets.length) return ['UNPLACED', 'none', 'calls nothing the inventory can name']
    if (!pick) return ['RETIRE', paused ? 'paused-legacy' : 'calls-retired', `${paused ? 'paused; ' : ''}calls only RETIRE objects`]
    return [pick === 'CONSUMER' ? 'CORE' : pick, paused ? 'paused-proposed' : 'calls', `${paused ? 'paused; proposed by what it calls: ' : 'calls '}${pick}`]
  }
  for (let pass = 0; pass < 12; pass++) {
    let changed = 0
    for (const r of rows.filter((x) => x.kind !== 'job')) { const [c, rule, why] = classify(r); if (c !== r.cls) changed++; Object.assign(r, { cls: c, rule, why, module: c === 'CORE' ? why : mod(r.name) }) }
    for (const r of rows.filter((x) => x.kind === 'job')) { const [c, rule, why] = classify(r); if (c !== r.cls) changed++; Object.assign(r, { cls: c, rule, why, module: mod(r.name) }) }
    if (!changed && pass > 0) break
  }

  // Settings, screens, specs and guides take their class from what they name.
  const clsOfName = (n) => (byRef.get(n) || []).map((x) => x.cls)
  for (const s of snap.settings || []) {
    const named = [...new Set([...(s.used_by || '').matchAll(ID)].map((m) => m[0]).filter((n) => known.has(n)))]
    const cs = named.flatMap(clsOfName)
    const retire = cs.length > 0 && cs.every((c) => c === 'RETIRE')
    rows.push({ kind: 'setting', schema: s.toolset, name: s.key, sig: `${s.toolset}.${s.key}`, key: `setting|${s.toolset}.${s.key}`, lit: [], weak: [], litCounts: {}, callers: [], ui: [], specs: [],
      cls: retire ? 'RETIRE' : 'CORE', rule: retire ? 'used-by-retired' : 'settings', why: retire ? `used only by RETIRE objects (${named.slice(0, 4).join(', ')})` : 'operational setting (G2)', module: 'Platform' })
  }
  for (const p of opts.screens || []) {
    const retire = rules.screens_retire.pages.includes(p.page) || rules.screens_retire.tabs.includes(p.key)
    rows.push({ kind: 'screen', schema: p.page, name: p.label, sig: p.key, key: `screen|${p.key}`, lit: [], weak: [], litCounts: {}, callers: [], ui: [], specs: [],
      cls: retire ? 'RETIRE' : 'ADMIN-READ', rule: retire ? 'screen-retired' : 'screen', why: retire ? 'retired by UI-V743-Navigation; address redirects' : 'admin screen', module: '' })
  }
  const docRow = (kind, file, text, keptCls, keptWhy) => {
    const named = [...tokens(text, ID, known)]
    const cs = named.flatMap(clsOfName)
    const allRetired = cs.length > 0 && cs.every((c) => c === 'RETIRE')
    const retiredNamed = named.filter((n) => clsOfName(n).includes('RETIRE')).length
    rows.push({ kind, schema: '', name: file, sig: file, key: `${kind}|${file}`, lit: [], weak: [], litCounts: {}, callers: [], ui: [], specs: [],
      cls: allRetired ? 'RETIRE' : keptCls, rule: allRetired ? 'names-only-retired' : kind, why: allRetired ? 'names only RETIRE objects' : `${keptWhy}${retiredNamed ? `; names ${retiredNamed} RETIRE object(s)` : ''}`, module: '' })
  }
  for (const s of repo.specFiles) docRow('spec', s.file, s.text, 'CORE', 'test (G4)')
  for (const g of repo.guideFiles) docRow('guide', g.file, g.text, 'ADMIN-READ', 'guide or SOP')
  for (const g of rules.core_gaps) rows.push({ kind: 'core_gap', schema: '', name: g.id, sig: g.id, key: `core_gap|${g.id}`, lit: [], weak: [], litCounts: {}, callers: [], ui: [], specs: [],
    cls: 'CORE-GAP', rule: 'programme', why: g.what, module: '', inputs: g.inputs })
  rows.sort((a, b) => a.key < b.key ? -1 : a.key > b.key ? 1 : 0)
  return rows
}

const CSV_COLS = ['kind', 'schema', 'object', 'class', 'module', 'rule', 'reason', 'literal_kinds', 'review_literals', 'callers', 'caller_sample', 'schedules_or_calls', 'ui_refs', 'spec_refs', 'g3', 'register_status', 'last_call', 'decision']
const VOLATILE = new Set(['callers', 'caller_sample', 'ui_refs', 'spec_refs', 'last_call', 'review_literals', 'reason'])
const q = (v) => { const s = String(v ?? ''); return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s }
export function toCsvRows(rows) {
  return rows.map((r) => ({
    kind: r.kind, schema: r.schema, object: r.sig, class: r.cls, module: r.module || '', rule: r.rule, reason: r.why,
    literal_kinds: r.lit.map((k) => `${k}:${r.litCounts[k]}`).join(' '), review_literals: r.cls === 'CORE' || r.cls === 'ADMIN-READ' ? r.weak.join(' ') : '',
    callers: r.callers.length, caller_sample: r.callers.slice(0, 6).join('; '),
    schedules_or_calls: r.kind === 'job' ? `${r.job.schedule}${r.job.active ? '' : ' paused'} -> ${(r.calls || []).slice(0, 4).join('; ')}` : r.callers.filter((c) => c.startsWith('job:')).join('; '),
    ui_refs: r.ui.length, spec_refs: r.specs.length, g3: r.g3 ? 'yes' : '', register_status: r.reg ? `${r.reg.status}${r.reg.retire_after ? ` (${String(r.reg.retire_after).slice(0, 10)})` : ''}` : '',
    last_call: r.last || '', decision: r.decision || '',
  }))
}
export function csvText(rows) { const rs = toCsvRows(rows); return [CSV_COLS.join(','), ...rs.map((r) => CSV_COLS.map((c) => q(r[c])).join(','))].join('\n') + '\n' }

export function parseCsv(text) {
  const out = []; let row = [], cell = '', inq = false
  for (let i = 0; i < text.length; i++) {
    const ch = text[i]
    if (inq) { if (ch === '"' && text[i + 1] === '"') { cell += '"'; i++ } else if (ch === '"') inq = false; else cell += ch }
    else if (ch === '"') inq = true; else if (ch === ',') { row.push(cell); cell = '' } else if (ch === '\n') { row.push(cell); out.push(row); row = []; cell = '' } else cell += ch
  }
  if (cell || row.length) { row.push(cell); out.push(row) }
  const [h, ...b] = out; return b.map((r) => Object.fromEntries(h.map((k, i) => [k, r[i] ?? ''])))
}
export function compareCsv(oldText, rows) {
  const stable = (r) => CSV_COLS.filter((c) => !VOLATILE.has(c)).map((c) => r[c]).join('|')
  const diff = []
  // An identity must appear once on each side; a repeated object is a difference even when its class agrees.
  const index = (list, side) => {
    const m = new Map()
    for (const r of list) { const k = `${r.kind}|${r.object}`; if (m.has(k)) diff.push(`duplicate (${side}): ${k}`); else m.set(k, stable(r)) }
    return m
  }
  const a = index(parseCsv(oldText), 'reviewed')
  const b = index(toCsvRows(rows), 'current')
  for (const [k, v] of b) if (!a.has(k)) diff.push(`new: ${k}`); else if (a.get(k) !== v) diff.push(`changed: ${k}`)
  for (const k of a.keys()) if (!b.has(k)) diff.push(`gone: ${k}`)
  return diff
}

export function markdown(rows, snap, rules, meta) {
  const L = []
  const count = (pred) => rows.filter(pred).length
  const kinds = [...new Set(rows.map((r) => r.kind))]
  L.push('# v7.4.3 untether inventory (UNTETHER-01 phase 1)', '')
  L.push('**Generated by `scripts/untether-inventory.mjs` in Pilot. Never edit by hand; re-run it.** Full rows: `INVENTORY.csv` beside this file.', '')
  L.push(`- Snapshot taken: ${snap.taken_at || 'unknown'}; live migration head ${snap.migration_head || 'unknown'}; Pilot commit ${meta.commit || 'unknown'}`)
  L.push(`- Class rules: \`scripts/untether/classes.json\` (md5 ${meta.rulesMd5}); generator md5 ${meta.genMd5}`)
  L.push(`- Edge call log starts ${snap.edge_calls_since || 'unknown'}: no call evidence exists before that date.`, '')
  L.push('## 1. Counts by kind and class', '', `| Kind | ${CLASSES.join(' | ')} | Total |`, `|---|${CLASSES.map(() => '---:').join('|')}|---:|`)
  for (const k of kinds) L.push(`| ${k} | ${CLASSES.map((c) => count((r) => r.kind === k && r.cls === c) || '').join(' | ')} | ${count((r) => r.kind === k)} |`)
  L.push(`| **all** | ${CLASSES.map((c) => `**${count((r) => r.cls === c)}**`).join(' | ')} | **${rows.length}** |`, '')
  L.push('## 2. Gate A: Platform Admin decisions', '')
  const paused = rows.filter((r) => r.decision === 'gate A: paused-job list')
  L.push(`### 2.1 Paused jobs (${paused.length}; ${rules.gate_a.paused_reason})`, '', 'One decision for the list. The proposed class follows what each job calls: RETIRE means it calls only retiring objects; CORE means resuming it serves a kept route.', '')
  L.push('| Job | Schedule | Proposed class | Calls |', '|---|---|---|---|')
  for (const r of paused) L.push(`| ${r.name} | \`${r.job.schedule}\` | ${r.cls} | ${(r.calls || []).slice(0, 3).join(', ').replace(/\|/g, '/') || '—'} |`)
  L.push('', `Proposed: ${CLASSES.map((c) => [c, paused.filter((r) => r.cls === c).length]).filter(([, n]) => n).map(([c, n]) => `${c} ${n}`).join(', ')}.`, '')
  L.push('### 2.2 F7, the alert outbox', '', rules.gate_a.f7, '')
  L.push('### 2.3 Reader container redeploy', '', rules.gate_a.container, '')
  L.push('## 3. CORE-GAP (phase 3 inputs)', '', '| Part | What is missing | Inputs from this inventory |', '|---|---|---|')
  for (const g of rules.core_gaps) L.push(`| ${g.id} | ${g.what} | ${g.inputs} |`)
  const cs = rows.filter((r) => r.cls === 'CONFIG-SOURCE')
  L.push('', `## 4. CONFIG-SOURCE (${cs.length}): values to extract in phase 2`, '', 'Literal kinds only; the values themselves are read by the phase 2 extractor, never published here.', '')
  const kindTotals = {}; for (const r of cs) for (const k of r.lit) kindTotals[k] = (kindTotals[k] || 0) + 1
  L.push(`Objects holding each kind: ${Object.entries(kindTotals).sort().map(([k, n]) => `${k} ${n}`).join(', ') || 'none'}.`, '')
  L.push('| Kind | Object | Literal kinds | Callers |', '|---|---|---|---:|')
  for (const r of cs) L.push(`| ${r.kind} | \`${r.sig}\` | ${r.lit.join(', ') || r.why} | ${r.callers.length} |`)
  const core = rows.filter((r) => r.cls === 'CORE' && ['function', 'table', 'view', 'edge_function', 'job'].includes(r.kind))
  L.push('', '## 5. CORE by module', '', '| Module | Functions | Tables and views | Edge functions | Jobs |', '|---|---:|---:|---:|---:|')
  for (const m of [...new Set(core.map((r) => r.module || '(by what it calls)'))].sort()) {
    const in_ = core.filter((r) => (r.module || '(by what it calls)') === m)
    L.push(`| ${m} | ${in_.filter((r) => r.kind === 'function').length} | ${in_.filter((r) => r.kind === 'table' || r.kind === 'view').length} | ${in_.filter((r) => r.kind === 'edge_function').length} | ${in_.filter((r) => r.kind === 'job').length} |`)
  }
  const reviewLit = rows.filter((r) => (r.cls === 'CORE' || r.cls === 'ADMIN-READ') && r.weak.length)
  L.push('', `CORE or ADMIN-READ objects with weak literal kinds to review at gate A (patterns, word lists, amounts, dates): ${reviewLit.length} (column \`review_literals\`).`, '')
  const ret = rows.filter((r) => r.cls === 'RETIRE')
  L.push(`## 6. RETIRE (${ret.length})`, '', '| Reason | Kind | Count |', '|---|---|---:|')
  const byWhy = {}; for (const r of ret) { const k = `${r.rule}|${r.kind}`; byWhy[k] = (byWhy[k] || 0) + 1 }
  for (const [k, n] of Object.entries(byWhy).sort()) { const [rule, kind] = k.split('|'); L.push(`| ${rule} | ${kind} | ${n} |`) }
  const blocked = ret.filter((r) => r.callers.some((c) => c.startsWith('job:') && !c.endsWith('(paused)')))
  L.push('', `RETIRE objects still called by an active job (switch the job off first): ${blocked.length}${blocked.length ? `: ${blocked.slice(0, 20).map((r) => `\`${r.sig}\``).join(', ')}${blocked.length > 20 ? ', …' : ''}` : ''}.`, '')
  const un = rows.filter((r) => r.cls === 'UNPLACED')
  L.push(`## 7. UNPLACED (${un.length}): gate A places these`, '', 'No reviewed rule places them. By kind and name prefix:', '', '| Kind | Prefix | Count |', '|---|---|---:|')
  const byPfx = {}; for (const r of un) { const k = `${r.kind}|${String(r.name).split(/[_-]/)[0]}`; byPfx[k] = (byPfx[k] || 0) + 1 }
  for (const [k, n] of Object.entries(byPfx).sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1))) { const [kind, p] = k.split('|'); L.push(`| ${kind} | ${p} | ${n} |`) }
  L.push('', '## 8. Method and limits', '')
  L.push('- Callers are found by name in function bodies, cron commands, triggers, view dependencies, rollup targets, admission rules, edge function sources and screens. Overloads share a name. Calls built at run time (dynamic SQL, `format(\'%I\')`) are not seen; an object only reached that way can show as unused. Gate A checks every RETIRE (unused) object against this before a paste file is written.')
  L.push('- An object whose only callers are RETIRE objects is classed RETIRE too (computed to a fixed point).')
  L.push('- A paused job is a live caller until the Platform Admin decides the paused-job list.')
  L.push('- Literal kinds are counted by pattern and can over-count (for example a date in a comment). They decide CONFIG-SOURCE only for the strong kinds; weak kinds are flagged for review.')
  L.push('- Row counts are planner estimates. Nothing in this file is a value from the catalogue.')
  return L.join('\n') + '\n'
}

async function screensFromNav() {
  try {
    const nav = await import(pathToFileURL(path.join(ROOT, 'src/nav-map.js')).href)
    const out = []
    for (const [key, p] of Object.entries(nav.PAGES || {})) { if (!p?.label) continue; out.push({ key, page: key, label: p.label }); for (const t of p.tabs || []) if (t?.label) out.push({ key: `${key}.${t.key}`, page: key, label: `${p.label} › ${t.label}` }) }
    return out.sort((a, b) => a.key < b.key ? -1 : 1)
  } catch { return [] }
}

async function main(argv) {
  const a = {}; for (let i = 0; i < argv.length; i++) { const k = argv[i]; if (k.startsWith('--')) a[k.slice(2)] = argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[++i] : true }
  const sqlFile = path.join(ROOT, 'scripts/untether/snapshot.sql')
  if (a.sql) { process.stdout.write(fs.readFileSync(sqlFile, 'utf8')); return 0 }
  if (!a.snapshot) { console.error('usage: --sql | --snapshot <file> [--deployed <file>] [--commit <sha>] (--out <dir> | --check <csv>)'); return 2 }
  const rules = loadRules(a.rules || undefined)
  const snap = readSnapshot(a.snapshot)
  const deployed = a.deployed ? JSON.parse(fs.readFileSync(a.deployed, 'utf8')).map((f) => f.slug || f.name).filter(Boolean) : []
  const rows = buildInventory(snap, readRepo(), rules, { deployed, screens: await screensFromNav() })
  const md5 = (f) => crypto.createHash('md5').update(fs.readFileSync(f)).digest('hex')
  const meta = { commit: a.commit || '', rulesMd5: md5(path.join(ROOT, 'scripts/untether/classes.json')), genMd5: md5(new URL(import.meta.url)) }
  if (a.check) {
    const diff = compareCsv(fs.readFileSync(a.check, 'utf8'), rows)
    if (diff.length) { console.error(`untether-inventory: ${diff.length} object(s) differ from ${a.check}`); for (const d of diff.slice(0, 50)) console.error(`  ${d}`); return 1 }
    console.log(`untether-inventory: ${rows.length} objects match ${a.check}`); return 0
  }
  if (!a.out) { console.error('give --out <dir> or --check <csv>'); return 2 }
  fs.mkdirSync(a.out, { recursive: true })
  fs.writeFileSync(path.join(a.out, 'INVENTORY.csv'), csvText(rows))
  fs.writeFileSync(path.join(a.out, 'INVENTORY.md'), markdown(rows, snap, rules, meta))
  const c = Object.fromEntries(CLASSES.map((k) => [k, rows.filter((r) => r.cls === k).length]))
  console.log(`untether-inventory: ${rows.length} objects; ${Object.entries(c).map(([k, n]) => `${k} ${n}`).join(', ')}`)
  return 0
}

if (import.meta.url === pathToFileURL(process.argv[1] || '').href) main(process.argv.slice(2)).then((code) => process.exit(code))
