// Untether-Core C1 table: the comparison on pinned stored evidence (COORD-S1 release 152 item 2, option (a); release 148 item 4). Run by S1-Build.
// The table operation names columns only by all.table_column_roles (release 57). No reader today reads column roles, so the baseline is today's grid of
// the same stored bytes: coverage-sweep/entry-html-table.ts htmlTableGrid for each table of an HTML copy (the Markdown cells as stored), compared cell
// by cell with the table the operation chooses. A case exists only where all.table_column_roles is configured (live or drafted); with none configured
// the harness is wired with 0 cases, and 0 cases is reported as 0 cases, never as proved.
//
// The request: the case's field, the key as configured, and the input { identity: the evidence id, required_roles: every role the configured map
// names, in sorted order } (no caller names an anchor in phase 4, so the operation must find the one table carrying every configured role).
// Pin the set (Programme Control 22 Dec 2026 10:16 and 11:16, R133): per case the signed evidence SHA-256 and the stored text's, and a digest of the
// content type, the field, the key, the rules and input as dispatched and today's grids on the same bytes; globally the C1 build and the baseline
// reader's source.
// The case set is checked whole first (exit 2, NOT_RUN: no manifest, an incomplete one, a missing or blank evidence hash, an incomplete or duplicated
// set, or a fixture that differs from the manifest in any pinned field). Each case is decided by the dispatched answer: a refusal fails it;
// unbacked_values must be explicitly empty; every cell span must re-slice from the operation's own table reading; the chosen table's header and rows
// must equal today's grid of the same table, cell by cell (white space folded). A hold (no table or two tables carry the roles, a role on two columns)
// is not a pass: it is a difference for the reviewer, with the hold named. No catalogue value here: no header word, role name or label.
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { sha, canon, evidenceHashProblems, fixtureDigest, caseEntry, buildManifest, opsBuild, sourcesBuild, gate, notRun, cliPin } from './pinned-manifest.mjs'

const KEY = 'all.table_column_roles'
const NEED = ['evidence_id', 'evidence_sha256', 'text', 'content_type', 'field', 'keys']
export const BASELINE = 'entry-html-table.ts htmlTableGrid (Markdown cells as stored)'
export const BASELINE_SOURCES = ['supabase/functions/coverage-sweep/entry-html-table.ts']
/** What the manifest pins for this operation (pinned-manifest.mjs checkManifest). A page-level read: no course identity. */
export const SPEC = { harness: 'table', baselineSources: true, identityNullable: ['course_id'], pins: ['content_type', 'field', 'keys', 'rules', 'input', 'expected'] }

/** entry-html-table.ts, bundled exactly as checked in (htmlTableGrid only is used). */
export async function loadToday(root = process.cwd()) {
  const t = mkdtempSync(join(tmpdir(), 'c1-table-today-'))
  const entry = join(t, 'entry.ts')
  writeFileSync(entry, `export { htmlTableGrid } from ${JSON.stringify(resolve(root, 'supabase/functions/coverage-sweep/entry-html-table.ts'))};\n`)
  execFileSync(resolve(root, 'node_modules/.bin/esbuild'), [entry, '--bundle', '--format=esm', '--platform=neutral', `--outfile=${join(t, 'today.mjs')}`], { stdio: 'pipe' })
  return import(join(t, 'today.mjs'))
}

/** Every role the configured map names (sorted, each once): the roles the chosen table must carry. */
export const rolesOf = (map) => map && typeof map === 'object' && !Array.isArray(map) ? [...new Set(Object.values(map).map(String).filter((x) => x.trim()))].sort() : []
const request = (c) => ({ rules: { field: c.field, keys: c.keys }, input: { identity: String(c.evidence_id), required_roles: rolesOf(c.keys?.[KEY]) } })
const ws = (s) => String(s ?? '').replace(/\s+/g, ' ').trim()

/** Today's grids of the page: one string grid per table (HTML through htmlTableGrid, Markdown cells as stored). */
export function todayGrids(T, c) {
  if (String(c.content_type).toLowerCase().startsWith('text/html')) return [...c.text.matchAll(/<table\b[\s\S]*?<\/table>/gi)].map((m) => T.htmlTableGrid(m[0]).grid.map((r) => r.map(ws)))
  const out = [], lines = c.text.split(/\r?\n/)
  for (let i = 0; i < lines.length; i++) {
    if (!lines[i].trim().startsWith('|')) continue
    const block = []
    while (i < lines.length && lines[i].trim().startsWith('|')) {
      if (!/^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?$/.test(lines[i].trim())) block.push(lines[i].trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map(ws))
      i++
    }
    if (block.length) out.push(block)
  }
  return out
}

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, NEED.filter((k) => c?.[k] === undefined)]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const unhashed = evidenceHashProblems(cases)
  if (unhashed.length) return { ok: false, reason: 'evidence hash missing, blank or not a SHA-256', unhashed }
  const ids = cases.map((c) => c.evidence_id)
  const dup = ids.filter((k, i) => ids.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: fixtureDigest(cases) }
}

