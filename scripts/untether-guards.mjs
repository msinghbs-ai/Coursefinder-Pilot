#!/usr/bin/env node
// CF-247 UNTETHER-01 phase 7 guards (Engine-UntetherGuards; V743-UNTETHER-PROGRAMME.md section 5 phase 7; COORD-S1 release 148 item 1).
// Report mode until the cutover (scripts/untether/guard-mode.json): the guards list and count what they find and never fail; the cutover
// release switches each to enforce, where any finding fails.
//
//   allowlist  Every database function, edge function and scheduled job must be classed CORE, CONSUMER, ADMIN-READ or REGISTER in the
//              generated inventory (scripts/untether-inventory.mjs, the reviewed classes in scripts/untether/classes.json). With --snapshot
//              (the live snapshot the inventory workflow takes) it judges all three kinds; without it, only the edge functions this repository
//              holds (their class is decided from the repository alone).
//   literals   No provider UUID, university name or host, course code, country branch or catalogue literal (the inventory's literal kinds)
//              in engine code (supabase/functions) or migrations (supabase/migrations; in enforce mode only those after
//              literals_migrations_after). Configuration fixtures (tests/fixtures) and tests are not engine code.
//
// Literal VALUES are never printed, only kinds, counts, file names and opaque finding identities: the output goes to public repositories and
// run summaries.
//
// Usage: node scripts/untether-guards.mjs allowlist [--snapshot s.json] [--deployed d.json] [--named list.txt] [--json]
//        node scripts/untether-guards.mjs record [--allowlist-json live.json | --snapshot s.json ...] [--source <run>] [--first]
//        node scripts/untether-guards.mjs baseline-check [--base origin/main]
//        node scripts/untether-guards.mjs literals [--json]
import fs from 'node:fs'
import path from 'node:path'
import { pathToFileURL } from 'node:url'
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { buildInventory, loadRules, readRepo, readSnapshot, readNamed, literalCounts, literalMatches } from './untether-inventory.mjs'

const ROOT = process.cwd()
export const KEPT = ['CORE', 'CONSUMER', 'ADMIN-READ', 'REGISTER']
export const GUARDED_KINDS = ['function', 'edge_function', 'job']

export function guardMode(file = path.join(ROOT, 'scripts/untether/guard-mode.json')) {
  const m = JSON.parse(fs.readFileSync(file, 'utf8'))
  for (const k of ['allowlist', 'literals']) if (!MODES.includes(m[k])) throw new Error(`guard-mode.json: ${k} must be ${MODES.join(', ')}`)
  return m
}

