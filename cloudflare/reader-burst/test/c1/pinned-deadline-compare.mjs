// Untether-Core C1 deadline operations: the rolled-back comparison on pinned stored evidence (UI-10 order 2; PC 06:16; QA-1 11:14). Run by S1-Build.
// Today's readers are pure IMMUTABLE database functions and the pages' stored text is in the database (reader_job_results, page_text_v1), so one
// read-only SELECT gives every input and today's answer; this script runs the container operations on the same inputs. Nothing is written, captured
// or spent.
//
//   1. Term rows, for each university with an active intakes.term_row_layout and its latest D74 job, read-only, saved to a local file kept out of the
//      repository (it names courses):
//        select json_agg(json_build_object('op', 'term_row_deadline', 'evidence_id', p.evidence_id, 'intake_id', i.id, 'text', p.printed,
//          'layout', security.reader_rule_v1(:provider, 'intakes', 'term_row_layout', '[]'::jsonb),
//          'formats', security.reader_rule_v1(:provider, 'intakes', 'date_formats', null), 'year', i.intake_year, 'terms', :parts, 'start', i.start_date,
//          'today', security.term_rows_select_v1(security.term_rows_read_v1(p.printed, <layout>, i.intake_year), <layout>, :parts, i.start_date)))
//          from security.d74_course_pages_v1(:provider, :job) p join catalogue.course_intakes i on i.course_id = p.course_id and i.status = 'active'
//         where p.printed is not null;
//      where <layout> is security.term_row_layout_v1(rule) || jsonb_build_object('date_formats', formats, 'source', rule) and :parts the intake label split
//      by label_split and mapped by intakes.period_aliases, as d74_deadline_term_row_proofs_v1 takes them.
//   2. The central page, for the university with an active intakes.central_term_layout: the page d74_deadline_central_proofs_v1 picks (its configured
//      addresses, own host, latest capture), with 'op' 'central_deadline_join', 'layout' its central_term_layout rule, 'formats', 'year' and
//      'today' = (select coalesce(jsonb_agg(to_jsonb(c)), '[]') from security.central_term_dates_v1(text, security.reader_layout_v1(rule)
//      || jsonb_build_object('date_formats', formats), year) c).
//   3. Pin the case set (Programme Control 22 Dec 2026 10:16 and 11:16, R133): per case the signed evidence SHA-256 and the stored text's, the operation,
//      offering and year, the normalised terms and start, a digest of the layout, formats, year, terms, start, content type, the rules as dispatched
//      (month keys included) and the input, and today's answer; globally the C1 build, the baseline functions and the month keys:
//        C1_MONTH_KEYS='{…}' node cloudflare/reader-burst/test/c1/pinned-deadline-compare.mjs --pin cases.json > manifest.json
//   4. C1_MONTH_KEYS='{…}' C1_DEADLINE_MANIFEST=manifest.json C1_DEADLINE_CASESET=<its digest> node cloudflare/reader-burst/test/c1/pinned-deadline-compare.mjs cases.json > ledger.jsonl
//      No manifest (a null pin), an incomplete one, a missing or blank evidence hash, or a fixture that differs from the manifest in any pinned field
//      is NOT_RUN (exit 2, ok false, the reason and the differing fields named) before anything is compared.
//
// The case set is checked whole first (every case complete with its signed evidence hash, each evidence and intake pair once, and exactly the
// pinned manifest). Each case is decided by the operation's own dispatched answer: a refusal fails it; a successful answer needs an
// explicit empty unbacked_values and spans that re-slice from the stored text; its projection is compared with today's. Any failed case exits 1.
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { sha, canon, pinOf, normTerms, normStart, evidenceHashProblems, fixtureDigest, caseEntry, buildManifest, opsBuild, gate, notRun, cliPin } from './pinned-manifest.mjs'

const ws = (s) => String(s).replace(/[ \t\n\r\f\v]+/g, ' ')
const KEY_OF = { term_row_deadline: 'intakes.term_row_layout', central_deadline_join: 'intakes.central_term_layout' }
const NEED = { term_row_deadline: ['evidence_id', 'evidence_sha256', 'intake_id', 'text', 'layout', 'formats', 'year', 'terms', 'start', 'today'],
  central_deadline_join: ['evidence_id', 'evidence_sha256', 'text', 'layout', 'formats', 'year', 'today'] }
export const BASELINE = 'security.term_rows_read_v1 and term_rows_select_v1 (term rows); security.central_term_dates_v1 (central page)'
/** What the manifest pins for these operations (pinned-manifest.mjs checkManifest). A central case reads no offering, terms or start: pinned null. */
export const SPEC = { harness: 'deadline', global: ['month_keys'], identity: ['op', 'year'], identityNullable: ['offering', 'terms', 'start'],
  pins: ['op', 'content_type', 'layout', 'formats', 'year', 'terms', 'start', 'month_keys', 'rules', 'input', 'expected'] }
const CONTENT_TYPE = 'text/plain'
const monthKeysMissing = (k) => !k?.['all.month_names'] || !k?.['all.month_abbreviations']
const keyOf = (c) => `${c.op}|${c.evidence_id}|${c.intake_id ?? ''}|${c.year}`

/** The request a case is dispatched with, exactly as runOp gets it. */
function request(c, monthKeys) {
  const rules = { field: 'intakes', keys: { ...monthKeys, [KEY_OF[c.op]]: c.layout, 'intakes.date_formats': c.formats } }
  const input = c.op === 'term_row_deadline' ? { offering: c.intake_id, terms: c.terms, year: c.year, start: c.start } : { year: c.year }
  return { rules, input }
}

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, NEED[c?.op] ? NEED[c.op].filter((k) => c[k] === undefined) : ['op']]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const unhashed = evidenceHashProblems(cases)
  if (unhashed.length) return { ok: false, reason: 'evidence hash missing, blank or not a SHA-256', unhashed }
  const keys = cases.map(keyOf)
  const dup = keys.filter((k, i) => keys.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: fixtureDigest(cases) }
}

