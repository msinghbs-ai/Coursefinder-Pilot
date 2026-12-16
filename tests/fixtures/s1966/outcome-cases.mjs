// CF-247 s1966: what each field of a job must come to, from what was asked for (S3-Build-DataOps #3078, Programme Control #3045, S3-Release-QA #3036 and #3079, S3-Build-DataOps #3106, #3141 and #3215). Real reader output of SYNTHETIC
// pages. buildSql() writes typed-outcomes-test.sql, which runs against the platform's own functions inside one rolled-back transaction; the spec fails when the two differ.
import { createHash } from 'node:crypto'
import * as od from '../../../supabase/functions/coverage-sweep/ondemand.ts'
import * as tc from '../../../supabase/functions/coverage-sweep/typed-candidates.ts'
const M = { page_view: { marker: 'International' }, fee: { period: 'annual' }, patterns: { fee: '(?:Tuition|Total) fee {year}: A[$]([0-9,]+)', intakes: [{ kind: 'dated', re: '(?<day>\\d{1,2})\\s+(?<month>[A-Z][a-z]+)\\s+(?<year>{year})' }] } }
const R = { audience_patterns: ['international=international students', 'domestic=domestic students'], fee_role_patterns: ['tuition=tuition fee', 'total=total fee'], date_role_patterns: ['commencement=classes start', 'event=open day'], currency_patterns: ['AUD=A[$]'], first_year_patterns: ['first_year=first[- ]year|1st[- ]year|year (?:1|one)'], period_patterns: ['annual=per year'], note_patterns: ['note=superseded|withdrawn|no longer (?:valid|current|apply)|correction|example only|not (?:yet )?(?:current|valid|final|confirmed)|(?:above|below|preceding|previous|following) (?:fees?|dates?|amounts?|values?|figures?|prices?|course)|(?:fees?|dates?|amounts?|values?|figures?|prices?) (?:above|below)'] }
const url = 'https://uni.invalid/courses/x', sha = (h) => createHash('sha256').update(h).digest('hex'), pg = (b) => `<html><body><h1>Synthetic Course</h1><h2>International students</h2>${b}</body></html>`
const read = (h) => { const t = od.prepareText(h), f = od.readFields(t, M, 2027, url, h); return { ok: true, fee: f.fee ?? null, fee_status: f.fee_status, fee_period: f.fee_period ?? null, intakes: f.intakes, intake_status: f.intake_status, typed_candidates: tc.typedCandidates(f, M, { provider_id: 'p1', evidence_id: 'e1', source_sha256: sha(h), url, evidence_role: 'course_page', mapping_id: 'm1', mapping_version: 1, mapping_digest: 'd1', reader_build: 'b1', target_year: 2027 }, R, { text: t, raw: h }) } }
const live = (h, o = {}) => ({ provider_id: 'p1', course_id: 'c1', bound_course_id: 'c1', evidence_id: 'e1', evidence_role: 'course_page', sha256: sha(h), url, variant: null, mapping_id: 'm1', mapping_version: 1, mapping_digest: 'd1', reader_build: 'b1', target_year: 2027, audience: 'international', currency: 'AUD', fee_basis: 'annual', evidence_roles: ['course_page', 'fee_schedule'], fee_bases: ['annual', 'year'], campuses: ['North'], unstated_campus: 'allow', stops: [], ...o })
const FEE = '<p>Tuition fee 2027: A$42,000 per year</p>', START = '<p>Classes start 1 March 2027</p>', EVENT = '<p>Open day 21 January 2027</p>', TOTAL = '<p>Total fee 2027: A$126,000</p>'
const ok = (b, o = {}, l = {}) => ({ results: [{ job_id: 'j1', evidence_id: 'e1', status: 'ok', output: { ...read(pg(b)), ...o } }], live: [live(pg(b), l)] }), both = ok(FEE + START)
const campus = (raw, names, l = {}) => { const o = read(pg(FEE + START)); return ok(FEE + START, { intakes: o.intakes.map((x) => ({ ...x, campus: raw })), typed_candidates: o.typed_candidates.map((x) => x.field === 'intakes' ? { ...x, value: { ...x.value, campus_scope: 'printed', campuses: names } } : x) }, l) }
// [name, {results, live}, fees outcome, intakes outcome, a reason that must be among them]
export const CASES = [
  ['both proved', both, 'admit', 'admit', null],
  ['no callback at all', { results: [], live: both.live }, 'not_read', 'not_read', 'no_callback'],
  ['a failed callback', { results: [{ job_id: 'j1', evidence_id: 'e1', status: 'failed', error: 'TIMEOUT', output: null }], live: both.live }, 'not_read', 'not_read', 'callback_failed'],
  ['a callback with no status', { results: [{ job_id: 'j1', evidence_id: 'e1', output: both.results[0].output }], live: both.live }, 'not_read', 'not_read', 'callback_without_status'],
  ['two results for one item', { results: [both.results[0], both.results[0]], live: both.live }, 'not_read', 'not_read', 'several_results'],
  ['live values for another course only', { results: both.results, live: [{ ...both.live[0], course_id: 'c2', bound_course_id: 'c2' }] }, 'held', 'held', 'live_absent'],
  ['two sets of live values', { results: both.results, live: [both.live[0], both.live[0]] }, 'held', 'held', 'live_ambiguous'],
  ['a result of another job', { results: [{ ...both.results[0], job_id: 'j0' }], live: both.live }, 'not_read', 'not_read', 'no_callback'],
  ['a result that names no job', { results: [{ ...both.results[0], job_id: undefined }], live: both.live }, 'not_read', 'not_read', 'no_callback'],
  ['live values of a captured page state nobody asked for', { results: both.results, live: [{ ...both.live[0], variant: 'tab:domestic' }] }, 'held', 'held', 'live_absent'],
  ...[null, 1, 'x', {}, { field: 'english', ordinal: 1 }, { field: 'fees' }].map((m) => [`no value and a list with a damaged member ${JSON.stringify(m)}`, ok('<p>Welcome</p>', { typed_candidates: [m] }), m?.field === 'fees' ? 'held' : 'not_read', 'not_read', 'typed_record_damaged']),
  ['a damaged member never stops a good value, and is said', ok(FEE + START, { typed_candidates: [...read(pg(FEE + START)).typed_candidates, null] }), 'admit', 'admit', 'typed_record_damaged'],
  ['the reading names another campus than the record', campus('South', ['North']), 'admit', 'held', 'campus_not_proved'],
  ['the reading names the same campus', campus(' north ', ['North']), 'admit', 'admit', null],
  ['the same campus in a spelling the live values name', campus('North Campus', ['North'], { campus_names: { 'north campus': 'North' } }), 'admit', 'admit', null],
  ...['North Campus', 'Northwest', 'Northbridge', 'South (not North)'].map((w) => [`a campus whose words only contain the name: ${w}`, campus(w, ['North']), 'admit', 'held', 'campus_not_proved']),
  ...[[], 'North', null].map((w) => [`a damaged list of campus spellings ${JSON.stringify(w)}`, campus('North Campus', ['North'], { campus_names: w }), 'admit', 'held', 'campus_not_proved']),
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
  ['no value and no typed list: not proved absent', ok('<p>Welcome</p>', { typed_candidates: undefined }), 'not_read', 'not_read', 'typed_result_absent'],
  ['no value and a damaged typed list', ok('<p>Welcome</p>', { typed_candidates: {} }), 'not_read', 'not_read', 'typed_result_absent'],
  ['a record with no value in the reading', ok(START, { typed_candidates: [...read(pg(START)).typed_candidates, { v: 'typed-candidate-v1', field: 'fees', ordinal: 1, disposition: 'candidate', holds: [], proof: { direct: true } }] }), 'held', 'admit', 'record_without_value'],
  ['a good start beside a refused one: both are shown', ok(FEE + START, { typed_candidates: [...read(pg(FEE + START)).typed_candidates, { v: 'typed-candidate-v1', field: 'intakes', ordinal: 2, holds: ['not_a_calendar_date'] }] }), 'admit', 'admit', 'not_a_calendar_date'],
  ['a damaged campus list holds that start only', ok(FEE + START, { typed_candidates: read(pg(FEE + START)).typed_candidates.map((x) => x.field === 'intakes' ? { ...x, value: { ...x.value, campus_scope: 'printed', campuses: 'North' } } : x) }), 'admit', 'held', 'campus_not_proved'],
  ['damaged live campuses', ok(FEE + START, { typed_candidates: read(pg(FEE + START)).typed_candidates.map((x) => x.field === 'intakes' ? { ...x, value: { ...x.value, campus_scope: 'printed', campuses: ['North'] } } : x) }, { campuses: 'North' }), 'admit', 'held', 'campus_not_proved'],
  ...[['evidence bound to no course', { bound_course_id: null }, 'course_not_bound'], ['another page', { url: url + 'y' }, 'pin_address'], ['another evidence role', { evidence_role: 'fee_schedule' }, 'pin_evidence_role'], ['an evidence role the platform does not accept', { evidence_roles: ['fee_schedule'] }, 'evidence_role_not_accepted'], ['no list of accepted roles', { evidence_roles: null }, 'evidence_role_not_accepted'], ['a domestic offer', { audience: 'domestic' }, 'pin_audience'],
    ['a changed page', { sha256: 'f'.repeat(64) }, 'pin_source_hash'], ['a changed mapping', { mapping_digest: 'd2' }, 'pin_mapping_digest'], ['a new reader build', { reader_build: 'b2' }, 'pin_reader_build'], ['paused', { stops: ['paused'] }, 'live_paused'], ['locked', { stops: ['locked'] }, 'live_locked']].map(([n, l, why]) => [n, ok(FEE + START, {}, l), 'held', 'held', why]),
  ['another fee basis: the intake goes on', ok(FEE + START, {}, { fee_basis: 'total' }), 'held', 'admit', 'basis_differs'], ['a fee basis the platform does not accept', ok(FEE + START, {}, { fee_bases: ['total'] }), 'held', 'admit', 'fee_basis_not_accepted'], ['another currency: the intake goes on', ok(FEE + START, {}, { currency: 'NZD' }), 'held', 'admit', 'currency_differs'],
]
const INTENT = [{ job_id: 'j1', evidence_id: 'e1', provider_id: 'p1', course_id: 'c1', target_year: 2027, fields: ['fees', 'intakes'] }], q = (x) => `'${JSON.stringify(x).replace(/'/g, "''")}'`
// two teaching periods that start on one day
const twins = [{ ...both.results[0], output: (() => { const o = structuredClone(both.results[0].output), x = o.intakes[0], t = o.typed_candidates.find((k) => k.field === 'intakes'); o.intakes = [{ ...x, period: 'Term 1' }, { ...x, period: 'Term 2' }]; o.typed_candidates = [1, 2].map((n) => ({ ...t, ordinal: n, value: { ...t.value, period: `Term ${n}` } })); return o })() }]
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
-- one page, three courses asked for: only the course the evidence is bound to may go on; another year and another provider are never answered with these values
select t.provider_id, t.course_id, t.target_year, t.field, t.outcome, t.reasons, case when t.course_id = 'c1' and t.target_year = '2027' and t.provider_id = 'p1' then t.outcome = 'admit' else t.outcome = 'held' and t.go = '[]'::jsonb end as ok
  from security.typed_job_outcomes_v1(${q([['p1', 'c1', 2027], ['p1', 'c2', 2027], ['p1', 'c1', 2028], ['p2', 'c1', 2027]].map(([p, c, y]) => ({ job_id: 'j1', evidence_id: 'e1', provider_id: p, course_id: c, target_year: y, fields: ['fees'] })))}::jsonb, ${q(both.results)}::jsonb, ${q([both.live[0], { ...both.live[0], course_id: 'c2' }])}::jsonb) t;
