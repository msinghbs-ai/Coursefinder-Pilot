// Untether-Core C1 term-date join: the rolled-back comparison on pinned stored evidence (PC 06:16, QA-1 06:07). Run by S1-Build.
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
//   2. node cloudflare/reader-burst/test/c1/pinned-term-compare.mjs cases.json > ledger.jsonl
//
// One ledger row per case: evidence and intake ids, the SHA-256 of the text, today's answer and the operation's in the database function's shape
// (equal or not), and the operation's own identity and row spans. The month names come from all.month_names and all.month_abbreviations as
// registered (pass them in C1_MONTH_KEYS as JSON); without them nothing runs. Exits non-zero on any difference or unbacked span.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from './fee-compare.mjs'

const cases = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'))
const monthKeys = JSON.parse(process.env.C1_MONTH_KEYS ?? 'null')
if (!monthKeys?.['all.month_names'] || !monthKeys?.['all.month_abbreviations']) { console.error('NOT_RUN: the registered month keys are required (C1_MONTH_KEYS)'); process.exit(2) }
if (!Array.isArray(cases) || !cases.length) { console.error('NOT_RUN: no cases'); process.exit(2) }
const O = await loadOps()
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
let failures = 0
for (const c of cases) {
  const keys = { ...monthKeys, 'intakes.course_section_layout': c.layout, 'intakes.date_formats': c.formats }
  const mine = O.term.termProof(c.text, { ...O.term.readerLayout(c.layout), date_formats: c.formats }, c.code, c.terms, c.start, O.term.names(keys))
  const rules = { field: 'intakes', keys }
  const a = await O.ops.runOp({ op: 'term_date_join', op_version: 1, job_id: 'pinned-comparison', item_id: `${c.evidence_id}:${c.intake_id}`,
    evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: 'text/plain', text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)),
    input: { offering: c.intake_id, code: c.code, terms: c.terms, start: c.start } }, { build: 'pinned-comparison', maxBytes: 1 << 26, maxPages: 1 })
  const equal = canon(mine) === canon(c.today)
  const backed = !a.ok || (a.unbacked_values ?? []).length === 0
  if (!equal || !backed) failures++
  console.log(JSON.stringify({ op: 'term_date_join', evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, intake_id: c.intake_id, text_sha256: sha(c.text),
    today: c.today, c1: mine, equal, backed, answer: { result: a.result ?? null, refusal: a.refusal ?? null, spans: a.spans ?? [], request: a.request } }))
}
if (failures) process.exit(1)