/** The semantic manifest of a complete case set under these month keys and this build (throws on an incomplete set). */
export async function pinManifest(cases, monthKeys, { root } = {}) {
  if (monthKeysMissing(monthKeys)) throw Error('the registered month keys are required (C1_MONTH_KEYS)')
  const set = caseSet(cases)
  if (!set.ok) throw Error(`case set ${set.reason}`)
  return buildManifest(SPEC, { build: { ops: opsBuild(root) }, baseline: { reader: BASELINE }, global: { month_keys: pinOf(monthKeys) },
    entries: cases.map((c) => {
      const { rules, input } = request(c, monthKeys), row = c.op === 'term_row_deadline'
      const terms = row ? normTerms(c.terms) : null, start = row ? normStart(c.start) : null
      return caseEntry({ key: keyOf(c), evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, text: c.text,
        identity: { op: c.op, offering: row ? c.intake_id : null, year: c.year, terms, start },
        pins: { op: c.op, content_type: CONTENT_TYPE, layout: c.layout, formats: c.formats, year: c.year, terms, start, month_keys: monthKeys, rules, input, expected: c.today } }) }) })
}

/** The dispatched answer in the database function's shape, from its spans re-sliced from the stored text. */
function project(op, a, lines) {
  const r = a.result ?? {}
  if (op === 'central_deadline_join') return (r.dated ?? []).map(({ spans, ...d }) => d)
  if (r.hold !== null) return { hold: r.hold, ...(r.quote ? { quote: r.quote } : {}) }
  const span = (id) => (a.spans ?? []).find((s) => s.id === id)
  return { hold: null, deadline: r.deadline, start_source: r.start_source,
    rows: (r.rows ?? []).map(({ span: id, ...v }) => { const s = span(id); return { ...v, line: s ? s.row + 1 : null, quote: s ? ws(lines[s.row]) : null } }) }
}

/** `pinned` is the whole manifest (pinManifest); a null pin, an incomplete manifest or a fixture that differs from it is NOT_RUN (status 2). */
export async function runLedger(cases, monthKeys, { O, pinned = null, root } = {}) {
  if (monthKeysMissing(monthKeys)) return notRun('the registered month keys are required (C1_MONTH_KEYS)')
  if (pinned === null || pinned === undefined) return notRun('unpinned run: a complete pinned manifest is required (the pin is null)')
  const set = caseSet(cases)
  if (!set.ok) return notRun(`case set ${set.reason}`, { set })
  const g = gate(SPEC, pinned, await pinManifest(cases, monthKeys, { root }))
  if (!g.ok) return notRun(g.reason, { set, missing: g.missing, differs: g.differs })
  O = O ?? await loadOps()
  const build = `pinned-comparison@${pinned.build.ops}`
  const rows = []
  let failures = 0
  for (const c of cases) {
    const { rules, input } = request(c, monthKeys)
    const a = await O.ops.runOp({ op: c.op, op_version: 1, job_id: 'pinned-comparison', item_id: `${c.evidence_id}:${c.intake_id ?? c.year}`,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: CONTENT_TYPE, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input },
      { build, maxBytes: 1 << 26, maxPages: 1 })
    const lines = String(c.text).split(/\r?\n/).map((x) => x.replace(/^ +| +$/g, ''))
    let equal = false, backed = false, mine = null
    if (a.ok === true) {
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0 && (a.spans ?? []).every((s) => Number.isInteger(s.row) && s.row >= 0 && lines[s.row] === s.text)
      mine = project(c.op, a, lines)
      // the dispatcher's own pre-check names an unsupported term label; the database's reading of the same case says invalid_scope
      const today = c.op === 'term_row_deadline' && mine.hold === 'term_label_unsupported' && c.today?.hold === 'invalid_scope' ? mine : c.today
      equal = canon(mine) === canon(today)
    }
    if (!equal || !backed) failures++
    rows.push({ op: c.op, evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, intake_id: c.intake_id ?? null, year: c.year, text_sha256: sha(c.text), case_set: set.digest,
      manifest: pinned.digest, today: c.today, c1: mine, equal, backed,
      dispatched: a.ok === true, answer: { ok: a.ok === true, result: a.result ?? null, refusal: a.refusal ?? null, key: a.key ?? null, detail: a.detail ?? null, spans: a.spans ?? [], unbacked_values: a.unbacked_values ?? null, request: a.request } })
  }
  return { ok: failures === 0, status: failures ? 1 : 0, rows, set, manifest: pinned.digest }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const pinOnly = process.argv[2] === '--pin'
  const cases = JSON.parse(fs.readFileSync(process.argv[pinOnly ? 3 : 2], 'utf8')), keys = JSON.parse(process.env.C1_MONTH_KEYS ?? 'null')
  if (pinOnly) { console.log(JSON.stringify(await pinManifest(cases, keys), null, 1)); process.exit(0) }
  const p = cliPin('DEADLINE')
  const r = p.error ? { status: 2, rows: [], error: p.error } : await runLedger(cases, keys, { pinned: p.pinned })
  if (r.error) console.error(r.error + ' ' + JSON.stringify({ set: r.set, missing: r.missing, differs: r.differs }))
  else console.error(JSON.stringify({ case_set: r.set.digest, manifest: r.manifest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