// COORD-S1 release 243 §4 (Untether-Cutover): at the cutover the guards enforce against a recorded baseline. A new finding fails, a count
// may only fall, and the baseline file changes only downwards (baseline-check against the base branch). Zero stays the exit criterion
// (UNTETHER-01 §8 item 4); 'enforce' (any finding fails) is the end state.
export const MODES = ['report', 'baseline', 'enforce']
export const BASELINE_FILE = path.join(ROOT, 'scripts/untether/guard-baseline.json')
export function readBaseline(file = BASELINE_FILE) {
  if (!fs.existsSync(file)) throw new Error(`${path.relative(ROOT, file)} is missing: baseline mode needs a recorded baseline (fail closed)`)
  return JSON.parse(fs.readFileSync(file, 'utf8'))
}
const objKey = (o) => `${o.kind}|${o.object}`
// counts are judged per kind: an object moving between two classes outside the kept ones (RETIRE to UNPLACED at a review) is not a rise
const byKind = (bkc) => { const o = {}; for (const [k, n] of Object.entries(bkc || {})) { const kind = k.split(':')[0]; o[kind] = (o[kind] || 0) + n } return o }
// Allow-list findings judged against the baseline for their scope: what is new, and any kind:class count that rose.
export function allowlistAgainst(f, baseline) {
  const b = baseline?.allowlist?.[f.scope]
  if (!b) return { failures: [`no recorded ${f.scope} allow-list baseline (fail closed)`], added: [], rose: [] }
  const known = new Set(b.objects)
  const added = f.objects.map(objKey).filter((k) => !known.has(k))
  const was = byKind(b.byKindClass)
  const rose = Object.entries(byKind(f.byKindClass)).filter(([k, n]) => n > (was[k] || 0)).map(([k, n]) => `${k} ${was[k] || 0} -> ${n}`)
  return { failures: [...added.map((k) => `new: ${k}`), ...rose.map((r) => `rose: ${r}`)], added, rose }
}
// COORD-S1 release 246 §1: each literal finding has a stable opaque identity, a digest of its file, its kind and the normalised literal. The
// literal itself is never stored or printed; the digest is what the baseline and the logs carry.
export function literalIdentity(file, kind, literal) {
  return createHash('sha256').update(`${file}\u0000${kind}\u0000${literal}`).digest('hex').slice(0, 20)
}
// Literal findings judged against the baseline (release 244 §2 (i), release 246 §1): any finding identity not in the baseline fails, whatever
// the counts do, so a new literal cannot hide behind a removed one; and a file's count of a kind may only fall.
export function literalsAgainst(f, baseline) {
  const b = baseline?.literals?.files
  const known = baseline?.literals?.ids
  if (!b) return { failures: ['no recorded literal baseline (fail closed)'], added: [] }
  if (!Array.isArray(known)) return { failures: ['the literal baseline holds no finding identities (fail closed)'], added: [] }
  const ids = new Set(known)
  const failures = []; const added = []
  for (const s of Object.values(f.areas)) for (const x of s.files) {
    if (!Array.isArray(x.ids)) { failures.push(`${x.file}: findings carry no identities (fail closed)`); continue }
    for (const id of x.ids) if (!ids.has(id)) { added.push(id); failures.push(`${x.file} new finding ${id}`) }
    for (const [k, n] of Object.entries(x.kinds || { any: x.total })) {
      const was = b[x.file]?.[k] || 0
      if (n > was) failures.push(`${x.file} ${k}: ${was} -> ${n}`)
    }
  }
  return { failures, added }
}
// COORD-S1 releases 329 §1 and 330 §1 (i): a finding joins the baseline only as a reviewed entry. Each entry names one file, one kind, one
// finding identity that the new baseline holds for that file and kind, a reason and the approval; an entry missing any of them is itself a
// failure. Only the entries the base baseline does not already hold may raise a count or add an identity, by exactly one each.
const REVIEWED_FIELDS = ['file', 'kind', 'id', 'reason', 'approved']
export function reviewedAdditions(prev, next) {
  const was = new Set((prev?.literals?.reviewed || []).map((r) => r?.id))
  const ids = new Set(next?.literals?.ids || [])
  const invalid = []; const added = []
  for (const r of next?.literals?.reviewed || []) {
    const missing = REVIEWED_FIELDS.filter((k) => typeof r?.[k] !== 'string' || !r[k].trim())
    if (missing.length) { invalid.push(`literals: reviewed entry without ${missing.join(', ')}`); continue }
    if (!/^[0-9a-f]{20}$/.test(r.id) || !ids.has(r.id)) { invalid.push(`literals: reviewed entry ${r.id} is not a finding identity the baseline holds`); continue }
    if (!(next.literals.files?.[r.file]?.[r.kind] > 0)) { invalid.push(`literals: reviewed entry ${r.id} names no ${r.kind} finding in ${r.file}`); continue }
    if (!was.has(r.id)) added.push(r)
  }
  return { invalid, added }
}
// The baseline only falls: every object and file in the new baseline is in the old one, and no count is higher.
export function baselineOnlyFalls(prev, next) {
  const out = []
  if (!prev) return out
  const rv = reviewedAdditions(prev, next)
  out.push(...rv.invalid)
  const allowRise = {}; for (const r of rv.added) allowRise[`${r.file}\u0000${r.kind}`] = (allowRise[`${r.file}\u0000${r.kind}`] || 0) + 1
  const allowId = new Set(rv.added.map((r) => r.id))
  for (const scope of Object.keys(next.allowlist || {})) {
    const p = prev.allowlist?.[scope]; if (!p) { out.push(`allowlist.${scope}: added scope`); continue }
    const known = new Set(p.objects)
    for (const k of next.allowlist[scope].objects) if (!known.has(k)) out.push(`allowlist.${scope}: added ${k}`)
    const was = byKind(p.byKindClass)
    for (const [k, n] of Object.entries(byKind(next.allowlist[scope].byKindClass))) if (n > (was[k] || 0)) out.push(`allowlist.${scope}: ${k} rose ${was[k] || 0} -> ${n}`)
  }
  for (const [file, kinds] of Object.entries(next.literals?.files || {})) for (const [k, n] of Object.entries(kinds)) {
    const was = prev.literals?.files?.[file]?.[k] || 0
    if (n > was + (allowRise[`${file}\u0000${k}`] || 0)) out.push(`literals: ${file} ${k} rose ${was} -> ${n}`)
  }
  // release 246 §1: the identities only fall too; one that the base baseline does not hold is a new finding, whatever the counts do
  if (!Array.isArray(next.literals?.ids)) out.push('literals: the new baseline holds no finding identities')
  else if (!Array.isArray(prev.literals?.ids)) out.push('literals: the base baseline holds no finding identities')
  else { const was = new Set(prev.literals.ids); for (const id of next.literals.ids) if (!was.has(id) && !allowId.has(id)) out.push(`literals: added finding ${id}`) }
  return out
}
export function recordBaseline({ live = null, repository, literals, source = '', reviewed = [] }) {
  const scope = (f) => ({ judged: f.judged, outside: f.outside, byKindClass: f.byKindClass, objects: f.objects.map(objKey).sort() })
  const files = {}; const ids = new Set()
  for (const s of Object.values(literals.areas)) for (const x of s.files) {
    files[x.file] = Object.fromEntries(Object.entries(x.kinds || { any: x.total }).sort())
    for (const id of x.ids || []) ids.add(id)
  }
  return { _comment: 'UNTETHER-01 phase 7 guard baseline (COORD-S1 release 243 §4, release 246 §1). Recorded by `node scripts/untether-guards.mjs record`; it only falls (baseline-check). Object names, counts and opaque literal finding identities (a digest of file, kind and normalised literal) only, never a literal value.',
           source, allowlist: { ...(live ? { live: scope(live) } : {}), repository: scope(repository) },
           literals: { total: literals.total, files: Object.fromEntries(Object.entries(files).sort()), ids: [...ids].sort(),
                       // release 330 §1 (i): reviewed entries carry forward while their finding is still there
                       ...(reviewed.some((r) => ids.has(r?.id)) ? { reviewed: reviewed.filter((r) => ids.has(r?.id)) } : {}) } }
}

