// Untether-Core C1 PDF cell grid: the comparison on pinned stored evidence (C1 spec §5 and §10). Run by S1-Build; rolled back by construction (it
// reads files and writes only its ledger to stdout).
// Today's reader runs here on the same positioned pages: the container's pdfTablesScoped (server.ts, the s1253 retry over pdf.ts pdfTables), cut
// from server.ts as it stands (pdf-cell-corpus.mjs loadToday). S1-Build may instead pass the container's own answer: case.today is the `pdf` object
// the /process route returned for the same stored PDF (status, reason, tables).
// For each stored PDF S1-Build saves a local case file (kept out of the repository: it holds a university's document) with:
//   evidence_id, sha256 (the stored PDF's), doc_pages (its page count), pages (its positioned pages: pdf.ts pdfPages, as the entry_inspect export and
//   tests/fixtures/entry-matrix/pdf give them), field, keys (the op's rule keys), optionally header_columns (the pdf_rows mapping's) and today,
// then
//   node cloudflare/reader-burst/test/c1/pinned-pdf-cell-grid-compare.mjs cases.json > ledger.jsonl   (C1_PDF_GRID_CASESET=<digest> pins the set)
// The case set is checked whole first (exit 2, NOT_RUN, when it is incomplete, duplicated or not the pinned one). Each case is decided by the
// dispatched answer, signed: unbacked_values must be empty and every cell span must re-slice from the case's own pages (pdf.ts pdfBoxText on its box).
// Compared: whether a table was proven, and each proven table's page, header and width, in order. A difference from today fails unless it is the
// classified kind (programme phase 4, class b: the new result is kept, a live change goes to Layer 4):
//   scope_rule_reads_held_today: today holds the document; the configured page scope (all.pdf_page_scope_patterns) selects pages the same prover proves.
import fs from 'node:fs'
import zlib from 'node:zlib'
import crypto from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { loadToday } from './pdf-cell-corpus.mjs'
import { evidenceHashProblems, caseEntry, buildManifest, opsBuild, sourcesBuild, gate, notRun, isHex64 } from './pinned-manifest.mjs'

const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
const NEED = ['evidence_id', 'sha256', 'doc_pages', 'pages', 'field', 'keys']
const KEY = 'compare-only-signing-key'

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, NEED.filter((k) => c?.[k] === undefined)]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const ids = cases.map((c) => c.evidence_id)
  const dup = ids.filter((k, i) => ids.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: sha(canon(cases.map((c) => [c.evidence_id, c.sha256, sha(canon(c.pages)), c.field, canon(c.keys), canon(c.header_columns ?? null)]).sort((a, b) => (canon(a) < canon(b) ? -1 : 1)))) }
}

// the evidence the operation is handed here is the case's positioned pages (their canonical JSON); the container hands it the stored PDF's bytes and
// extracts the same pages with pdfPages
function request(O, c) {
  const text = canon(c.pages), rules = { field: c.field, keys: c.keys }
  return { op: 'pdf_cell_grid', op_version: 1, job_id: 'compare', item_id: c.evidence_id, evidence: { evidence_id: c.evidence_id, sha256: sha(text), content_type: 'application/pdf', text },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), ...(c.header_columns ? { input: { header_columns: c.header_columns } } : {}) }
}
const positioned = (c) => async (_bytes, max) => ({ numPages: c.doc_pages, pages: c.pages.slice(0, max) })

/** C1's cell spans re-sliced: the same items of the same page inside the span's box give the span's text. */
export function resliced(T, c, a) {
  return a.spans.every((s) => { const pg = c.pages.find((p) => p.p === s.page); return !!pg && Array.isArray(s.bbox) && T.pdfBoxText(pg, s.bbox) === s.text })
}
const tablesOf = (t) => (t?.status === 'ok' ? t.tables.map((x) => ({ page: x.page, header: x.header, columns: x.columns })) : [])

export async function runLedger(cases, { O, T, pinned } = {}) {
  const set = caseSet(cases)
  if (!set.ok) return { status: 2, reason: 'NOT_RUN', set, rows: [] }
  if (pinned && set.digest !== pinned) return { status: 2, reason: 'NOT_RUN', set: { ok: false, reason: 'not the pinned set', digest: set.digest }, rows: [] }
  const rows = []
  for (const c of cases) {
    const r = request(O, c)
    const a = await O.contract.sign(await O.ops.runOp(r, { build: 'compare', maxBytes: 1 << 28, maxPages: Number(c.max_pages ?? c.doc_pages), pdfPositioned: positioned(c) }), KEY)
    const today = c.today ?? T.pdfTablesScoped(c.pages).t
    const base = { op: 'pdf_cell_grid', evidence_id: c.evidence_id, sha256: c.sha256, baseline_reader: c.today ? 'container /process (pdfTablesScoped)' : 'server.ts pdfTablesScoped over pdf.ts pdfTables' }
    const was = { proven: today?.status === 'ok', tables: tablesOf(today) }
    const now = { proven: a.ok === true, tables: a.ok ? a.result.pages.flatMap((p) => p.tables.map((t) => ({ page: p.n, header: t.header.map((h) => h.text), columns: t.columns }))) : [] }
    const equal = canon(was) === canon(now)
    const held = !a.ok && a.refusal !== 'NO_MATCH'  // a refusal other than an unproven document fails the case
    const note = equal ? null : !was.proven && now.proven && /^scoped/.test(a.result.read) && c.keys['all.pdf_page_scope_patterns'] ? 'scope_rule_reads_held_today' : null
    rows.push({ ...base, baseline_output_digest: sha(canon(was)), c1_output_digest: sha(canon(now)), equal, class: equal ? null : note ? 'b' : null,
      note: held ? a.refusal : equal ? null : note ?? `unclassified difference: today ${was.proven ? was.tables.length + ' tables' : today?.status}, C1 ${now.proven ? now.tables.length + ' tables' : a.refusal}`,
      backed: a.ok ? Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0 : !held, resliced: a.ok ? resliced(T, c, a) : !held,
      tables_compared: Math.max(was.tables.length, now.tables.length), cells: a.ok ? a.spans.length : 0 })
  }
  const failed = rows.some((r) => !(r.backed && r.resliced) || (!r.equal && r.class === null))
  return { status: failed ? 1 : 0, set, rows }
}

