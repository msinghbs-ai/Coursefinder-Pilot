// Untether-Core C1 term-date join: the rolled-back comparison on pinned stored evidence (PC 06:16, QA-1 06:07 and 11:14). Run by S1-Build.
// Today's reader is the pure IMMUTABLE database function, and the course pages' stored text is held in the database (reader_job_results,
// page_text_v1), so the comparison needs no storage: one read-only SELECT gives every input and today's answer, and this script runs the container
// operation on the same inputs. Nothing is written, captured or spent.
//
//   1. For each university with an active intakes.course_section_layout and its latest D74 job (p_job), read-only, saved to a local file kept out
//      of the repository (it names courses):
//        select json_agg(json_build_object('evidence_id', p.evidence_id, 'evidence_sha256', p.evidence_sha256, 'intake_id', i.id,
//          'text', p.printed, 'layout', security.reader_rule_v1(:provider, 'intakes', 'course_section_layout', '[]'::jsonb),
//          'formats', security.reader_rule_v1(:provider, 'intakes', 'date_formats', null), 'code', c.course_code,
//          'terms', array[i.intake_label], 'start', i.start_date,
//          'today', security.course_section_term_proof_v1(p.printed, security.reader_layout_v1(security.reader_rule_v1(:provider, 'intakes',
//            'course_section_layout', '[]'::jsonb)) || jsonb_build_object('date_formats', security.reader_rule_v1(:provider, 'intakes', 'date_formats', null)),
//            c.course_code, array[i.intake_label], i.start_date)))
//          from security.d74_course_pages_v1(:provider, :job) p join catalogue.courses c on c.id = p.course_id
//          join catalogue.course_intakes i on i.course_id = p.course_id and i.status = 'active' and i.start_date is not null
//         where p.printed is not null;
//      (The D74 join splits a combined intake label by label_split and maps it by period_aliases first; take the same parts here when configured.)
//   2. Pin the case set (Programme Control 22 Dec 2026 10:16 and 11:16, R133): the manifest names, per case, the signed evidence SHA-256 and the stored
//      text's, the offering and course code, the normalised terms and start, a digest of the layout, formats, code, terms, start, content type, the
//      rules as dispatched (month keys included) and the input, and today's answer; globally the C1 build, the baseline function and the month keys:
//        C1_MONTH_KEYS='{…}' node cloudflare/reader-burst/test/c1/pinned-term-compare.mjs --pin cases.json > manifest.json
//   3. C1_MONTH_KEYS='{…}' C1_TERM_MANIFEST=manifest.json C1_TERM_CASESET=<its digest> node cloudflare/reader-burst/test/c1/pinned-term-compare.mjs cases.json > ledger.jsonl
//      No manifest (a null pin), an incomplete one, a missing or blank evidence hash, or a fixture that differs from the manifest in any pinned field
//      is NOT_RUN (exit 2, ok false, the reason and the differing fields named) before anything is compared.
//
// QA-1 11:14: the case set is checked whole before anything is compared (every case complete, no duplicate evidence and intake pair; its digest is
// printed, and when C1_TERM_CASESET is given it must match). Each case is then decided by the operation's own dispatched answer, never by a helper:
// an unsuccessful dispatch (a refusal) fails the case; a successful answer must carry an explicit empty unbacked_values, and its spans are re-sliced
// from the stored text here; its hold, or the proof projected from the re-sliced spans, is compared with today's answer. Any failed case exits 1.
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { sha, canon, pinOf, normTerms, normStart, evidenceHashProblems, fixtureDigest, caseEntry, buildManifest, opsBuild, gate, notRun, cliPin } from './pinned-manifest.mjs'

const NEED = ['evidence_id', 'evidence_sha256', 'intake_id', 'text', 'layout', 'formats', 'code', 'terms', 'start', 'today']
export const BASELINE = 'security.course_section_term_proof_v1'
/** What the manifest pins for this operation (pinned-manifest.mjs checkManifest). */
export const SPEC = { harness: 'term_date_join', global: ['month_keys'], identity: ['offering', 'course_code', 'terms', 'start'],
  pins: ['content_type', 'layout', 'formats', 'code', 'terms', 'start', 'month_keys', 'rules', 'input', 'expected'] }
const CONTENT_TYPE = 'text/plain'
const monthKeysMissing = (k) => !k?.['all.month_names'] || !k?.['all.month_abbreviations']

/** The request a case is dispatched with: the rules (month keys, layout, formats) and the input, exactly as runOp gets them. */
function request(c, monthKeys) {
  const rules = { field: 'intakes', keys: { ...monthKeys, 'intakes.course_section_layout': c.layout, 'intakes.date_formats': c.formats } }
  return { rules, input: { offering: c.intake_id, code: c.code, terms: c.terms, start: c.start } }
}