const EMPTY_SNAPSHOT = { functions: [], relations: [], jobs: [], triggers: [], view_refs: [], rollup_targets: [], admission_rules: [], register: [], settings: [], consumer: [{}] }

// The allow-list guard: objects of the guarded kinds whose class is not a kept class.
export function allowlistFindings({ snap = null, repo = null, rules = null, deployed = [], namedDocs = [] } = {}) {
  // Without a snapshot the live chain roots name nothing, so the repository-only build leaves the chains out (as the inventory spec does).
  const r = rules || (snap ? loadRules() : { ...loadRules(), chains: [] })
  const rows = buildInventory(snap || EMPTY_SNAPSHOT, repo || readRepo({ rules: r }), r, { screens: [], deployed, namedDocs })
  const kinds = snap ? GUARDED_KINDS : ['edge_function']
  const judged = rows.filter((x) => kinds.includes(x.kind))
  const outside = judged.filter((x) => !KEPT.includes(x.cls))
  const byKindClass = {}
  for (const x of outside) { const k = `${x.kind}:${x.cls}`; byKindClass[k] = (byKindClass[k] || 0) + 1 }
  return { scope: snap ? 'live' : 'repository', judged: judged.length, outside: outside.length, byKindClass,
           objects: outside.map((x) => ({ kind: x.kind, object: x.sig || x.key, cls: x.cls })).sort((a, b) => (a.kind + a.object).localeCompare(b.kind + b.object)) }
}