-- what goes on carries its place and everything a writer may write
select t.go as go, t.go->0->>'ordinal' = '1' and t.go->0->'write_only'->>'course_id' = 'c1' and t.go->0->'write_only'->>'date' = '2027-03-01' and t.go->1->>'ordinal' = '2' and t.go->1->'write_only'->>'period' = 'Term 2' as ok
  from security.typed_job_outcomes_v1(${q([{ ...INTENT[0], fields: ['intakes'] }])}::jsonb, ${q(twins)}::jsonb, ${q(both.live)}::jsonb) t;
-- an item that names no fields, or is no item, is one recorded gap; two page states of one page are two targets
select t.variant, t.field, t.outcome, t.reasons, t.outcome = 'not_read' and t.go = '[]'::jsonb as ok
  from security.typed_job_outcomes_v1(${q([undefined, null, {}, [], 'fees'].map((fields, n) => ({ ...INTENT[0], variant: `v${n}`, fields })).concat([null]))}::jsonb, ${q(both.results)}::jsonb, ${q(both.live)}::jsonb) t;
select count(*) as rows, count(*) = 6 as ok from security.typed_job_outcomes_v1(${q([undefined, null, {}, [], 'fees'].map((fields, n) => ({ ...INTENT[0], variant: `v${n}`, fields })).concat([null]))}::jsonb, '[]', '[]') t;
-- what was asked for is not a list: one recorded gap, never nothing
${[{}, 'x', null].map((x) => `select count(*) as rows, count(*) = 1 and bool_and(t.outcome = 'not_read' and t.reasons = array['target_not_named']) as ok from security.typed_job_outcomes_v1(${x === null ? 'null' : q(x)}::jsonb, ${q(both.results)}::jsonb, ${q(both.live)}::jsonb) t;`).join('\n')}
select t.variant, t.outcome, t.outcome = case when t.variant is null then 'admit' else 'held' end as ok
  from security.typed_job_outcomes_v1(${q([{ ...INTENT[0], fields: ['fees'] }, { ...INTENT[0], variant: 'tab:a', fields: ['fees'] }])}::jsonb, ${q(both.results)}::jsonb, ${q([both.live[0], { ...both.live[0], variant: 'tab:a' }])}::jsonb) t;
rollback;
`
