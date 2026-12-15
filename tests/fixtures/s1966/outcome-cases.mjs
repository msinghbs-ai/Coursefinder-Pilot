// CF-247 s1966: what each field of a job must come to, from what was asked for (S3-Build-DataOps #3078, Programme Control #3045, S3-Release-QA #3036 and #3079). Real reader output of SYNTHETIC
// pages. buildSql() writes typed-outcomes-test.sql, which runs against the platform's own functions inside one rolled-back transaction; the spec fails when the two differ.
import { createHash } from 'node:crypto'
import * as od from '../../../supabase/functions/coverage-sweep/ondemand.ts'
import * as tc from '../../../supabase/functions/coverage-sweep/typed-candidates.ts'
const M = { page_view: { marker: 'International' }, fee: { period: 'annual' }, patterns: { fee: '(?:Tuition|Total) fee {year}: A[$]([0-9,]+)', intakes: [{ kind: 'dated', re: '(?<day>\\d{1,2})\\s+(?<month>[A-Z][a-z]+)\\s+(?<year>{year})' }] } }
const R = { audience_patterns: ['international=international students', 'domestic=domestic students'], fee_role_patterns: ['tuition=tuition fee', 'total=total fee'], date_role_patterns: ['commencement=classes start', 'event=open day'], currency_patterns: ['AUD=A[$]'], period_patterns: ['annual=per year'] }
const url = 'https://uni.invalid/courses/x', sha = (h) => createHash('sha256').update(h).digest('hex'), pg = (b) => `<html><body><h1>Synthetic Course</h1><h2>International students</h2>${b}</body></html>`
const read = (h) => { const t = od.prepareText(h), f = od.readFields(t, M, 2027, url, h); return { ok: true, fee: f.fee ?? null, fee_status: f.fee_status, fee_period: f.fee_period ?? null, intakes: f.intakes, intake_status: f.intake_status, typed_candidates: tc.typedCandidates(f, M, { provider_id: 'p1', evidence_id: 'e1', source_sha256: sha(h), url, evidence_role: 'course_page', mapping_id: 'm1', mapping_version: 1, mapping_digest: 'd1', reader_build: 'b1', target_year: 2027 }, R, { text: t, raw: h }) } }
const live = (h, o = {}) => ({ provider_id: 'p1', course_id: 'c1', bound_course_id: 'c1', evidence_id: 'e1', evidence_role: 'course_page', sha256: sha(h), url, variant: null, mapping_id: 'm1', mapping_version: 1, mapping_digest: 'd1', reader_build: 'b1', target_year: 2027, audience: 'international', currency: 'AUD', fee_basis: 'annual', campuses: ['North'], unstated_campus: 'allow', stops: [], ...o })
const FEE = '<p>Tuition fee 2027: A$42,000 per year</p>', START = '<p>Classes start 1 March 2027</p>', EVENT = '<p>Open day 21 January 2027</p>', TOTAL = '<p>Total fee 2027: A$126,000</p>'
const ok = (b, o = {}, l = {}) => ({ results: [{ evidence_id: 'e1', status: 'ok', output: { ...read(pg(b)), ...o } }], live: { e1: live(pg(b), l) } }), both = ok(FEE + START)
// [name, {results, live}, fees outcome, intakes outcome, a reason that must be among them]
export const CASES = [
  ['both proved', both, 'admit', 'admit', null],
  ['no callback at all', { results: [], live: both.live }, 'not_read', 'not_read', 'no_callback'],
  ['a failed callback', { results: [{ evidence_id: 'e1', status: 'failed', error: 'TIMEOUT', output: null }], live: both.live }, 'not_read', 'not_read', 'callback_failed'],
  ['a callback with no status', { results: [{ evidence_id: 'e1', output: both.results[0].output }], live: both.live }, 'not_read', 'not_read', 'callback_without_status'],
  ['two results for one item', { results: [both.results[0], both.results[0]], live: both.live }, 'not_read', 'not_read', 'several_results'],
  ['an ok callback with no field status', ok(FEE + START, { fee_status: null, intake_status: null }), 'held', 'held', 'field_not_read'],
  ['an older container: no typed list', ok(FEE + START, { typed_candidates: undefined }), 'held', 'held', 'typed_result_absent'],
  ['a failed envelope with good values', ok(FEE + START, { ok: false }), 'held', 'held', 'result_not_ok'],
  ['fee, no intake', ok(FEE), 'admit', 'no_candidate', 'intake_no_match'],
  ['fee and an event date', ok(FEE + EVENT), 'admit', 'held', 'date_role_not_commencement'],
  ['intake, no fee', ok(START), 'no_candidate', 'admit', 'fee_no_match'],
  ['intake, only a total fee', ok(START + TOTAL), 'held', 'admit', 'fee_role_not_tuition'],
  ['a fee the reader refused', ok(START, { fee_status: 'pattern_year_not_target' }), 'held', 'admit', 'fee_pattern_year_not_target'],
  ['no fee pattern', ok(START, { fee_status: 'no_fee_pattern' }), 'not_read', 'admit', 'fee_no_fee_pattern'],
  ['a sentence that cancels both', ok(FEE + START + '<p>These values were superseded.</p>'), 'held', 'held', 'words_left_over'],
  ...[['another course', { course_id: 'c2' }, 'course_not_bound'], ['evidence bound to no course', { bound_course_id: null }, 'course_not_bound'], ['another page', { url: url + 'y' }, 'pin_address'], ['another page version', { variant: 'tab:domestic' }, 'variant_not_proved'], ['another evidence role', { evidence_role: 'marketing_page' }, 'pin_evidence_role'], ['a domestic offer', { audience: 'domestic' }, 'pin_audience'],
    ['a changed page', { sha256: 'f'.repeat(64) }, 'pin_source_hash'], ['a changed mapping', { mapping_digest: 'd2' }, 'pin_mapping_digest'], ['a new reader build', { reader_build: 'b2' }, 'pin_reader_build'], ['paused', { stops: ['paused'] }, 'live_paused'], ['locked', { stops: ['locked'] }, 'live_locked']].map(([n, l, why]) => [n, ok(FEE + START, {}, l), 'held', 'held', why]),
  ['another fee basis: the intake goes on', ok(FEE + START, {}, { fee_basis: 'total' }), 'held', 'admit', 'basis_differs'], ['another currency: the intake goes on', ok(FEE + START, {}, { currency: 'NZD' }), 'held', 'admit', 'currency_differs'],
]
const INTENT = [{ evidence_id: 'e1', provider_id: 'p1', fields: ['fees', 'intakes'] }], q = (x) => `'${JSON.stringify(x).replace(/'/g, "''")}'`
export const buildSql = () => `-- CF-247 s1966: field outcomes on the platform's own functions, one rolled-back transaction, no table read or written. Written by tests/fixtures/s1966/outcome-cases.mjs; do not edit.
-- Every row must say true.
begin;
with c(n, name, results, live, fees, intakes, why) as (values
${CASES.map(([name, x, f, i, why], n) => `  (${n + 1}, '${name}', ${q(x.results)}::jsonb, ${q(x.live)}::jsonb, '${f}', '${i}', ${why ? `'${why}'` : 'null::text'})`).join(',\n')}
), o as (select c.*, t.* from c cross join lateral security.typed_job_outcomes_v1(${q(INTENT)}::jsonb, c.results, c.live) t)
select n, name, max(outcome) filter (where field = 'fees') fees_outcome, max(outcome) filter (where field = 'intakes') intakes_outcome,
       count(*) = 2 and max(outcome) filter (where field = 'fees') = max(fees) and max(outcome) filter (where field = 'intakes') = max(intakes)
         and (max(why) is null or bool_or(o.reasons::text || o.held::text like '%' || why || '%')) as ok
  from o group by n, name order by n;
rollback;
`