/** The whole case set, checked before any comparison: every case complete with its signed evidence hash, and each (evidence, intake) pair once. */
export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const incomplete = cases.map((c, i) => [i, NEED.filter((k) => c?.[k] === undefined)]).filter(([, m]) => m.length)
  if (incomplete.length) return { ok: false, reason: 'incomplete', incomplete }
  const unhashed = evidenceHashProblems(cases)
  if (unhashed.length) return { ok: false, reason: 'evidence hash missing, blank or not a SHA-256', unhashed }
  const keys = cases.map((c) => `${c.evidence_id}|${c.intake_id}`)
  const duplicated = keys.filter((k, i) => keys.indexOf(k) !== i)
  if (duplicated.length) return { ok: false, reason: 'duplicated', duplicated }
  return { ok: true, digest: fixtureDigest(cases), count: cases.length }
}

/** The semantic manifest of a complete case set under these month keys and this build (throws on an incomplete set). */
export async function pinManifest(cases, monthKeys, { root } = {}) {
  if (monthKeysMissing(monthKeys)) throw Error('the registered month keys are required (C1_MONTH_KEYS)')
  const set = caseSet(cases)
  if (!set.ok) throw Error(`case set ${set.reason}`)
  return buildManifest(SPEC, { build: { ops: opsBuild(root) }, baseline: { reader: BASELINE }, global: { month_keys: pinOf(monthKeys) },
    entries: cases.map((c) => { const { rules, input } = request(c, monthKeys)
      return caseEntry({ key: `${c.evidence_id}|${c.intake_id}`, evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, text: c.text,
        identity: { offering: c.intake_id, course_code: c.code, terms: normTerms(c.terms), start: normStart(c.start) },
        pins: { content_type: CONTENT_TYPE, layout: c.layout, formats: c.formats, code: c.code, terms: normTerms(c.terms), start: normStart(c.start),
          month_keys: monthKeys, rules, input, expected: c.today } }) }) })
}

/** The operation's answer in the database function's shape, from its spans re-sliced from the stored text (never from the helper). */
function projected(a, lines) {
  const r = a.result ?? {}
  if (r.hold != null) return { hold: r.hold }
  const span = (id) => (a.spans ?? []).find((s) => s.id === id)
  const section = span('section'), code = span(r.code_span ?? 'code')
  return { hold: null, proof: { section: section ? lines[section.row] : null, code: code ? lines[code.row] : null,
    rows: (r.rows ?? []).map((x) => { const s = span(x.span); return { term: x.term, line: s ? s.row + 1 : null, quote: s ? lines[s.row] : null, ...(x.month_only ? { month_only: true } : {}) } }) } }
}

/** Run the cases: one ledger row each; status 0 only when every case's dispatched answer succeeded, is backed and equals today's.
 *  `pinned` is the whole manifest (pinManifest); a null pin, an incomplete manifest or a fixture that differs from it is NOT_RUN (status 2). */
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
    const a = await O.ops.runOp({ op: 'term_date_join', op_version: 1, job_id: 'pinned-comparison', item_id: `${c.evidence_id}:${c.intake_id}`,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: CONTENT_TYPE, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)),
      input }, { build, maxBytes: 1 << 26, maxPages: 1 })
    const lines = String(c.text).split(/\r?\n/).map((x) => x.replace(/^ +| +$/g, ''))
    let equal = false, backed = false, mine = null
    if (a.ok === true) {
      // explicit empty unbacked_values, and every span re-sliced from the stored text to the same words
      const resliced = (a.spans ?? []).every((s) => Number.isInteger(s.row) && s.row >= 0 && lines[s.row] === s.text)
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0 && resliced
      mine = projected(a, lines)
      equal = canon(mine) === canon(c.today)
    }
    if (!equal || !backed) failures++
    rows.push({ op: 'term_date_join', evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, intake_id: c.intake_id, text_sha256: sha(c.text),
      case_set: set.digest, manifest: pinned.digest, today: c.today, c1: mine, equal, backed, dispatched: a.ok === true,
      answer: { ok: a.ok === true, result: a.result ?? null, refusal: a.refusal ?? null, key: a.key ?? null, spans: a.spans ?? [], unbacked_values: a.unbacked_values ?? null, request: a.request } })
  }
  return { ok: failures === 0, status: failures ? 1 : 0, rows, set, manifest: pinned.digest }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const pinOnly = process.argv[2] === '--pin'
  const cases = JSON.parse(fs.readFileSync(process.argv[pinOnly ? 3 : 2], 'utf8')), keys = JSON.parse(process.env.C1_MONTH_KEYS ?? 'null')
  if (pinOnly) { console.log(JSON.stringify(await pinManifest(cases, keys), null, 1)); process.exit(0) }
  const p = cliPin('TERM')
  const r = p.error ? { status: 2, rows: [], error: p.error } : await runLedger(cases, keys, { pinned: p.pinned })
  if (r.error) console.error(r.error + ' ' + JSON.stringify({ set: r.set, missing: r.missing, differs: r.differs }))
  else console.error(JSON.stringify({ case_set: r.set.digest, manifest: r.manifest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