// ---- the semantic manifest (Programme Control 22 Dec 2026 10:16 and 11:16, R133; Untether-Equivalence, release 148 item 4) ------------------------
// runPinned is runLedger behind the complete manifest every phase 4 harness requires. Per case: the signed SHA-256 of the stored PDF, the SHA-256 of
// its positioned pages (the text the operation is handed here), and a digest of the field, keys, rules and input as dispatched, the document's page
// count and page allowance, and today's answer on the same pages (the baseline). Globally: the C1 build, the baseline sources and the PDF page
// extractor the pages were read with (global.extractor). No pin, an incomplete one, a missing hash or any change is NOT_RUN (status 2).
export const BASELINE = 'server.ts pdfTablesScoped over pdf.ts pdfTables'
export const BASELINE_SOURCES = ['cloudflare/reader-burst/container/server.ts', 'supabase/functions/coverage-sweep/entry-pdf-scope.ts', 'supabase/functions/coverage-sweep/pdf.ts']
export const SPEC = { harness: 'pdf_cell_grid', baselineSources: true, global: ['extractor'], identityNullable: ['course_id'],
  pins: ['content_type', 'field', 'keys', 'rules', 'input', 'doc_pages', 'max_pages', 'expected'] }
function pinnedSet(cases) {
  const set = caseSet(cases)
  if (!set.ok) return set
  const unhashed = evidenceHashProblems(cases)
  return unhashed.length ? { ok: false, reason: 'evidence hash missing, blank or not a SHA-256', unhashed } : set
}
/** The semantic manifest of a complete case set (each case's evidence_sha256 the stored PDF's) under this build, today's reader and the extractor. */
export async function pinManifest(cases, { T, root, extractor } = {}) {
  const set = pinnedSet(cases)
  if (!set.ok) throw Error(`case set ${set.reason}`)
  if (!isHex64(extractor)) throw Error('the PDF page extractor digest is required')
  T = T ?? await loadToday(root)
  return buildManifest(SPEC, { build: { ops: opsBuild(root) }, baseline: { reader: BASELINE, sources: sourcesBuild(BASELINE_SOURCES, root) }, global: { extractor },
    entries: cases.map((c) => caseEntry({ key: String(c.evidence_id), evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, text: canon(c.pages), identity: { course_id: c.course_id ?? null },
      pins: { content_type: 'application/pdf', field: c.field, keys: c.keys, rules: { field: c.field, keys: c.keys }, input: c.header_columns ?? null, doc_pages: c.doc_pages,
        max_pages: Number(c.max_pages ?? c.doc_pages), expected: c.today ?? T.pdfTablesScoped(c.pages).t } })) })
}
/** runLedger behind the whole manifest (`extractor`: the digest of the extractor this run read the pages with); each row also says whether the operation answered and, when it refused (other than an unproven document,
 *  which is compared with today), the refusal (for the phase 4 classes). */
export async function runPinned(cases, { O, T, pinned = null, root, extractor = null } = {}) {
  if (pinned === null || pinned === undefined) return notRun('unpinned run: a complete pinned manifest is required (the pin is null)')
  const set = pinnedSet(cases)
  if (!set.ok) return notRun(`case set ${set.reason}`, { set })
  T = T ?? await loadToday(root)
  if (!isHex64(extractor)) return notRun('the PDF page extractor digest of this run is required')
  const g = gate(SPEC, pinned, await pinManifest(cases, { T, root, extractor }))
  if (!g.ok) return notRun(g.reason, { set, missing: g.missing, differs: g.differs })
  const r = await runLedger(cases, { O: O ?? await loadOps(), T })
  const by = new Map(cases.map((c) => [c.evidence_id, c]))
  return { ok: r.status === 0, status: r.status, set, manifest: pinned.digest, rows: r.rows.map((row) => {
    const refusal = !row.backed && /^[A-Z_]+$/.test(String(row.note ?? '')) ? row.note : null
    return { ...row, evidence_sha256: by.get(row.evidence_id).evidence_sha256, manifest: pinned.digest, dispatched: refusal === null, answer: { ok: refusal === null, refusal } }
  }) }
}

if (import.meta.url === pathToFileURL(process.argv[1] || '').href) {
  const raw = fs.readFileSync(process.argv[2])
  const cases = JSON.parse(raw[0] === 0x1f && raw[1] === 0x8b ? zlib.gunzipSync(raw) : raw)
  const out = await runLedger(cases, { O: await loadOps(), T: await loadToday(), pinned: process.env.C1_PDF_GRID_CASESET || undefined })
  if (out.status === 2) console.error(JSON.stringify(out.set))
  for (const r of out.rows) console.log(JSON.stringify(r))
  process.exit(out.status)
}