/** The semantic manifest of a complete case set under this build and today's grid reader (throws on an incomplete set). */
export async function pinManifest(cases, { T, root } = {}) {
  const set = caseSet(cases)
  if (!set.ok) throw Error(`case set ${set.reason}`)
  T = T ?? await loadToday(root)
  return buildManifest(SPEC, { build: { ops: opsBuild(root) }, baseline: { reader: BASELINE, sources: sourcesBuild(BASELINE_SOURCES, root) },
    entries: cases.map((c) => { const { rules, input } = request(c)
      return caseEntry({ key: String(c.evidence_id), evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, text: c.text, identity: { course_id: c.course_id ?? null },
        pins: { content_type: c.content_type, field: rules.field, keys: c.keys, rules, input, expected: todayGrids(T, c) } }) }) })
}

/** The chosen table against today's grid of the same table: equal, or the first differing cell named. */
export function compare(grids, chosen) {
  const k = Number(String(chosen.id).replace(/^t/, ''))
  const today = Number.isInteger(k) ? grids[k] : undefined
  if (!today) return { equal: false, note: `today has no grid for table ${chosen.id}` }
  const c1 = [chosen.header.map((h) => ws(h.text)), ...chosen.rows.map((r) => r.map((x) => ws(x.text)))]
  if (c1.length !== today.length) return { equal: false, note: `rows: today ${today.length}, C1 ${c1.length}` }
  for (let r = 0; r < c1.length; r++) {
    const n = Math.max(c1[r].length, today[r].length)
    for (let q = 0; q < n; q++) if ((c1[r][q] ?? '') !== (today[r][q] ?? '')) return { equal: false, note: `cell ${r}:${q} differs` }
  }
  return { equal: true, note: null }
}

/** C1's cell spans re-sliced: the operation's own table reading of the stored page gives the same cell text at each span. */
function resliced(O, c, a) {
  const html = String(c.content_type).toLowerCase().startsWith('text/html')
  const tables = html ? O.table.htmlTables(c.text) : O.table.markdownTables(c.text)
  return (a.spans ?? []).every((s) => {
    if (s.kind === 'line') return true  // an anchor line; phase 4 dispatches no anchor
    if (s.stream === 'table') { const t = tables.find((x) => x.id === s.table); const cell = t && (s.row === 0 ? t.header[s.col] : t.rows.find((r) => r[0]?.row === s.row)?.[s.col]); return cell?.text === s.text }
    const t = tables.find((x) => x.lineOf?.includes(s.row)); if (!t) return false
    const k = t.lineOf.indexOf(s.row), cell = k === 0 ? t.header[s.col] : t.rows[k - 1]?.[s.col]
    return cell?.text === s.text
  })
}

/** `pinned` is the whole manifest (pinManifest); a null pin, an incomplete manifest or a fixture that differs from it is NOT_RUN (status 2). */
export async function runLedger(cases, { O, T, pinned = null, root } = {}) {
  if (pinned === null || pinned === undefined) return notRun('unpinned run: a complete pinned manifest is required (the pin is null)')
  const set = caseSet(cases)
  if (!set.ok) return notRun(`case set ${set.reason}`, { set })
  T = T ?? await loadToday(root)
  const g = gate(SPEC, pinned, await pinManifest(cases, { T, root }))
  if (!g.ok) return notRun(g.reason, { set, missing: g.missing, differs: g.differs })
  O = O ?? await loadOps()
  const build = `pinned-comparison@${pinned.build.ops}`
  const rows = []
  let failures = 0
  for (const c of cases) {
    const { rules, input } = request(c)
    const a = await O.ops.runOp({ op: 'table', op_version: 1, job_id: 'pinned-comparison', item_id: c.evidence_id,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: c.content_type, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input },
      { build, maxBytes: 1 << 26, maxPages: 1 })
    const grids = todayGrids(T, c)
    let r = { equal: false, note: a.refusal ?? 'not dispatched' }, backed = false, ok = false
    if (a.ok === true) {
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0
      ok = resliced(O, c, a)
      const hold = a.result?.hold ?? null
      r = hold ? { equal: false, note: `C1 holds: ${hold}` } : compare(grids, { id: a.result.table, header: a.result.header ?? [], rows: (a.result.rows ?? []).map((row) => row.cells ?? row) })
    }
    if (!r.equal || !backed || !ok) failures++
    rows.push({ op: 'table', evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, sha256: sha(c.text), manifest: pinned.digest, baseline_reader: BASELINE,
      baseline_output_digest: sha(canon(grids)), c1_output_digest: a.ok === true ? sha(canon(a.result)) : null,
      equal: r.equal, class: null, note: r.note, backed, resliced: ok, case_set: set.digest, dispatched: a.ok === true,
      answer: { ok: a.ok === true, refusal: a.refusal ?? null, key: a.key ?? null, hold: a.result?.hold ?? null, table: a.result?.table ?? null, unbacked_values: a.unbacked_values ?? null } })
  }
  return { ok: failures === 0, status: failures ? 1 : 0, rows, set, manifest: pinned.digest }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const pinOnly = process.argv[2] === '--pin'
  const cases = JSON.parse(fs.readFileSync(process.argv[pinOnly ? 3 : 2], 'utf8'))
  if (pinOnly) { console.log(JSON.stringify(await pinManifest(cases), null, 1)); process.exit(0) }
  const p = cliPin('TABLE')
  const r = p.error ? { status: 2, rows: [], error: p.error } : await runLedger(cases, { pinned: p.pinned })
  if (r.error) console.error(r.error + ' ' + JSON.stringify({ set: r.set, missing: r.missing, differs: r.differs }))
  else console.error(JSON.stringify({ case_set: r.set.digest, manifest: r.manifest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