function walk(dir, keep) {
  const out = []
  if (!fs.existsSync(dir)) return out
  for (const d of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, d.name)
    if (d.isDirectory()) out.push(...walk(p, keep)); else if (keep(p)) out.push(p)
  }
  return out.sort()
}
const rel = (p) => path.relative(ROOT, p).split(path.sep).join('/')
const migVersion = (f) => (path.basename(f).match(/^(\d{14})_/) || [])[1] || null

// One file's literal findings: counts per kind and the sorted distinct finding identities (never a value).
export function fileLiterals(file, text) {
  const c = literalCounts(text)
  const total = Object.values(c).reduce((a, b) => a + b, 0)
  if (!total) return null
  const ids = [...new Set(literalMatches(text).map(([k, v]) => literalIdentity(file, k, v)))].sort()
  return { file, total, kinds: c, ids }
}
// Findings for files given as text ({ area: { file: text } }), in the shape literalFindings returns: used by the fixtures (no repository read).
export function literalFindingsFromTexts(areaTexts) {
  const out = { migrations_after: null, areas: {} }
  for (const [area, files] of Object.entries(areaTexts)) {
    const perFile = Object.entries(files).map(([f, t]) => fileLiterals(f, t)).filter(Boolean)
    const byKind = {}; for (const x of perFile) for (const [k, v] of Object.entries(x.kinds)) byKind[k] = (byKind[k] || 0) + v
    out.areas[area] = { files_scanned: Object.keys(files).length, files_with_literals: perFile.length, total: perFile.reduce((a, b) => a + b.total, 0), byKind, files: perFile }
  }
  out.total = Object.values(out.areas).reduce((a, b) => a + b.total, 0)
  return out
}

