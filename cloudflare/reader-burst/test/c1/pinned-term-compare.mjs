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
//   2. C1_MONTH_KEYS='{…}' C1_TERM_CASESET=<digest> node cloudflare/reader-burst/test/c1/pinned-term-compare.mjs cases.json > ledger.jsonl
//
// QA-1 11:14: the case set is checked whole before anything is compared (every case complete, no duplicate evidence and intake pair; its digest is
// printed, and when C1_TERM_CASESET is given it must match). Each case is then decided by the operation's own dispatched answer, never by a helper:
// an unsuccessful dispatch (a refusal) fails the case; a successful answer must carry an explicit empty unbacked_values, and its spans are re-sliced
// from the stored text here; its hold, or the proof projected from the re-sliced spans, is compared with today's answer. Any failed case exits 1.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'

const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
const NEED = ['evidence_id', 'intake_id', 'text', 'layout', 'formats', 'code', 'terms', 'start', 'today']

/** The whole case set, checked before any comparison: every case complete and each (evidence, intake) pair once; its digest pins it. */
export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const incomplete = cases.map((c, i) => [i, NEED.filter((k) => c?.[k] === undefined)]).filter(([, m]) => m.length)
  if (incomplete.length) return { ok: false, reason: 'incomplete', incomplete }
  const keys = cases.map((c) => `${c.evidence_id}|${c.intake_id}`)
  const duplicated = keys.filter((k, i) => keys.indexOf(k) !== i)
  if (duplicated.length) return { ok: false, reason: 'duplicated', duplicated }
  return { ok: true, digest: sha(canon(cases.map((c) => [c.evidence_id, c.intake_id, sha(c.text)]).sort((a, b) => canon(a) < canon(b) ? -1 : 1))), count: cases.length }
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

/** Run the cases: one ledger row each; status 0 only when every case's dispatched answer succeeded, is backed and equals today's. */
export async function runLedger(cases, monthKeys, { O, pinned = null } = {}) {
  if (!monthKeys?.['all.month_names'] || !monthKeys?.['all.month_abbreviations']) return { status: 2, rows: [], error: 'NOT_RUN: the registered month keys are required (C1_MONTH_KEYS)' }
  const set = caseSet(cases)
  if (!set.ok) return { status: 2, rows: [], error: `NOT_RUN: case set ${set.reason}`, set }
  if (pinned && pinned !== set.digest) return { status: 2, rows: [], error: 'NOT_RUN: the case set is not the pinned one', set }
  O = O ?? await loadOps()
  const rows = []
  let failures = 0
  for (const c of cases) {
    const keys = { ...monthKeys, 'intakes.course_section_layout': c.layout, 'intakes.date_formats': c.formats }
    const rules = { field: 'intakes', keys }
    const a = await O.ops.runOp({ op: 'term_date_join', op_version: 1, job_id: 'pinned-comparison', item_id: `${c.evidence_id}:${c.intake_id}`,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: 'text/plain', text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)),
      input: { offering: c.intake_id, code: c.code, terms: c.terms, start: c.start } }, { build: 'pinned-comparison', maxBytes: 1 << 26, maxPages: 1 })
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
    rows.push({ op: 'term_date_join', evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256 ?? null, intake_id: c.intake_id, text_sha256: sha(c.text),
      case_set: set.digest, today: c.today, c1: mine, equal, backed, dispatched: a.ok === true,
      answer: { ok: a.ok === true, result: a.result ?? null, refusal: a.refusal ?? null, key: a.key ?? null, spans: a.spans ?? [], unbacked_values: a.unbacked_values ?? null, request: a.request } })
  }
  return { status: failures ? 1 : 0, rows, set }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const r = await runLedger(JSON.parse(fs.readFileSync(process.argv[2], 'utf8')), JSON.parse(process.env.C1_MONTH_KEYS ?? 'null'), { pinned: process.env.C1_TERM_CASESET || null })
  if (r.error) console.error(r.error + (r.set ? ' ' + JSON.stringify(r.set) : ''))
  else console.error(JSON.stringify({ case_set: r.set.digest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
