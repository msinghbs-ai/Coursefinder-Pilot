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
//   node scripts/untether-inventory.mjs --snapshot s.json [--deployed d.json] [--named list.txt] [--commit sha] --out <dir>
//                                                                               --named: document paths (on-demand mandate, pipeline guide, lane
//                                                                               mailboxes of the last 30 days); what they name is never RETIRE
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
  if (r.type_aliases) setTypeAliases(r.type_aliases)
  const dfile = path.join(path.dirname(file), 'dispositions.json')
  if (fs.existsSync(dfile)) r.dispositions = JSON.parse(fs.readFileSync(dfile, 'utf8')).dispositions || []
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
  // Fail closed: every section must be present; the consumer baseline and the function list must not be empty.
  for (const k of ['functions', 'relations', 'jobs', 'triggers', 'view_refs', 'rollup_targets', 'admission_rules', 'register', 'settings', 'consumer']) if (!Array.isArray(s?.[k])) throw new Error(`snapshot has no ${k} list`)
  if (!s.functions.length || !s.consumer.length) throw new Error('snapshot functions or consumer baseline is empty')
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
export function readRepo(opts = {}) {
  const fnDir = path.join(ROOT, 'supabase/functions')
  const edges = fs.existsSync(fnDir) ? fs.readdirSync(fnDir, { withFileTypes: true }).filter((d) => d.isDirectory() && !d.name.startsWith('_')).map((d) => d.name).sort() : []
  const filesOf = (dirs, keep) => dirs.flatMap((d) => walk(path.join(ROOT, d), keep))
  const read = (f) => fs.readFileSync(f, 'utf8')
  // Every UI root (the Admin app, the second admin shell and the Portal); see scripts/untether/classes.json ui_roots.
  const uiRoots = (opts.rules?.ui_roots || ['src']).filter((d) => fs.existsSync(path.join(ROOT, d)))
  const srcFiles = filesOf(uiRoots, (p) => /\.(jsx?|tsx?)$/.test(p))
  const guideFiles = srcFiles.filter((f) => /(^|\/)guide\//.test(rel(f))).concat(filesOf(['docs/sops'], (p) => p.endsWith('.md')))
  const specFiles = filesOf(['tests'], (p) => /\.spec\.(mjs|js|ts)$/.test(p))
  const edgeFiles = Object.fromEntries(edges.map((e) => [e, filesOf([`supabase/functions/${e}`], (p) => /\.(ts|js)$/.test(p))]))
  const shared = filesOf(['supabase/functions/_shared'], (p) => /\.(ts|js)$/.test(p))
  // COORD-S1 release 250 §2: the code callers of the same head (Workers and workflows; the UI roots above). Fail closed on an empty read.
  const workerFiles = filesOf(['cloudflare'], (p) => /\.(m?js|ts)$/.test(p) && !/\/node_modules\//.test(p))
  const workflowFiles = filesOf(['.github/workflows'], (p) => /\.ya?ml$/.test(p))
  if (opts.codeCallers !== false) for (const [what, list] of [['UI roots', srcFiles], ['Workers (cloudflare/)', workerFiles], ['workflows (.github/workflows/)', workflowFiles]])
    if (!list.length) throw new Error(`the code-caller read of ${what} is empty (fail closed; COORD-S1 release 250 §2)`)
  return { edges, srcFiles: srcFiles.map((f) => ({ file: rel(f), text: read(f) })),
    workerFiles: workerFiles.map((f) => ({ file: rel(f), text: read(f) })), workflowFiles: workflowFiles.map((f) => ({ file: rel(f), text: read(f) })), guideFiles: guideFiles.map((f) => ({ file: rel(f), text: read(f) })),
    specFiles: specFiles.map((f) => ({ file: rel(f), text: read(f) })),
    edgeText: Object.fromEntries(edges.map((e) => [e, edgeFiles[e].map(read).join('\n')])), sharedText: shared.map(read).join('\n') }
}

const tokens = (text, rx, known) => { const s = new Set(); for (const m of text.matchAll(rx)) if (known.has(m[0])) s.add(m[0]); return s }
// An RPC called by name from a screen or an edge function.
const RPC_RX = /\b(?:use|call)?[Rr]pc\(\s*['"`]([a-z_][a-z0-9_]*)['"`]/g
// A signature compares exactly, with only the space after each comma removed. Argument types keep their schema; the one proven exception is
// a reviewed alias (classes.json type_aliases: the baseline records "extensions.vector" where the live catalogue prints "vector"). COORD-S1
// release 53 §2.1: a type in another schema never inherits G3 membership.
let TYPE_ALIASES = { 'extensions.vector': 'vector' }
export const setTypeAliases = (a) => { TYPE_ALIASES = { ...a } }
export const normSig = (s) => {
  const x = String(s).replace(/,\s+/g, ',').trim(); const i = x.indexOf('(')
  if (i < 0) return x
  const args = x.slice(i + 1, x.lastIndexOf(')')).split(',').map((a) => TYPE_ALIASES[a.trim()] ?? a.trim())
  return `${x.slice(0, i)}(${args.join(',')})`.replace('()', '()')
}
const litKinds = (lit, kinds) => kinds.filter((k) => lit && lit[k] > 0)
// The same literal kinds as scripts/untether/snapshot.sql, for edge function sources (counts only).
const LIT_RX = {
  uuid: /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi,
  host: /https?:\/\/[a-z0-9.-]+|[a-z0-9-]+\.(edu|ac|edu\.au|ac\.nz|ac\.uk)\b/gi,
  country_branch: /(iso_alpha2|country_code|country)\s*(===?|!==?|in)\s*\(?\s*['"][A-Z]{2}['"]/gi,
  institution_name: /['"`][^'"`\n]{0,60}(University|College|Institute|TAFE|Polytechnic|Academy)[^'"`\n]{0,60}['"`]/g,
  // release 250 §1 (b): a CRICOS course code is six digits and a letter, or seven digits
  course_code: /['"](?:[0-9]{6}[A-Z]|[0-9]{7})['"]/g,
  pattern: /\/[^/\n]{3,}\/[gimsuy]*\.(test|exec)\(|new RegExp\(/g,
  word_list: /\[\s*['"][^'"]*['"]\s*,\s*['"][^'"]*['"]\s*,\s*['"]/g,
  amount: /[^0-9a-z_][0-9]{3,}\.[0-9]{2}[^0-9]/g,
  date: /['"]20[0-9]{2}-[01][0-9]-[0-3][0-9]/g,
}
export const literalCounts = (text) => Object.fromEntries(Object.entries(LIT_RX).map(([k, rx]) => [k, (String(text).match(rx) || []).length]).filter(([, n]) => n > 0))
// Each literal found, as [kind, normalised literal] (COORD-S1 release 246 §1: the guard compares findings, not counts). The literal is
// lower-cased for the case-insensitive kinds and stripped of the quote, bracket or boundary characters the kind's pattern takes with it.
// Callers keep only a digest of it; the value itself is never written to a record or a log.
// COORD-S1 release 250 §1 (a): a word list's identity covers the whole list up to its closing bracket, and a `new RegExp(` finding covers its
// whole argument up to the closing parenthesis, so changing any entry, adding one or changing the pattern is a new finding (the count is not
// changed: a finding is still counted once, where it starts).
const QUOTES = new Set(['"', "'", '`'])
export function closingSpan(text, from, open, close) {
  let depth = 0; let q = null
  for (let i = from; i < text.length; i++) {
    const c = text[i]
    if (q) { if (c === '\\') i++; else if (c === q) q = null; continue }
    if (QUOTES.has(c)) q = c
    else if (c === open) depth++
    else if (c === close && --depth === 0) return text.slice(from, i + 1)
  }
  return text.slice(from) // unclosed: the rest of the text is the finding
}
const findingText = (k, text, m) => {
  if (k === 'word_list') return closingSpan(text, m.index, '[', ']')
  if (k === 'pattern' && m[0] === 'new RegExp(') return 'new RegExp' + closingSpan(text, m.index + 'new RegExp'.length, '(', ')')
  return m[0]
}
export const literalMatches = (text) => Object.entries(LIT_RX).flatMap(([k, rx]) => { const t = String(text); return [...t.matchAll(rx)].map((m) => {
  const v = findingText(k, t, m).replace(/\s+/g, ' ').replace(/^[^A-Za-z0-9]+|[^A-Za-z0-9]+$/g, '')
  return [k, rx.flags.includes('i') ? v.toLowerCase() : v]
}) })

// A list file of document paths, one per line (the inventory workflow builds it from the admin repository: the on-demand mandate, the on-demand
// pipeline guide and the lane mailboxes changed in the last 30 days). Fail closed: an empty list or a missing document stops the run.
export function readNamed(listFile) {
  const files = fs.readFileSync(listFile, 'utf8').split('\n').map((x) => x.trim()).filter(Boolean)
  if (!files.length) throw new Error('the named-document list is empty (fail closed)')
  return files.map((f) => ({ file: path.basename(f).replace(/^named-/, ''), text: fs.readFileSync(f, 'utf8') }))
}

export function buildInventory(snap, repo, rules, opts = {}) {
  const fnNames = new Set(snap.functions.map((f) => f.n))
  const relNames = new Set(snap.relations.map((r) => r.n))
  const known = new Set([...fnNames, ...relNames])
  const edgeSet = new Set([...repo.edges, ...(opts.deployed || [])])
  const callers = new Map() // bare name or "edge:<name>" -> Set of "kind:object"
  const add = (name, who) => { if (!callers.has(name)) callers.set(name, new Set()); callers.get(name).add(who) }
  const regIndex = new Map()
  for (const r of snap.register || []) regIndex.set(`${r.kind}|${r.n}`, r)
  const regOf = (kinds, names) => { for (const k of kinds) for (const n of names) { const r = regIndex.get(`${k}|${n}`); if (r) return r } return null }
  // G3 is the exact baseline identity only (Decision 266); name and schema patterns are a protection, never a class.
  const consumer = new Set((snap.consumer || []).map((c) => normSig(c.n)))
  const dispositions = new Map((rules.dispositions || []).map((d) => [`${d.kind}|${normSig(d.object)}`, d]))
  const takenAt = snap.taken_at ? new Date(snap.taken_at) : new Date()
  // COORD-S1 release 243 §2: an object named in the on-demand mandate, the on-demand pipeline guide or a lane mailbox of the last 30 days is
  // never RETIRE without a named replacement (component register replaced_by). Lane sessions call these routes by hand, so "no static caller"
  // is not evidence for them. Only identifier-shaped words count (an underscore or a hyphen), so ordinary English words name nothing.
  const namedIn = new Map() // name -> first document naming it
  for (const d of opts.namedDocs || []) for (const m of String(d.text).matchAll(/[a-z][a-z0-9]*(?:[_-][a-z0-9]+)+/g)) if (!namedIn.has(m[0])) namedIn.set(m[0], d.file)
  const namedHit = (r) => r.kind === 'job' ? namedIn.get(r.name) : r.kind === 'edge_function' ? namedIn.get(r.name) : ['function', 'table', 'view'].includes(r.kind) ? namedIn.get(r.name) : undefined
  // COORD-S1 release 250 §1 (c), QA #2580: a setting is named by its full key, dots included ("toolset.key" or "key"); a part of it names nothing
  const namedKeys = new Map()
  for (const d of opts.namedDocs || []) for (const m of String(d.text).matchAll(/[a-z][a-z0-9_]*(?:[.-][a-z0-9_]+)*/g)) if (!namedKeys.has(m[0])) namedKeys.set(m[0], d.file)
  const namedSetting = (s) => namedKeys.get(`${s.toolset}.${s.key}`) || namedKeys.get(s.key)

  for (const f of snap.functions) for (const r of f.refs || []) add(r, `fn:${f.s}.${f.n}`)
  for (const j of snap.jobs) { for (const r of j.refs || []) add(r, `job:${j.n}${j.active ? '' : ' (paused)'}`); if (j.edge_fn) add(`edge:${j.edge_fn}`, `job:${j.n}${j.active ? '' : ' (paused)'}`) }
  for (const t of snap.triggers || []) add(t.fn, `trigger:${t.rel}`)
  for (const v of snap.view_refs || []) add(v.ref, `view:${v.view}`)
  for (const t of snap.rollup_targets || []) for (const r of t.refs || []) add(r, `rollup:${t.n}${t.enabled ? '' : ' (off)'}`)
  for (const a of snap.admission_rules || []) for (const r of a.refs || []) add(r, `rule:${a.n}${a.enabled ? '' : ' (off)'}`)
  const ui = new Map(); const specs = new Map(); const addTo = (m, k, v) => { if (!m.has(k)) m.set(k, new Set()); m.get(k).add(v) }
  const unresolved = new Map() // RPC name the code calls with no function of that name -> Set of files
  const rpcNames = (text) => [...text.matchAll(RPC_RX)].map((m) => m[1])
  for (const { file, text } of repo.srcFiles) {
    for (const n of tokens(text, ID, known)) addTo(ui, n, file)
    for (const e of tokens(text, EDGE_ID, edgeSet)) addTo(ui, `edge:${e}`, file)
    for (const n of rpcNames(text)) if (!fnNames.has(n)) addTo(unresolved, n, file)
  }
  // COORD-S1 release 250 §2: a Worker or a workflow calling an object by name is a code caller, as a screen is
  const codeRefs = new Map()
  for (const { file, text } of [...(repo.srcFiles || []), ...(repo.workerFiles || []), ...(repo.workflowFiles || [])]) {
    for (const n of tokens(text, ID, known)) addTo(codeRefs, n, file)
    for (const e of tokens(text, EDGE_ID, edgeSet)) addTo(codeRefs, `edge:${e}`, file)
  }
  for (const e of repo.edges) {
    const text = repo.edgeText[e] || ''
    for (const n of tokens(text, ID, known)) add(n, `edge:${e}`)
    for (const x of tokens(text, EDGE_ID, edgeSet)) if (x !== e) add(`edge:${x}`, `edge:${e}`)
    for (const n of rpcNames(text)) if (!fnNames.has(n)) addTo(unresolved, n, `supabase/functions/${e}`)
  }
  for (const n of tokens(repo.sharedText || '', ID, known)) add(n, 'edge:_shared')
  for (const { file, text } of repo.specFiles) { for (const n of tokens(text, ID, known)) addTo(specs, n, file); for (const e of tokens(text, EDGE_ID, edgeSet)) addTo(specs, `edge:${e}`, file) }
  const lastCall = new Map((snap.edge_calls || []).map((c) => [c.fn, c]))

  const rows = []
  // Edge function names use hyphens; the rules are written with underscores.
  const u = (name) => String(name).replace(/-/g, '_')
  const mod = (name) => (rules.moduleRx.find((m) => m.re.test(u(name))) || {}).module || ''
  const fam = (name) => rules.retireFamilies.find((f) => f.re.test(u(name)))
  const g3Pattern = (s, n) => rules.consumer_schemas.includes(s) || rules.consumerNames.some((r) => r.test(n))

  for (const f of snap.functions) {
    const sig = normSig(`${f.s}.${f.n}(${f.a})`)
    rows.push({ kind: 'function', schema: f.s, name: f.n, sig, key: `function|${sig}`, refName: f.n, fn: f,
      lit: litKinds(f.lit, rules.strong_literals), weak: litKinds(f.lit, rules.weak_literals), litCounts: f.lit || {},
      g3: consumer.has(sig), g3p: !consumer.has(sig) && g3Pattern(f.s, f.n), reg: regOf(['function'], [sig, `${f.s}.${f.n}`, f.n]) })
  }
  for (const r of snap.relations) {
    const nm = `${r.s}.${r.n}`
    rows.push({ kind: ['v', 'm'].includes(r.k) ? 'view' : 'table', schema: r.s, name: r.n, sig: nm, key: `${['v', 'm'].includes(r.k) ? 'view' : 'table'}|${nm}`, refName: r.n,
      lit: [], weak: [], litCounts: {}, est: r.est, g3: consumer.has(nm), g3p: false, reg: regOf(['table', 'view'], [nm, r.n]) })
  }
  for (const e of [...edgeSet].sort()) {
    const lc = lastCall.get(e)
    const lc0 = literalCounts(repo.edgeText[e] || '')
    rows.push({ kind: 'edge_function', schema: '', name: e, sig: e, key: `edge_function|${e}`, refName: `edge:${e}`, lit: litKinds(lc0, rules.strong_literals), weak: litKinds(lc0, rules.weak_literals), litCounts: lc0,
      g3: rules.consumer_edge.includes(e), g3p: false, reg: regOf(['edge_function'], [e]), inRepo: repo.edges.includes(e), deployed: (opts.deployed || []).includes(e),
      last: lc ? `${lc.calls} calls, last ${String(lc.last).slice(0, 10)}` : '' })
  }
  for (const j of snap.jobs) rows.push({ kind: 'job', schema: 'cron', name: j.n, sig: j.n, key: `job|${j.n}`, refName: null, job: j, lit: [], weak: [], litCounts: {}, g3: false, g3p: false,
    reg: regOf(['job'], [j.n]) })
  for (const [n, files] of [...unresolved].sort()) rows.push({ kind: 'unresolved_rpc', schema: '', name: n, sig: n, key: `unresolved_rpc|${n}`, refName: null, lit: [], weak: [], litCounts: {},
    g3: false, g3p: false, reg: null, unresolvedFiles: [...files].sort() })

  const byRef = new Map(); for (const r of rows) if (r.refName) { if (!byRef.has(r.refName)) byRef.set(r.refName, []); byRef.get(r.refName).push(r) }
  const jobRow = new Map(rows.filter((x) => x.kind === 'job').map((x) => [x.name, x]))
  const callerObj = (who) => {
    const i = who.indexOf(':'); const k = who.slice(0, i); const v = who.slice(i + 1).replace(/ \((paused|off)\)$/, '')
    if (k === 'fn') return (byRef.get(v.split('.').slice(1).join('.')) || []).filter((r) => r.kind === 'function' && `${r.schema}.${r.name}` === v)
    if (k === 'edge') return byRef.get(`edge:${v}`) || []
    if (k === 'job') return jobRow.has(v) ? [jobRow.get(v)] : []
    if (k === 'view') return (byRef.get(v.split('.').slice(1).join('.')) || []).filter((r) => r.kind === 'view' && r.sig === v)
    return null
  }
  // A caller is live unless it is a RETIRE object or a switched-off rollup target or admission rule.
  const isLive = (w) => { if (/^(rollup|rule):.* \(off\)$/.test(w)) return false; const o = callerObj(w); return o === null || o.length === 0 || o.some((x) => x.cls !== 'RETIRE') }
  const isKept = (w) => { const o = callerObj(w); return (o || []).some((x) => KEPT.has(x.cls)) || (o === null && !/ \(off\)$/.test(w)) }

  // Writes: a direct write statement in the body, or a call to a function that writes (to a fixed point).
  const writes = new Map(rows.filter((r) => r.kind === 'function').map((r) => [r.key, Boolean(r.fn.w)]))
  for (let pass = 0, changed = true; changed && pass < 30; pass++) {
    changed = false
    for (const r of rows.filter((x) => x.kind === 'function' && !writes.get(x.key)))
      if ((r.fn.refs || []).some((n) => (byRef.get(n) || []).some((x) => x.kind === 'function' && writes.get(x.key)))) { writes.set(r.key, true); changed = true }
  }
  // G3 dependency closure: everything a consumer object reaches by name, transitively.
  const g3dep = new Set(); const queue = rows.filter((r) => r.g3 && r.kind !== 'edge_function')
  const viewRefs = new Map(); for (const v of snap.view_refs || []) { if (!viewRefs.has(v.view)) viewRefs.set(v.view, []); viewRefs.get(v.view).push(v.ref) }
  for (const e of rows.filter((r) => r.g3 && r.kind === 'edge_function')) queue.push({ ...e, edgeRefs: [...tokens(repo.edgeText[e.name] || '', ID, known)] })
  while (queue.length) {
    const r = queue.shift()
    const next = r.edgeRefs || (r.kind === 'function' ? r.fn.refs || [] : viewRefs.get(r.sig) || [])
    for (const n of next) for (const x of byRef.get(n) || []) if (!x.g3 && !g3dep.has(x.key)) { g3dep.add(x.key); queue.push(x) }
  }
  // Targets of paused jobs stay protected until the Platform Admin decides the paused-job list.
  const pausedTargets = new Set()
  for (const j of snap.jobs.filter((j) => !j.active)) {
    const st = regOf(['job'], [j.n])?.status; if (st === 'retiring' || st === 'retired') continue
    for (const n of j.refs || []) for (const x of byRef.get(n) || []) pausedTargets.add(x.key)
    if (j.edge_fn) for (const x of byRef.get(`edge:${j.edge_fn}`) || []) pausedTargets.add(x.key)
  }
  const protectedBy = (r) => [g3dep.has(r.key) && 'g3-dependency', r.g3p && 'g3-pattern-unlisted', pausedTargets.has(r.key) && 'paused-target'].filter(Boolean)

  const classify = (r) => {
    if (r.kind === 'job') return classifyJob(r)
    if (r.kind === 'unresolved_rpc') { r.callers = []; r.ui = r.unresolvedFiles; r.specs = []; return ['UNPLACED', 'unresolved', 'called by code but no function of this name exists'] }
    const all = [...(callers.get(r.refName) || [])].sort()
    const live = all.filter(isLive)
    const uiRefs = ui.get(r.refName) || new Set()
    r.callers = all; r.ui = [...uiRefs].sort(); r.specs = [...(specs.get(r.refName) || [])].sort()
    r.kept = uiRefs.size > 0 || live.some(isKept)
    const status = r.reg?.status
    const d = dispositions.get(r.key)
    if (r.g3) return ['CONSUMER', 'g3', 'frozen consumer API (G3 baseline identity)']
    if (d) return [d.class, 'disposition', `${d.reason} [evidence: ${d.evidence}]`]
    if (status === 'retiring' || status === 'retired') return ['RETIRE', 'register', `component register: ${status}${r.reg.replaced_by ? `, replaced by ${r.reg.replaced_by}` : ''}`]
    if (r.schema === 'archive') return ['RETIRE', 'archive', 'kept in schema archive for recovery only']
    if (r.kind === 'edge_function') {
      const c = rules.configEdge.find((x) => x.re.test(r.name)); if (c) return ['CONFIG-SOURCE', 'decided', c.reason]
      if (rules.registerEdge.test(r.name)) return r.lit.length ? ['CONFIG-SOURCE', 'literals', `register loader holding ${r.lit.join(', ')} (route through C4/C5; gate B)`] : ['REGISTER', 'register-loader', 'generic register loader (no strong literal)']
    }
    if (r.kind === 'function' && rules.registerFn.test(r.name)) return r.lit.length ? ['CONFIG-SOURCE', 'literals', `register code holding ${r.lit.join(', ')} (route through C4/C5; gate B)`] : ['REGISTER', 'register-loader', 'generic register loader (no strong literal)']
    if (r.lit.length) return ['CONFIG-SOURCE', 'literals', `holds catalogue literals: ${r.lit.join(', ')}`]
    const prot = protectedBy(r)
    const f = fam(r.name)
    if (f && !r.kept && !prot.length) return ['RETIRE', 'family', f.reason]
    if (!live.length && !uiRefs.size && !(r.kind === 'edge_function' && r.last)) {
      if (prot.length) return ['UNPLACED', 'protected', `no static caller found, but protected (${prot.join(', ')})`]
      return ['RETIRE', 'unused', r.specs.length ? 'no static caller, schedule, screen or call (named only by tests)' : 'no static caller, schedule, screen or call']
    }
    // A retired-family name that is still used or protected is not promoted by a module rule: gate A places it.
    if (f) return ['UNPLACED', 'family-kept', `${f.reason}; but ${r.kept ? 'a kept caller uses it' : `protected (${prot.join(', ')})`}`]
    if (r.kind === 'function' && (rules.adminName.test(r.name) || rules.admin_read.schemas.includes(r.schema))) {
      // COORD-S1 release 53 §2.4: proof is a stable or immutable function with no write path; a volatile one is not proven
      if (!writes.get(r.key) && ['s', 'i'].includes(r.fn.vol)) return ['ADMIN-READ', 'admin', 'admin or portal read (stable or immutable; no write directly or through what it calls)']
      if (!writes.get(r.key)) return ['UNPLACED', 'admin-unproven', 'admin or portal read not proven: volatile, so a write path cannot be excluded']
    }
    if (r.kind !== 'function' && r.kind !== 'edge_function' && rules.adminName.test(r.name)) return ['ADMIN-READ', 'admin', 'admin or portal read']
    const m = mod(r.name); if (m) return ['CORE', 'module', m]
    if (r.kind === 'function' && writes.get(r.key) && rules.adminName.test(r.name)) return ['UNPLACED', 'admin-control', 'admin control that writes; not a read']
    return ['UNPLACED', 'none', 'no rule places it; gate A decides']
  }
  const classifyJob = (r) => {
    const j = r.job, status = r.reg?.status
    const targets = [...(j.refs || []).flatMap((n) => (byRef.get(n) || [])), ...(j.edge_fn ? byRef.get(`edge:${j.edge_fn}`) || [] : [])].filter((x) => x.kind !== 'job')
    r.callers = []; r.ui = []; r.specs = []; r.calls = [...new Set(targets.map((t) => t.sig))].sort()
    const paused = !j.active && !(status === 'retiring' || status === 'retired')
    r.decision = paused ? 'paused (release 56: stays paused; classified here; non-core retire at switchover)' : ''
    const d = dispositions.get(r.key)
    if (d) return [d.class, 'disposition', `${d.reason} [evidence: ${d.evidence}]`]
    if (status === 'retiring' || status === 'retired') return ['RETIRE', 'register', `component register: ${status}`]
    const cls = new Set(targets.map((t) => t.cls))
    const pick = ['CONSUMER', 'CORE', 'REGISTER', 'ADMIN-READ', 'CONFIG-SOURCE', 'UNPLACED'].find((c) => cls.has(c))
    if (!targets.length) return ['UNPLACED', 'none', 'calls nothing the inventory can name']
    if (!pick) return ['RETIRE', paused ? 'paused-legacy' : 'calls-retired', `${paused ? 'paused; ' : ''}calls only RETIRE objects`]
    return [pick === 'CONSUMER' ? 'CORE' : pick, paused ? 'paused-proposed' : 'calls', `${paused ? 'paused; proposed by what it calls: ' : 'calls '}${pick}`]
  }
  const classifyNamed = (r) => {
    const out = classify(r)
    if (out[0] !== 'RETIRE' || r.reg?.replaced_by) return out
    const doc = namedHit(r)
    if (!doc) return out
    r.namedDoc = doc
    return ['UNPLACED', 'named-in-use', `named in ${doc}; never RETIRE without a named replacement (release 243 §2); would be RETIRE (${out[1]}): ${out[2]}`]
  }
  for (let pass = 0; pass < 20; pass++) {
    let changed = 0
    for (const r of rows) { const [c, rule, why] = classifyNamed(r); if (c !== r.cls) changed++; const d = dispositions.get(r.key); Object.assign(r, { cls: c, rule, why, module: d?.module || (c === 'CORE' && rule === 'module' ? why : mod(r.name)) }) }
    if (!changed && pass > 0) break
  }

  // Holds: what blocks retirement, separate from the architectural class.
  const f7 = new Set(rules.holds?.f7 || [])
  for (const r of rows) {
    const h = []
    if (r.kind === 'unresolved_rpc') h.push('unresolved-reference')
    if (r.rule === 'admin-unproven') h.push('admin-read-unproven')
    if (r.kind === 'job' && r.decision) h.push('paused-until-switchover') // release 56: they stay paused; non-core retire at switchover
    if (r.kind === 'job' && r.job.active) h.push('active-job') // release 53 §2.5: every active cron job is held whatever its register state
    if (r.reg?.status === 'active' && r.cls === 'RETIRE') h.push('register-active')
    if (r.reg?.status === 'retiring' && r.reg.retire_after && new Date(r.reg.retire_after) > takenAt) h.push('future-grace')
    if (f7.has(r.sig) || f7.has(`${r.schema}.${r.name}`)) h.push('f7')
    if (r.kind !== 'job') for (const p of protectedBy(r)) h.push(p)
    // release 53 §2.2: no static caller is evidence, independent of the class (a family RETIRE with no caller is held too)
    if (['function', 'table', 'view', 'edge_function'].includes(r.kind) && !r.g3 && !(r.callers || []).length && !(r.ui || []).length && !r.last) h.push('no-static-caller')
    // ... and anything a deployed CONFIG-SOURCE edge function names stays until that edge is replaced
    if ((r.callers || []).some((c) => c.startsWith('edge:') && (byRef.get(c) || []).some((x) => x.cls === 'CONFIG-SOURCE'))) h.push('config-source-edge-caller')
    if (r.rule === 'named-in-use') h.push('named-in-use')
    // release 250 §1 (c), QA #2580: a CONFIG-SOURCE object named in the on-demand documents keeps its class (its literals are still reported)
    // but is held like a named RETIRE object, until a named replacement is registered
    if (r.cls === 'CONFIG-SOURCE' && !r.reg?.replaced_by) { const doc = namedHit(r); if (doc) { r.namedDoc = doc; h.push('named-in-use') } }
    if (r.cls === 'RETIRE' && r.kept) h.push('kept-caller')
    if (r.cls === 'RETIRE' && (r.callers || []).some((c) => c.startsWith('job:') && !c.endsWith('(paused)') && jobRow.get(c.slice(4))?.cls !== 'RETIRE')) h.push('active-job-caller')
    r.holds = [...new Set(h)].sort()
    r.eligible = r.cls === 'RETIRE' && r.holds.length === 0
  }
  // COORD-S1 release 250 §2: anything called from a UI root, a Worker, a workflow or another live edge function is never marked retiring,
  // unless that caller retires in the same release. Code files do not retire through the manifest, so a code caller always holds; an edge
  // function caller holds unless its own row would be marked (RETIRE or CONFIG-SOURCE, with no blocking hold). Repeated until nothing changes.
  const CC_BLOCK = ['code-caller', 'config-source-edge-caller', 'g3-dependency', 'named-object-held', 'named-in-use', 'kept-caller', 'active-job-caller', 'f7']
  const edgeRetires = (e) => (byRef.get(`edge:${e}`) || []).every((x) => ['RETIRE', 'CONFIG-SOURCE'].includes(x.cls) && !x.holds.some((hh) => CC_BLOCK.includes(hh)) && !(x.ui || []).length)
  for (const r of rows) { r.codeCallers = r.refName ? [...(codeRefs.get(r.refName) || [])].sort() : [] }
  for (let pass = 0; pass < 20; pass++) {
    let changed = 0
    for (const r of rows) {
      if (!['function', 'table', 'view', 'edge_function', 'job'].includes(r.kind) || r.holds.includes('code-caller')) continue
      const viaEdge = (r.callers || []).filter((c) => c.startsWith('edge:')).map((c) => c.slice(5)).filter((e) => e !== r.name && !edgeRetires(e))
      if (r.codeCallers.length || viaEdge.length) { r.holds = [...r.holds, 'code-caller'].sort(); r.eligible = false; changed++ }
    }
    if (!changed) break
  }

  // Settings, screens, specs and guides take their class from what they name.
  const clsOfName = (n) => (byRef.get(n) || []).map((x) => x.cls)
  // release 53 §2.3: a hold carries to what names the object; such a row is eligible only when every object it names is
  const heldOf = (names) => [...new Set(names.flatMap((n) => byRef.get(n) || []).filter((x) => !x.eligible).map((x) => x.sig))]
  const extra = (o) => { const held = heldOf(o.names || [])
    // release 250 §1 (c): a setting named by its full key in the on-demand documents is held, whatever retires around it
    const holds = [...(held.length ? ['named-object-held'] : []), ...(o.namedDoc && ['RETIRE', 'CONFIG-SOURCE'].includes(o.cls) ? ['named-in-use'] : [])]
    return { lit: [], weak: [], litCounts: {}, callers: [], ui: [], specs: [], ...o, holds, heldNames: held, eligible: o.cls === 'RETIRE' && !holds.length } }
  for (const s of snap.settings || []) {
    const named = [...new Set([...(s.used_by || '').matchAll(ID)].map((m) => m[0]).filter((n) => known.has(n)))]
    const cs = named.flatMap(clsOfName)
    const retire = cs.length > 0 && cs.every((c) => c === 'RETIRE')
    const sd = dispositions.get(`setting|${s.toolset}.${s.key}`)
    const sDoc = namedSetting(s)
    rows.push(extra({ names: named, namedDoc: sDoc, kind: 'setting', schema: s.toolset, name: s.key, sig: `${s.toolset}.${s.key}`, key: `setting|${s.toolset}.${s.key}`,
      ...(sd ? { cls: sd.class, rule: 'disposition', why: `${sd.reason} [evidence: ${sd.evidence}]`, module: sd.module || 'Platform' }
        : { cls: retire ? 'RETIRE' : 'CORE', rule: retire ? 'used-by-retired' : 'settings', why: retire ? `used only by RETIRE objects (${named.slice(0, 4).join(', ')})` : 'operational setting (G2)', module: 'Platform' }) }))
  }
  for (const p of opts.screens || []) {
    const retire = rules.screens_retire.pages.includes(p.page) || rules.screens_retire.tabs.includes(p.key)
    rows.push(extra({ kind: 'screen', schema: p.page, name: p.label, sig: p.key, key: `screen|${p.key}`,
      cls: retire ? 'RETIRE' : 'ADMIN-READ', rule: retire ? 'screen-retired' : 'screen', why: retire ? 'retired by UI-V743-Navigation; address redirects' : 'admin screen', module: '' }))
  }
  const docRow = (kind, file, text, keptCls, keptWhy) => {
    const named = [...tokens(text, ID, known)]
    const cs = named.flatMap(clsOfName)
    const allRetired = cs.length > 0 && cs.every((c) => c === 'RETIRE')
    const retiredNamed = named.filter((n) => clsOfName(n).includes('RETIRE')).length
    rows.push(extra({ names: named, kind, schema: '', name: file, sig: file, key: `${kind}|${file}`,
      cls: allRetired ? 'RETIRE' : keptCls, rule: allRetired ? 'names-only-retired' : kind, why: allRetired ? 'names only RETIRE objects' : `${keptWhy}${retiredNamed ? `; names ${retiredNamed} RETIRE object(s)` : ''}`, module: '' }))
  }
  for (const s of repo.specFiles) docRow('spec', s.file, s.text, 'CORE', 'test (G4)')
  for (const g of repo.guideFiles) docRow('guide', g.file, g.text, 'ADMIN-READ', 'guide or SOP')
  for (const g of rules.core_gaps) rows.push(extra({ kind: 'core_gap', schema: '', name: g.id, sig: g.id, key: `core_gap|${g.id}`, cls: 'CORE-GAP', rule: 'programme', why: g.what, module: '', inputs: g.inputs }))
  // Gate A by chain (release 56; QA-Untether-Tests #2389, release 58): a chain is its named roots and everything they reach through the call graph
  // (functions and views, transitively, never by name prefix), plus the jobs that call a member and the settings, specs and guides that name one.
  // An object shared by several chains belongs to each of them; membership never depends on the order the chains are declared. A chain with no
  // roots, a root that names nothing, or a bare root that names more than one object fails the run (fail closed).
  for (const r of rows) r.chains = []
  for (const ch of rules.chains || []) {
    if (!Array.isArray(ch.roots) || !ch.roots.length) throw new Error(`chain ${ch.id}: a chain needs at least one root`)
    const start = []
    for (const n of ch.roots) {
      const hit = byRef.get(n) || []
      if (!hit.length) throw new Error(`chain ${ch.id}: root ${n} is missing (no object of that name)`)
      if (hit.length > 1) throw new Error(`chain ${ch.id}: root ${n} is ambiguous (${hit.map((x) => x.key).join(', ')}): an overload or a shared name`)
      start.push(hit[0])
    }
    const seen = new Set(), stack = [...start]
    while (stack.length) {
      const x = stack.pop()
      if (seen.has(x.key)) continue
      seen.add(x.key)
      const refs = x.kind === 'function' ? x.fn.refs || [] : x.kind === 'view' ? viewRefs.get(x.sig) || [] : []
      for (const n of refs) for (const y of byRef.get(n) || []) if (!seen.has(y.key)) stack.push(y)
    }
    const member = (x) => seen.has(x.key)
    for (const r of rows) {
      const inChain = member(r)
        || (r.kind === 'job' && (r.calls || []).some((sg) => rows.some((x) => x.sig === sg && member(x))))
        || (['setting', 'spec', 'guide'].includes(r.kind) && (r.names || []).some((n) => (byRef.get(n) || []).some(member)))
      if (inChain) r.chains.push(ch.id)
    }
  }
  for (const r of rows) { r.chains.sort(); r.chain = r.chains.length ? r.chains.join(' ') : undefined }
  rows.sort((a, b) => a.key < b.key ? -1 : a.key > b.key ? 1 : 0)
  return rows
}

// code_callers (release 250 §2): UI, Worker and workflow files that name the object; its presence marks an inventory generated after that rule
const CSV_COLS = ['kind', 'schema', 'object', 'chain', 'class', 'module', 'rule', 'reason', 'holds', 'retire_eligible', 'literal_kinds', 'review_literals', 'callers', 'callers_md5', 'caller_sample', 'schedules_or_calls', 'ui_refs', 'spec_refs', 'g3', 'in_repo', 'deployed', 'register_status', 'last_call', 'decision', 'code_callers']
const VOLATILE = new Set(['callers', 'caller_sample', 'ui_refs', 'spec_refs', 'last_call', 'review_literals', 'reason', 'code_callers'])
const q = (v) => { const s = String(v ?? ''); return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s }
export function toCsvRows(rows) {
  return rows.map((r) => ({
    kind: r.kind, schema: r.schema, object: r.sig, chain: r.chain || '', class: r.cls, module: r.module || '', rule: r.rule, reason: r.why,
    literal_kinds: r.lit.map((k) => `${k}:${r.litCounts[k]}`).join(' '), review_literals: r.cls === 'CORE' || r.cls === 'ADMIN-READ' ? r.weak.join(' ') : '',
    holds: (r.holds || []).join(' '), retire_eligible: r.eligible ? 'yes' : '',
    callers: r.callers.length, callers_md5: r.callers.length ? crypto.createHash('md5').update(r.callers.join('\n')).digest('hex').slice(0, 12) : '', caller_sample: r.callers.slice(0, 6).join('; '),
    schedules_or_calls: r.kind === 'job' ? `${r.job.schedule}${r.job.active ? '' : ' paused'} -> ${(r.calls || []).slice(0, 4).join('; ')}` : r.callers.filter((c) => c.startsWith('job:')).join('; '),
    ui_refs: r.ui.length, spec_refs: r.specs.length, g3: r.g3 ? 'yes' : (r.g3p ? 'pattern only' : ''),
    in_repo: r.kind === 'edge_function' ? (r.inRepo ? 'yes' : 'no') : '', deployed: r.kind === 'edge_function' ? (r.deployed ? 'yes' : 'no') : '', register_status: r.reg ? `${r.reg.status}${r.reg.retire_after ? ` (${String(r.reg.retire_after).slice(0, 10)})` : ''}` : '',
    last_call: r.last || '', decision: r.decision || '', code_callers: (r.codeCallers || []).length,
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
  L.push(`- Class rules: \`scripts/untether/classes.json\` (md5 ${meta.rulesMd5}); dispositions \`scripts/untether/dispositions.json\` (md5 ${meta.dispMd5 || 'none'}); generator md5 ${meta.genMd5}`)
  L.push(`- Edge call log starts ${snap.edge_calls_since || 'unknown'}: no call evidence exists before that date.`, '')
  L.push('## 1. Counts by kind and class', '', `| Kind | ${CLASSES.join(' | ')} | Total |`, `|---|${CLASSES.map(() => '---:').join('|')}|---:|`)
  for (const k of kinds) L.push(`| ${k} | ${CLASSES.map((c) => count((r) => r.kind === k && r.cls === c) || '').join(' | ')} | ${count((r) => r.kind === k)} |`)
  L.push(`| **all** | ${CLASSES.map((c) => `**${count((r) => r.cls === c)}**`).join(' | ')} | **${rows.length}** |`, '')
  L.push('## 2. Gate A by chain (COORD-S1 release 56)', '', 'Each chain is returned and accepted on its own; its extraction (gate B) and core gaps start when it passes. There is one cutover at the end.', '')
  for (const ch of rules.chains || []) {
    const m = rows.filter((r) => (r.chains || []).includes(ch.id))
    L.push(`### 2.1 Chain \`${ch.id}\`: ${ch.label}`, '', `Roots: ${ch.roots.map((x) => `\`${x}\``).join(', ')} (${ch.evidence}). Members: the roots and everything they reach through the call graph, the jobs that call a member, and the settings, specs and guides that name one; an object shared by chains is in each. ${m.length} objects.`, '')
    L.push('| Class | Objects | Held | Needs a disposition |', '|---|---:|---:|---:|')
    for (const c of CLASSES) { const x = m.filter((r) => r.cls === c); if (x.length) L.push(`| ${c} | ${x.length} | ${x.filter((r) => r.holds.length).length} | ${c === 'UNPLACED' ? x.length : 0} |`) }
    const un = m.filter((r) => r.cls === 'UNPLACED')
    L.push('', `UNPLACED in this chain (each needs an evidence-bearing disposition before the chain is returned): ${un.length}`, '', '| Kind | Object | Rule | Holds |', '|---|---|---|---|')
    for (const r of un) L.push(`| ${r.kind} | \`${r.sig}\` | ${r.rule} | ${r.holds.join(' ') || '—'} |`)
    L.push('')
  }
  const paused = rows.filter((r) => r.kind === 'job' && r.decision)
  L.push(`### 2.2 Paused jobs (${paused.length}): ${rules.gate_a.paused_reason}`, '', 'No decision is open. Each carries the hold paused-until-switchover; its class follows what it calls.', '')
  L.push(`By class: ${CLASSES.map((c) => [c, paused.filter((r) => r.cls === c).length]).filter(([, n]) => n).map(([c, n]) => `${c} ${n}`).join(', ')}.`, '')
  L.push('### 2.3 F7, the alert outbox', '', rules.gate_a.f7, '')
  L.push('### 2.4 Reader container', '', rules.gate_a.container, '')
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
  const elig = ret.filter((r) => r.eligible)
  L.push('', `### 6.1 Holds: what blocks retirement`, '', `Class is architectural; a hold blocks retirement whatever the class. **Retire-eligible (RETIRE with no hold): ${elig.length} of ${ret.length}.** No object is retired from this file: every eligible object still gets a per-object usage check before any paste file.`, '')
  L.push('| Hold | Meaning | Objects | of which RETIRE |', '|---|---|---:|---:|')
  const HOLD_TEXT = { 'register-active': 'component register says active', 'future-grace': 'retiring, grace not yet passed', f7: 'alert interfaces held until the F7 decision', 'paused-target': 'called by a job in the paused-job list (pending decision)', 'paused-decision': 'job in the paused-job list',
    'g3-dependency': 'reached from the frozen consumer API', 'g3-pattern-unlisted': 'consumer name or schema pattern, not in the G3 baseline', 'admin-read-unproven': 'admin read not proven read-only', 'active-job': 'an active cron job (held whatever its register)', 'paused-until-switchover': 'paused job; stays paused, non-core retire at switchover', 'config-source-edge-caller': 'named by a CONFIG-SOURCE edge function; held until that edge is replaced', 'named-object-held': 'names an object that is held or not eligible', 'no-static-caller': 'no caller found by name; run-time or external calls not proven absent', 'kept-caller': 'a kept object or screen calls it',
    'active-job-caller': 'an active job calls it', 'unresolved-reference': 'code calls an RPC with no function of that name' }
  const holdNames = [...new Set(rows.flatMap((r) => r.holds || []))].sort()
  for (const h of holdNames) L.push(`| ${h} | ${HOLD_TEXT[h] || ''} | ${rows.filter((r) => (r.holds || []).includes(h)).length} | ${ret.filter((r) => r.holds.includes(h)).length} |`)
  const disp = rows.filter((r) => r.rule === 'disposition')
  L.push('', `## 6.2 Reviewed dispositions (${disp.length})`, '', 'From `scripts/untether/dispositions.json` (rules file `dispositions`): one decision per object, each with its live evidence. COORD-S1 and SS-Programme-Control review them at gate A.', '', '| Kind | Object | Class | Module | Evidence |', '|---|---|---|---|---|')
  for (const r of disp) L.push(`| ${r.kind} | \`${r.sig}\` | ${r.cls} | ${r.module || ''} | ${String(r.why).replace(/\|/g, '/')} |`)
  const unr = rows.filter((r) => r.kind === 'unresolved_rpc')
  const nmd = rows.filter((r) => r.rule === 'named-in-use')
  L.push('', `## 6.2a Named in on-demand documents and lane mailboxes (${nmd.length})`, '', 'Release 243 §2: these would be RETIRE by the rules above, but an on-demand document or a lane mailbox of the last 30 days names them, and the component register names no replacement. They are UNPLACED until gate A places them.', '', '| Kind | Object | Named in |', '|---|---|---|')
  for (const r of nmd) L.push(`| ${r.kind} | \`${r.sig}\` | ${r.namedDoc} |`)
  L.push('', `## 6.3 Unresolved RPC references (${unr.length})`, '', 'Code calls these by name, but the snapshot has no function of that name: removed, renamed, or created outside the scanned schemas. Each needs a disposition.', '', '| RPC | Called from |', '|---|---|')
  for (const r of unr) L.push(`| \`${r.sig}\` | ${r.ui.slice(0, 4).join(', ')}${r.ui.length > 4 ? ', …' : ''} |`)
  const g3p = rows.filter((r) => r.g3p)
  L.push('', `G3 pattern-only objects (consumer name or schema pattern, **not** in the baseline; protected, never CONSUMER): ${g3p.length}.`, '')
  const un = rows.filter((r) => r.cls === 'UNPLACED')
  L.push(`## 7. UNPLACED (${un.length}): gate A places these`, '', 'No reviewed rule places them. By kind and name prefix:', '', '| Kind | Prefix | Count |', '|---|---|---:|')
  const byPfx = {}; for (const r of un) { const k = `${r.kind}|${String(r.name).split(/[_-]/)[0]}`; byPfx[k] = (byPfx[k] || 0) + 1 }
  for (const [k, n] of Object.entries(byPfx).sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1))) { const [kind, p] = k.split('|'); L.push(`| ${kind} | ${p} | ${n} |`) }
  L.push('', '## 8. Method and limits', '')
  L.push('- Callers are found by name in function bodies, cron commands, triggers, view dependencies, rollup targets, admission rules, edge function sources and screens. Overloads share a name. Calls built at run time (dynamic SQL, `format(\'%I\')`) are not seen; an object only reached that way can show as unused. Gate A checks every RETIRE (unused) object against this before a paste file is written.')
  L.push('- An object whose only callers are RETIRE objects is classed RETIRE too (computed to a fixed point).')
  L.push('- A paused job is a live caller, and its targets carry the hold paused-target, until the Platform Admin decides the paused-job list.')
  L.push('- CONSUMER is the exact G3 baseline identity (75 functions and 48 relations held live) plus the five frozen edge functions. Everything those reach by name is held as g3-dependency.')
  L.push('- A kept caller (a CORE, CONSUMER, ADMIN-READ or REGISTER object, a scheduled job, a trigger, a view or a screen) outranks a retired-family name and the unused rule.')
  L.push('- ADMIN-READ needs read-only evidence: no write statement in the body or in anything it calls.')
  L.push('- The live check compares class, rule, holds, eligibility, caller fingerprint, G3 and deployment membership.')
  L.push('- Literal kinds are counted by pattern and can over-count (for example a date in a comment). They decide CONFIG-SOURCE only for the strong kinds; weak kinds are flagged for review.')
  L.push('- Row counts are planner estimates. Nothing in this file is a value from the catalogue.')
  return L.join('\n') + '\n'
}

async function screensFromNav() {
  try {
    const nav = await import(pathToFileURL(path.join(ROOT, 'src/nav-map.js')).href)
    const out = []
    for (const [key, p] of Object.entries(nav.PAGES || {})) { if (!p?.label) continue; out.push({ key, page: key, label: p.label }); for (const t of p.tabs || []) if (t?.label) out.push({ key: `${key}.${t.key}`, page: key, label: `${p.label} › ${t.label}` }) }
    if (!out.length) throw new Error('src/nav-map.js lists no screens')
    return out.sort((a, b) => a.key < b.key ? -1 : 1)
  } catch (e) { throw new Error(`cannot read the admin screens from src/nav-map.js: ${e.message}`) }
}

async function main(argv) {
  const a = {}; for (let i = 0; i < argv.length; i++) { const k = argv[i]; if (k.startsWith('--')) a[k.slice(2)] = argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[++i] : true }
  const sqlFile = path.join(ROOT, 'scripts/untether/snapshot.sql')
  if (a.sql) { process.stdout.write(fs.readFileSync(sqlFile, 'utf8')); return 0 }
  if (!a.snapshot) { console.error('usage: --sql | --snapshot <file> [--deployed <file>] [--named <list>] [--commit <sha>] (--out <dir> | --check <csv>)'); return 2 }
  const rules = loadRules(a.rules || undefined)
  const snap = readSnapshot(a.snapshot)
  let deployed = []
  if (a.deployed) {
    const list = JSON.parse(fs.readFileSync(a.deployed, 'utf8'))
    if (!Array.isArray(list) || !list.length) throw new Error('the deployed edge function list is empty or unreadable (fail closed)')
    deployed = list.map((f) => f.slug || f.name).filter(Boolean)
  }
  const namedDocs = a.named ? readNamed(a.named) : []
  const rows = buildInventory(snap, readRepo({ rules }), rules, { deployed, namedDocs, screens: await screensFromNav() })
  const md5 = (f) => crypto.createHash('md5').update(fs.readFileSync(f)).digest('hex')
  const dfile = path.join(ROOT, 'scripts/untether/dispositions.json')
  const meta = { commit: a.commit || '', rulesMd5: md5(path.join(ROOT, 'scripts/untether/classes.json')), dispMd5: fs.existsSync(dfile) ? md5(dfile) : '', genMd5: md5(new URL(import.meta.url)) }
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
