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
//   3. C1_MONTH_KEYS='{…}' C1_DEADLINE_CASESET=<digest> node cloudflare/reader-burst/test/c1/pinned-deadline-compare.mjs cases.json > ledger.jsonl
//
// The case set is checked whole first (every case complete, each evidence and intake pair once; its digest printed, and matched when
// C1_DEADLINE_CASESET is given). Each case is decided by the operation's own dispatched answer: a refusal fails it; a successful answer needs an
// explicit empty unbacked_values and spans that re-slice from the stored text; its projection is compared with today's. Any failed case exits 1.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'

const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
const ws = (s) => String(s).replace(/[ \t\n\r\f\v]+/g, ' ')
const KEY_OF = { term_row_deadline: 'intakes.term_row_layout', central_deadline_join: 'intakes.central_term_layout' }
const NEED = { term_row_deadline: ['evidence_id', 'intake_id', 'text', 'layout', 'formats', 'year', 'terms', 'start', 'today'], central_deadline_join: ['evidence_id', 'text', 'layout', 'formats', 'year', 'today'] }

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, NEED[c?.op] ? NEED[c.op].filter((k) => c[k] === undefined) : ['op']]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const keys = cases.map((c) => `${c.op}|${c.evidence_id}|${c.intake_id ?? ''}|${c.year}`)
  const dup = keys.filter((k, i) => keys.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: sha(canon(cases.map((c) => [c.op, c.evidence_id, c.intake_id ?? null, c.year, sha(c.text)]).sort((a, b) => (canon(a) < canon(b) ? -1 : 1)))) }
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

export async function runLedger(cases, monthKeys, { O, pinned = null } = {}) {
  if (!monthKeys?.['all.month_names'] || !monthKeys?.['all.month_abbreviations']) return { status: 2, rows: [], error: 'NOT_RUN: the registered month keys are required (C1_MONTH_KEYS)' }
  const set = caseSet(cases)
  if (!set.ok) return { status: 2, rows: [], error: `NOT_RUN: case set ${set.reason}`, set }
  if (pinned && pinned !== set.digest) return { status: 2, rows: [], error: 'NOT_RUN: the case set is not the pinned one', set }
  O = O ?? await loadOps()
  const rows = []
  let failures = 0
  for (const c of cases) {
    const rules = { field: 'intakes', keys: { ...monthKeys, [KEY_OF[c.op]]: c.layout, 'intakes.date_formats': c.formats } }
    const input = c.op === 'term_row_deadline' ? { offering: c.intake_id, terms: c.terms, year: c.year, start: c.start } : { year: c.year }
    const a = await O.ops.runOp({ op: c.op, op_version: 1, job_id: 'pinned-comparison', item_id: `${c.evidence_id}:${c.intake_id ?? c.year}`,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: 'text/plain', text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input },
      { build: 'pinned-comparison', maxBytes: 1 << 26, maxPages: 1 })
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
    rows.push({ op: c.op, evidence_id: c.evidence_id, intake_id: c.intake_id ?? null, year: c.year, text_sha256: sha(c.text), case_set: set.digest, today: c.today, c1: mine, equal, backed,
      dispatched: a.ok === true, answer: { ok: a.ok === true, result: a.result ?? null, refusal: a.refusal ?? null, key: a.key ?? null, detail: a.detail ?? null, spans: a.spans ?? [], unbacked_values: a.unbacked_values ?? null, request: a.request } })
  }
  return { status: failures ? 1 : 0, rows, set }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const r = await runLedger(JSON.parse(fs.readFileSync(process.argv[2], 'utf8')), JSON.parse(process.env.C1_MONTH_KEYS ?? 'null'), { pinned: process.env.C1_DEADLINE_CASESET || null })
  if (r.error) console.error(r.error + (r.set ? ' ' + JSON.stringify(r.set) : ''))
  else console.error(JSON.stringify({ case_set: r.set.digest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