// The literal guard: literal kinds found in engine code and migrations (configuration fixtures and tests are not engine code).
export function literalFindings({ migrationsAfter = null } = {}) {
  const areas = {
    edge_functions: walk(path.join(ROOT, 'supabase/functions'), (p) => /\.(ts|js|mjs)$/.test(p) && !/(^|\/)(tests?|__tests__)\//.test(rel(p)) && !/\.test\.(ts|js)$/.test(p)),
    migrations: walk(path.join(ROOT, 'supabase/migrations'), (p) => p.endsWith('.sql')).filter((f) => !migrationsAfter || (migVersion(f) && migVersion(f) > migrationsAfter)),
  }
  const out = { migrations_after: migrationsAfter, areas: {} }
  for (const [area, files] of Object.entries(areas)) {
    const byKind = {}; const perFile = []
    for (const f of files) {
      const x = fileLiterals(rel(f), fs.readFileSync(f, 'utf8'))
      if (!x) continue
      perFile.push(x)
      for (const [k, v] of Object.entries(x.kinds)) byKind[k] = (byKind[k] || 0) + v
    }
    perFile.sort((a, b) => b.total - a.total || a.file.localeCompare(b.file))
    out.areas[area] = { files_scanned: files.length, files_with_literals: perFile.length, total: perFile.reduce((a, b) => a + b.total, 0), byKind, files: perFile }
  }
  out.total = Object.values(out.areas).reduce((a, b) => a + b.total, 0)
  return out
}

function print(name, mode, f, json) {
  if (json) { console.log(JSON.stringify({ guard: name, mode, ...f }, null, 1)); return }
  if (name === 'allowlist') {
    console.log(`Allow-list guard (${mode}, ${f.scope}): ${f.outside} of ${f.judged} objects outside CORE, CONSUMER, ADMIN-READ and REGISTER`)
    for (const [k, n] of Object.entries(f.byKindClass).sort()) console.log(`  ${k}: ${n}`)
  } else {
    console.log(`Literal guard (${mode}${f.migrations_after ? `, migrations after ${f.migrations_after}` : ''}): ${f.total} literals`)
    for (const [a, s] of Object.entries(f.areas)) {
      console.log(`  ${a}: ${s.total} literals in ${s.files_with_literals} of ${s.files_scanned} files ${JSON.stringify(s.byKind)}`)
      for (const x of s.files.slice(0, 10)) console.log(`    ${x.file}: ${x.total} ${JSON.stringify(x.kinds)}`)
    }
  }
}

export async function main(argv) {
  const [guard, ...rest] = argv
  const a = {}
  for (let i = 0; i < rest.length; i++) { const k = rest[i].replace(/^--/, ''); a[k] = rest[i + 1] && !rest[i + 1].startsWith('--') ? rest[++i] : true }
  const mode = guardMode()
  if (guard === 'allowlist') {
    const snap = a.snapshot ? readSnapshot(a.snapshot) : null
    let deployed = []
    if (a.deployed) {
      const list = JSON.parse(fs.readFileSync(a.deployed, 'utf8'))
      if (!Array.isArray(list) || !list.length) throw new Error('the deployed edge function list is empty or unreadable (fail closed)')
      deployed = list.map((f) => f.slug || f.name).filter(Boolean)
    }
    const f = allowlistFindings({ snap, deployed, namedDocs: a.named ? readNamed(a.named) : [] })
    print('allowlist', mode.allowlist, f, a.json)
    if (mode.allowlist === 'baseline') { const r = allowlistAgainst(f, readBaseline()); for (const x of r.failures.slice(0, 50)) console.error(`  baseline: ${x}`); return r.failures.length ? 1 : 0 }
    return mode.allowlist === 'enforce' && f.outside > 0 ? 1 : 0
  }
  if (guard === 'literals') {
    const f = literalFindings({ migrationsAfter: mode.literals === 'enforce' ? mode.literals_migrations_after : null })
    print('literals', mode.literals, f, a.json)
    if (mode.literals === 'baseline') { const r = literalsAgainst(f, readBaseline()); for (const x of r.failures.slice(0, 50)) console.error(`  baseline: ${x}`); return r.failures.length ? 1 : 0 }
    return mode.literals === 'enforce' && f.total > 0 ? 1 : 0
  }
  if (guard === 'record') {
    // --allowlist-json: the live allow-list findings (ALLOWLIST-GUARD.json from the inventory workflow), or --snapshot to judge here.
    let live = null
    if (a['allowlist-json']) live = JSON.parse(fs.readFileSync(a['allowlist-json'], 'utf8'))
    else if (a.snapshot) live = allowlistFindings({ snap: readSnapshot(a.snapshot), deployed: a.deployed ? JSON.parse(fs.readFileSync(a.deployed, 'utf8')).map((x) => x.slug || x.name) : [], namedDocs: a.named ? readNamed(a.named) : [] })
    if (live && live.scope !== 'live') throw new Error('the live allow-list findings are not live-scoped')
    const prev = fs.existsSync(BASELINE_FILE) ? readBaseline() : null
    const next = recordBaseline({ live, repository: allowlistFindings(), literals: literalFindings(), source: a.source || '', reviewed: prev?.literals?.reviewed || [] })
    const up = baselineOnlyFalls(prev, next)
    if (up.length && !a.first) { for (const x of up.slice(0, 50)) console.error(`  ${x}`); console.error('record: the baseline may only fall (give --first only for the first recording)'); return 1 }
    fs.writeFileSync(BASELINE_FILE, JSON.stringify(next, null, 1) + '\n')
    console.log(`recorded: allowlist ${Object.entries(next.allowlist).map(([k, v]) => `${k} ${v.outside}`).join(', ')}; literals ${next.literals.total}`)
    return 0
  }
  if (guard === 'baseline-check') {
    // The baseline file changes only downwards against the base branch (default origin/main).
    const ref = a.base || 'origin/main'
    let prev = null
    try { prev = JSON.parse(execFileSync('git', ['show', `${ref}:scripts/untether/guard-baseline.json`], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] })) } catch { prev = null }
    const up = baselineOnlyFalls(prev, readBaseline())
    for (const x of up.slice(0, 50)) console.error(`  ${x}`)
    console.log(`baseline-check against ${ref}: ${prev ? (up.length ? `${up.length} rise(s)` : 'only falls') : 'no baseline on the base branch'}`)
    return up.length ? 1 : 0
  }
  console.error('usage: untether-guards.mjs allowlist|literals|record|baseline-check [--snapshot s.json] [--deployed d.json] [--json]')
  return 2
}

if (import.meta.url === pathToFileURL(process.argv[1] || '').href) main(process.argv.slice(2)).then((code) => process.exit(code))
