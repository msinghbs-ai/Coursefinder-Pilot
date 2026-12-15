// Guards: Engine-V74-ReaderAdmissionAlignment (Platform Admin by name, 15 Dec 2026 12:06 AEDT, PC-V74-20261215-01): A1 only the explicitly active mapping configuration is dispatched and written (module digests pinned; drafts and qualified-only versions never); A2 single-module writers check their own module.
// CF-247 s1959. supabase/migrations/20261217170300_cf247_s1959_v74_reader_admission_alignment.sql. Behaviour is shown on the disposable local rebuilds (admin evidence s1959); this spec holds the reviewed shape.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const M = fs.readFileSync('supabase/migrations/20261217170300_cf247_s1959_v74_reader_admission_alignment.sql', 'utf8')

test('guarded forward migration: reviewed bodies, nothing dropped or deleted, no catalogue values', () => {
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: /m)
  for (const md5 of ['fd8e54956558da4bcc371eb651cd0ae3', 'd2a9bfa4af6de3e8de1023036366527b', '3b1406091b1f70d55f89c531fb4cd6f9', 'f3f21fa4262f1667d0298e3d55dc63e4', '82e00cb5d7341a876355032de3e59e83', 'b8c78ad8b4f2893dd9c20cf790bc1a89', '72b5d0ddfe17297d45cfa86f446262bb'])
    expect(M).toContain(md5)
  expect(M).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(M).not.toMatch(/delete\s+from/i)
})

test('A1: the write gate and dispatch accept only the active version or the same module block', () => {
  expect(M).toContain('create or replace function security.d74_job_mapping_active_v1(')
  expect(M).toContain('create or replace function security.mapping_module_digest_v1(')
  expect(M).toContain('-- s1959: active only')
})

test('A2: the five single-module writers pass their module; a named module needs its own pointer (S3-Release-QA 18:35); only a null module uses the all-module rule', () => {
  expect(M).toContain('create or replace function security.d74_job_mapping_qualified_v1(p_provider uuid, p_job uuid, p_module text)')
  expect(M).toContain('when p_module is null then security.d74_job_mapping_qualified_v1(p_provider, p_job)')
  expect(M).toContain('else exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module = p_module)')
  expect(M).not.toContain('else security.d74_job_mapping_qualified_v1(p_provider, p_job)')
  for (const call of ["security.d74_job_mapping_qualified_v1(p_provider,p_job,''fees'')", "security.d74_job_mapping_qualified_v1(p_provider,p_job,''intakes'')",
    "security.d74_job_mapping_qualified_v1(p_provider,p_job,''english'')", "security.d74_job_mapping_qualified_v1(uni.pid, cand.jid, ''intakes'')"])
    expect(M).toContain(call)
  expect(M).toContain("raise exception 's1961: % has the gate call % times, expected once'")
})

test('A3: stale-mapping keys re-prepared from stored pages under the active mapping; paused and write-stopped providers untouched; bounded and isolated; existing dispatcher', () => {
  expect(M).toContain('create or replace function security.admit_reprepare_stale_mapping_v1()')
  expect(M).toContain("security.pipeline_num_v1('admit.reprepare_per_run', 100)")
  expect(M).toContain("security.pipeline_num_v1('admit.reprepare_retry_minutes', 60)")
  expect(M).toContain('and security.engine_pick_ok_v1(i.provider_id)')
  expect(M).toContain('and security.d74_write_stop_v1(i.provider_id, i.field, i.reporting_year) is null')
  expect(M).toContain("public.svc_ondemand_submit_v1(g.provider_id, 'fields_v1', g.ev, null, jsonb_build_object('by_provider'")
  expect(M).toContain("set state = 'held', reason = 'MAPPING_STALE_REPREPARED'")
  expect(M).toContain("'reprepare_refused_at', now()")
  expect(M).toContain("values ('admit-reprepare-stale', 'select security.admit_reprepare_stale_mapping_v1()', md5('select security.admit_reprepare_stale_mapping_v1()'),")
  expect(M).not.toMatch(/cron\.schedule/)
})

test('A3 split active versions (S3-Release-QA #2504): the target is the key\'s own module active version, sent as an explicit mapping; a page already sent under that configuration is held, never replayed', () => {
  expect(M).toContain("from cand c join pipeline.mapping_module_state s on s.provider_id = c.provider_id and s.module = c.module;")
  expect(M).toContain("jsonb_build_object('by_provider', jsonb_build_object(g.provider_id::text, v_map))")
  expect(M).toContain("set state = 'held', reason = 'MAPPING_STALE_SUPERSEDED'")
})

test('D: stranded judged NO_ROW_OFFERED keys return to the fast path when their module gate passes; no active mapping is held; stale keys left to A3; bounded; existing dispatcher', () => {
  expect(M).toContain('create or replace function security.admit_judged_requeue_v1()')
  expect(M).toContain("security.pipeline_num_v1('admit.judged_requeue_per_run', 200)")
  expect(M).toContain("set state = 'ready', reason = 'REQUEUED_JUDGED_LEGACY'")
  expect(M).toContain("set state = 'held', reason = 'NO_ACTIVE_MAPPING'")
  expect(M).toContain("where i.state = 'judged' and i.reason = 'NO_ROW_OFFERED' and (jm.ok or not jm.has_state)")
  expect(M).toContain("values ('admit-judged-requeue', 'select security.admit_judged_requeue_v1()', md5('select security.admit_judged_requeue_v1()'),")
})

test('A3 coverage (S3-Release-QA 17:22): no time window; exact page and hash; fee year; in-flight or done with an ok result; outcome read from manifests after the submit; bounded attempts', () => {
  expect(M).toContain('create or replace function security.admit_reprepare_covered_v1(p_provider uuid, p_module text, p_target integer, p_year integer, p_evidence uuid)')
  expect(M).toContain("where m.route = 'fields_v1' and m.fee_year = p_year")
  expect(M).toContain("jsonb_build_object('evidence_id', p_evidence::text, 'sha256', e.content_hash)")
  expect(M).toContain("(j.state = 'done' and exists (select 1 from pipeline.reader_job_item_results r")
  expect(M).not.toContain('m.created_at >= c.since')
  expect(M).toContain("'reprepare_refusal', coalesce(v_err, 'NOT_DISPATCHED: '")
  expect(M).toContain("set state = 'held', reason = 'REPREPARE_EXHAUSTED'")
  expect(M).toContain("security.pipeline_num_v1('admit.reprepare_max_attempts', 3)")
  const fx = fs.readFileSync('tests/fixtures/s1959/qa-split-active-version-case.sql', 'utf8')
  for (const c of ['chronology', 'FAILED', 'only for 2026', 'already_queued', 'REPREPARE_EXHAUSTED']) expect(fx).toContain(c)
})

test('retired or inactive courses (CRICOS R4): their ready or judged keys are held COURSE_INACTIVE and never requeued or re-prepared', () => {
  expect(M).toContain("set state = 'held', reason = 'COURSE_INACTIVE'")
  expect((M.match(/and not exists \(select 1 from catalogue\.courses c where c\.id = i\.course_id and c\.lifecycle_status <> 'active'\)/g) || []).length).toBe(3)
})

test('S3-Release-QA 18:35: unpinned pages never covered or sent; an in-flight predecessor that fails is reopened; row-lock re-checks; one budget per run', () => {
  expect(M).toContain("join pipeline.evidence_artifacts e on e.id = p_evidence and e.content_hash is not null")
  expect(M).not.toContain("else jsonb_build_object('evidence_id', p_evidence::text) end")
  expect(M).toContain("set state = 'held', reason = 'EVIDENCE_UNPINNED'")
  expect(M).toContain("jsonb_build_object('covered', 'done', 'covered_done_at', now())")
  expect(M).toContain("reason = case when i.state = 'held' then 'REPREPARE_PENDING' else i.reason end")
  expect(M).toContain("-- re-checked on the locked row: a key settled meanwhile, or a course made active again, is left alone")
  expect(M).toContain('v_limit := v_limit - v_inactive;')
  const fx = fs.readFileSync('tests/fixtures/s1959/qa-1835-findings.sql', 'utf8')
  for (const c of ['missing pointer', 'unpinned', 'FAILED', 'one budget per run']) expect(fx).toContain(c)
  const sh = fs.readFileSync('tests/fixtures/s1959/qa-1835-concurrent-settlement.sh', 'utf8')
  expect(sh).toContain('WRITTEN_BY_WRITER')
})

test('E: presence wake and NO_WRITER_ROW recheck are bounded and durable (columns, once per input revision); containment settings still stop them', () => {
  for (const c of ['presence_checked_at timestamptz', 'presence_input_rev text', 'presence_offers integer not null default 0', 'row_recheck_count integer not null default 0'])
    expect(M).toContain(`add column if not exists ${c}`)
  expect(M).toContain("if v is distinct from '044e70a1295bdc8ecabdfb80b250b350' then raise exception 's1959 E: security.admit_ready_tick_v1 is not the reviewed body (%)'")
  expect(M).toContain("limit security.pipeline_num_v1('admit.presence_check_per_run', 200)::integer")
  expect(M).toContain("(e.rev is distinct from e.presence_input_rev) and security.admit_key_missing_v1")
  expect(M).toContain("and security.pipeline_num_v1('admit.presence_wake_per_run', 50)::integer > 0")
  expect(M).toContain("i.row_recheck_count < security.pipeline_num_v1('admit.row_recheck_max', 1)::integer")
  expect(M).toContain("raise exception 's1959 E read-back: the tick does not carry the durable presence and recheck steps'")
  const fx = fs.readFileSync('tests/fixtures/s1959/e-presence-recheck-acceptance.sql', 'utf8')
  for (const c of ['condition 2', 'condition 1 and 3', 'condition 7']) expect(fx).toContain(c)
})

test('F SQL twin: a fee or intake quote printing another year never borrows the target year (same rule as the reader)', () => {
  expect(M).toContain("create or replace function security.d74_quote_other_year_only_v1(p_quote text, p_year integer)")
  expect(M).toContain("('security.d74_fee_proofs_v2', '8f0c4a56a5626152eef5f2237237e0ce',")
  expect(M).toContain("('security.d74_intake_proofs_v1', 'dc0709ebf7b0c5db5a834b5c5b22bc85',")
  expect(M).toContain("or security.d74_quote_other_year_only_v1(format('fee %s: 1', y - 1), y) is not true")
  const f = M.slice(M.indexOf('-- ================= F (SQL twin)'))
  expect(f).not.toMatch(/\b20[0-9]{2}\b/)
})

test('S3-Release-QA 19:25: every page sent counts as an attempt (bounded recovery); the module pointer is part of selection before the limit; missing pointers held with the rest of the budget; finished reads count only on the current reader build', () => {
  expect(M).toContain("'reprepare_attempts', coalesce((i.settle_detail->>'reprepare_attempts')::int, 0) + 1,\n                                                                                         'reprepare_jobs'")
  expect(M).toContain("coalesce((i.settle_detail->>'reprepare_sent_at')::timestamptz, '-infinity')) < now() - v_retry")
  const sel = M.slice(M.indexOf('-- the module\'s own pointer is part of selection, before the limit'), M.indexOf('limit v_limit\n  )'))
  expect(sel).toContain('and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = i.provider_id and s.module = jm.module)')
  expect(M).toContain('limit greatest(0, v_limit - jsonb_array_length(v_cand)))')
  expect(M).toContain("and j.reader_build is not distinct from (select b.reader_build from pipeline.reader_jobs b")
  const fx = fs.readFileSync('tests/fixtures/s1959/qa-1835-findings.sql', 'utf8')
  for (const c of ['T15 round 3 (expect exhausted 1', 'T11 page read on build-1 only (expect null)', 'T16 tick 1 (expect reprepared 1, held_no_active_mapping 2)']) expect(fx).toContain(c)
})

// F reader half and proof mirror (Programme Control #2589: S1-Build carries S2-Reader's correction, patch b9917527, into this PR).
// The 13 cases are S2-Reader's stale-year regression (current code 6/13); R8 and R9 guard the year-less pattern and the SQL twin.
const odm = () => import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
const prf = () => import(pathToFileURL('supabase/functions/coverage-sweep/d74-proof.ts').href)
const Y = 2027
const W = (b) => `<html><body><h1>Synthetic Course 2027 guide</h1>${b}</body></html>`
const FEE = (yr) => `International[^\\n]{0,80}?${yr}[^\\n]{0,40}?A?\\$\\s?([0-9][0-9,]+)`
const DATED = (yr, grp = false) => `Starts\\s+(?<day>\\d{1,2})\\s+(?<month>[A-Z][a-z]+)\\s+${grp ? `(?<year>${yr})` : yr}`
const snap = (ys, eds = []) => ({ fees: { year_sources: ys, allowed_periods: ['annual'], amount_forms: [] }, calendar_editions: eds })
const icase = (quote, text) => ({ f: { international_view: true, intakes: [{ period: '1 March', campus: '', date: '2027-03-01', year: 2027, kind: 'dated', quote }] }, text,
  s: { intakes: { date_formats: ['FMDD FMMonth YYYY'], year_sources: ['quote', 'page_heading'] } } })

test('F reader: S2-Reader 13-case stale-year regression, the year of the value actually matched (QA 19:44), a year-less fee pattern and the SQL twin', async () => {
  const { readFields, prepareText } = await odm()
  const { feeChecks, intakeChecks } = await prf()
  const read = (raw, m) => readFields(prepareText(raw), { page_view: { marker: 'international' }, ...m }, Y, null, raw)
  const fee26 = () => { const raw = W('<p>International 2026 fee A$40,000</p>'); return { t: prepareText(raw), f: { fee: { amount: 40000, quote: 'International 2026 fee A$40,000', year: 2027 }, international_view: true } } }
  const cases = {
    R1: () => read(W('<p>International 2027 fee A$42,000</p>'), { patterns: { fee: FEE('{year}') } }).fee?.amount === 42000,
    R2: () => read(W('<p>International 2027 fee A$42,000</p>'), { patterns: { fee: FEE('2027') } }).fee?.year === 2027,
    R3: () => read(W('<p>Starts 1 March 2027</p>'), { patterns: { intakes: [{ kind: 'dated', re: DATED('{year}', true) }] } }).intakes[0]?.date === '2027-03-01',
    R4: () => read(W('<p>Starts 1 March 2027</p>'), { patterns: { intakes: [{ kind: 'dated', re: DATED('2027') }] } }).intakes[0]?.date === '2027-03-01',
    R5: () => { const r = read(W('<p>Starts 1 March 2028</p>'), { patterns: { intakes: [{ kind: 'dated', re: DATED('{next_year}') }] } }).intakes[0]; return r?.date === '2028-03-01' && r?.year === 2028 },
    R6: () => { const raw = W('<p>International 2026 fee A$40,000, 2027 fee A$42,000</p>'); const t = prepareText(raw); const f = readFields(t, { page_view: { marker: 'international' }, patterns: { fee: 'International[^\\n]{0,80}?{year} fee A?\\$\\s?([0-9][0-9,]+)' } }, Y, null, raw); return f.fee?.amount === 42000 && feeChecks(f, t, null, Y, snap(['quote']))?.checks?.target_year === true },
    R7: () => intakeChecks(icase('Starts 1 March', 'Synthetic Course 2027 guide\nStarts 1 March').f, 'Synthetic Course 2027 guide\nStarts 1 March', null, Y, icase().s)?.rows?.[0]?.checks?.date_in_quote === true,
    N1: () => { const r = read(W('<p>International 2026 fee A$40,000</p>'), { patterns: { fee: FEE('2026') } }); return r.fee === null && r.fee_status === 'pattern_year_not_target' },
    N2: () => read(W('<p>Starts 1 March 2026</p>'), { patterns: { intakes: [{ kind: 'dated', re: DATED('2026') }] } }).intakes.length === 0,
    N3: () => { const { t, f } = fee26(); return feeChecks(f, t, null, Y, snap(['quote', 'page_heading']))?.checks?.target_year === false },
    N4: () => { const { t, f } = fee26(); return feeChecks(f, t, null, Y, snap(['quote', 'calendar_edition'], [2027]))?.checks?.target_year === false },
    // S2-Build-Reader 00:06 (COORD-S1 00:41, option A): a year found only on a line below the amount never dates it ("Fees for 2027 will be published later"); the amount's own line still does
    B1: () => read('<html><body><h1>Synthetic course guide</h1><p>International students</p><p>Annual tuition fee A$31,600</p><p>Fees for 2027 will be published later</p></body></html>', { patterns: { fee: 'Annual tuition fee A?\\$\\s?([0-9,]+)[\\s\\S]{0,80}?{year}' } }).fee === null,
    B2: () => read(W('<p>International students</p><p>Annual tuition fee A$33,280 for 2027</p>'), { patterns: { fee: 'Annual tuition fee A?\\$\\s?([0-9,]+)[\\s\\S]{0,80}?{year}' } }).fee?.amount === 33280,
    N5: () => read(W('<p>International 2028 fee A$45,000</p>'), { patterns: { fee: FEE('{next_year}') } }).fee === null,
    N6: () => intakeChecks(icase('Starts 1 March 2026').f, 'Synthetic Course 2027 guide\nStarts 1 March 2026', null, Y, icase().s)?.rows?.[0]?.checks?.date_in_quote === false,
    // R8: a fee pattern naming no year is unchanged by the correction (an unanchored fee pattern is not read: no_fee_pattern, as before)
    R8: () => read(W('<p>International fee A$42,000</p>'), { patterns: { fee: 'International fee A?\\$\\s?([0-9][0-9,]+)' } }).fee_status === 'no_fee_pattern',
    // S3-Release-QA 19:44: the year belongs to the value actually matched. Q1 is QA's mixed-year counterexample; Q2 its "(?:2026|2027)" case
    Q1: () => { const r = read(W('<p>International 2026 fee A$40,000 annual; 2027 fee A$42,000 annual</p>'), { patterns: { fee: 'International 2026 fee A?\\$\\s?([0-9][0-9,]+) annual; {year} fee A?\\$\\s?[0-9][0-9,]+ annual' } }); return r.fee === null && r.fee_status === 'pattern_year_ambiguous' },
    Q2: () => { const r = read(W('<p>International 2027 fee A$42,000</p>'), { patterns: { fee: 'International (?:2026|2027) fee A?\\$\\s?([0-9][0-9,]+)' } }); return r.fee === null && r.fee_status === 'pattern_year_ambiguous' },
    // a named year group (with a named amount group) gives the matched value its own year: the 2027 branch reads, the 2026 branch is refused;
    // a year group without an amount group never reads the year as the amount
    Q3: () => { const r = read(W('<p>International 2027 fee A$42,000</p>'), { patterns: { fee: 'International (?<year>2026|{year}) fee A?\\$\\s?(?<amount>[0-9][0-9,]+)' } }); return r.fee?.amount === 42000 && r.fee?.year === 2027 && r.fee?.matched_year === undefined },
    Q4: () => { const r = read(W('<p>International 2026 fee A$40,000</p>'), { patterns: { fee: 'International (?<year>2026|{year}) fee A?\\$\\s?(?<amount>[0-9][0-9,]+)' } }); return r.fee === null && r.fee_status === 'pattern_year_not_target' },
    Q4b: () => read(W('<p>International 2027 fee A$42,000</p>'), { patterns: { fee: 'International (?<year>2026|{year}) fee A?\\$\\s?([0-9][0-9,]+)' } }).fee === null,
    // intakes: two years and no year group is held; with a year group the row takes the matched year
    Q5: () => read(W('<p>Starts 1 March 2028</p>'), { patterns: { intakes: [{ kind: 'dated', re: 'Starts\\s+(?<day>\\d{1,2})\\s+(?<month>[A-Z][a-z]+)\\s+(?:{year}|{next_year})' }] } }).intakes.length === 0,
    // S3-Release-QA 20:24: a named year group with a named amount is not enough; the year printed nearest the amount must be the value's year.
    // Q7 is QA's named split counterexample; Q8 a target-only pattern whose amount sits next to a prior year (S2-Build-Reader -11 shape);
    // Q9 and Q10 separate rows, prior first and target first, read the target row either way; Q11 the same-segment target still reads (R6 shape)
    Q7: () => { const r = read(W('<p>International 2026 fee A$40,000 annual; 2027 fee A$42,000 annual</p>'), { patterns: { fee: 'International 2026 fee A?\\$\\s?(?<amount>[0-9][0-9,]+) annual; (?<year>{year}) fee A?\\$\\s?[0-9][0-9,]+ annual' } }); return r.fee === null && r.fee_status === 'year_not_associated' },
    Q8: () => { const r = read(W('<p>International 2026 fee A$40,000 per year. Indicative for {year}</p>'.replace('{year}', '2027')), { patterns: { fee: 'International[^\\n]{0,40}?A?\\$\\s?([0-9][0-9,]+)[^\\n]{0,40}?{year}' } }); return r.fee === null && r.fee_status === 'year_not_associated' },
    Q9: () => { const r = read(W('<p>International 2026 fee A$40,000</p><p>International 2027 fee A$42,000</p>'), { patterns: { fee: 'International (?<year>2026|{year}) fee A?\\$\\s?(?<amount>[0-9][0-9,]+)' } }); return r.fee?.amount === 42000 && r.fee?.year === 2027 },
    Q10: () => { const r = read(W('<p>International 2027 fee A$42,000</p><p>International 2026 fee A$40,000</p>'), { patterns: { fee: 'International (?<year>2026|{year}) fee A?\\$\\s?(?<amount>[0-9][0-9,]+)' } }); return r.fee?.amount === 42000 && r.fee?.year === 2027 },
    Q11: () => { const r = read(W('<p>International 2026 fee A$40,000, 2027 fee A$42,000</p>'), { patterns: { fee: 'International[^\\n]{0,80}?{year} fee A?\\$\\s?([0-9][0-9,]+)' } }); return r.fee?.amount === 42000 && r.fee?.year === 2027 },
    // S2-Build-Reader 20:40 (ondemand-year-columns.patch, md5 2ec4b499, taken by S1-Build): year columns (C1) and a year in brackets after each
    // amount (C2) never read the 2026 amount as 2027. Recorded trade-off (T1): one amount under "2026 and 2027 ..." is held, not read.
    C1: () => { const raw = '<html><body><h1>Synthetic Course</h1><p>International students</p><table><tr><th>International fee</th><th>2026</th><th>2027</th></tr><tr><td>Annual</td><td>A$40,000</td><td>A$42,000</td></tr></table></body></html>'; const r = readFields(prepareText(raw), { page_view: { marker: 'international' }, patterns: { fee: 'International fee[\\s\\S]{0,40}?{year}[\\s\\S]{0,40}?A?\\$\\s?([0-9][0-9,]+)' } }, Y, null, raw); return r.fee?.amount !== 40000 && r.fee_status === 'year_not_associated' },
    C2: () => { const r = read(W('<p>International 2027 guide: A$40,000 (2026), A$42,000 (2027)</p>'), { patterns: { fee: 'International {year}[^\\n]{0,40}?A?\\$\\s?([0-9][0-9,]+)' } }); return r.fee?.amount !== 40000 && r.fee_status === 'year_not_associated' },
    T1: () => { const r = read(W('<p>International 2026 and 2027 tuition fees A$40,000</p>'), { patterns: { fee: 'International[^\\n]{0,40}?{year} tuition fees A?\\$\\s?([0-9][0-9,]+)' } }); return r.fee === null && r.fee_status === 'year_not_associated' },
    // S2-Build-Reader ondemand-amount-year.patch (md5 0189f4af, taken by S1-Build 15 Dec 21:40): the year comes from the amount's own row on the page,
    // not only the matched text. L1: a column table whose match starts after the first column never reads the 2026 cell as 2027.
    L1: () => { const raw = '<html><body><h1>Synthetic Course</h1><p>International students</p><table><tr><th>Year</th><th>2026</th><th>2027</th></tr><tr><td>Annual</td><td>$31,600</td><td>$33,280</td></tr></table></body></html>'; const r = readFields(prepareText(raw), { page_view: { marker: 'international' }, patterns: { fee: '{year}[\\s\\S]{0,60}?Annual[\\s\\S]{0,20}?\\$\\s?([0-9][0-9,]+)' } }, Y, null, raw); return r.fee?.amount !== 31600 },
    // S3-Release-QA 22:19 untuned counterexamples: under year columns, a year in the amount's own row is a label (cohort, intake), not the column.
    X1: () => { const raw = '<html><body><h1>Synthetic Course</h1><p>International students</p><table><tr><th>Fee year</th><th>2026</th><th>2027</th></tr><tr><td>2027 commencing students</td><td>A$31,600</td><td>TBA</td></tr></table></body></html>'; const r = readFields(prepareText(raw), { page_view: { marker: 'international' }, patterns: { fee: '{year} commencing students A?\\$\\s?([0-9,]+)' } }, Y, null, raw); return r.fee === null },
    X2: () => { const raw = '<html><body><h1>Synthetic Course</h1><p>International students</p><table><tr><th>Fee year</th><th>2026</th><th>2027</th></tr><tr><td>Annual fee – 2027 intake</td><td>A$31,600</td><td>Not yet set</td></tr></table></body></html>'; const r = readFields(prepareText(raw), { page_view: { marker: 'international' }, patterns: { fee: 'Fee year[\\s\\S]{0,100}?{year}[\\s\\S]{0,100}?A?\\$\\s?([0-9,]+)' } }, Y, null, raw); return r.fee === null },
    K1: () => { const raw = '<html><body><h1>Synthetic Course</h1><p>International students</p><table><tr><th>Fee year</th><th>2026</th><th>2027</th></tr><tr><td>Annual fee</td><td>A$31,600</td><td>A$33,280</td></tr></table></body></html>'; const r = readFields(prepareText(raw), { page_view: { marker: 'international' }, patterns: { fee: '{year}[\\s\\S]{0,60}?Annual fee[\\s\\S]{0,40}?A?\\$\\s?[0-9,]+[\\s\\S]{0,10}?A?\\$\\s?([0-9,]+)' } }, Y, null, raw); return r.fee?.amount === 33280 },
    // S2-Build-Reader range-only (7f13cb6b) and row-label (ac9fa401) patches, taken by S1-Build 15 Dec 23:00: a range or rise is never one value;
    // a year in the row is a label when the line over the figures prints another single year, or when it follows a later figure
    RG1: () => read(W('<p>International fee AUD 18,150 to AUD 21,500 for 2027</p>'), { patterns: { fee: 'International fee[^\\n]{0,10}?(?:AUD\\s?|A?\\$\\s?)([0-9][0-9,]+)[^\\n]{0,40}?{year}' } }).fee === null,
    RL1: () => read(W('<p>International fee AUD 35,552 per year, AUD 36,534 per year from 2027</p>'), { patterns: { fee: 'International fee AUD ([0-9][0-9,]+)[^\\n]{0,60}?{year}' } }).fee?.amount !== 35552,
    // S3-Release-QA 23:19: a note with no year between a single 2026 column heading and a 2027 cohort or intake row is held; 2027 controls read
    N1: () => { const raw = '<html><body><h1>Synthetic course guide</h1><p>International students</p><table><tr><th>Fee year</th><th>2026</th></tr><tr><td colspan="2">All figures in Australian dollars</td></tr><tr><td>2027 commencing students</td><td>A$31,600</td></tr></table></body></html>'; const r = readFields(prepareText(raw), { page_view: { marker: 'International' }, patterns: { fee: '{year} commencing students A?\\$\\s?([0-9,]+)' } }, Y, null, raw); return r.fee === null },
    N2: () => { const raw = '<html><body><h1>Synthetic course guide</h1><p>International students</p><table><tr><th>Fee year</th><th>2026</th></tr><tr><td colspan="2">Fees shown per year</td></tr><tr><td>Annual fee – 2027 intake</td><td>A$31,600</td></tr></table></body></html>'; const r = readFields(prepareText(raw), { page_view: { marker: 'International' }, patterns: { fee: 'Fee year[\\s\\S]{0,100}?{year}[\\s\\S]{0,100}?A?\\$\\s?([0-9,]+)' } }, Y, null, raw); return r.fee === null },
    N3: () => { const raw = '<html><body><h1>Synthetic course guide</h1><p>International students</p><table><tr><th>Fee year</th><th>2027</th></tr><tr><td colspan="2">All figures in Australian dollars</td></tr><tr><td>2027 commencing students</td><td>A$33,280</td></tr></table></body></html>'; const r = readFields(prepareText(raw), { page_view: { marker: 'International' }, patterns: { fee: '{year} commencing students A?\\$\\s?([0-9,]+)' } }, Y, null, raw); return r.fee?.amount === 33280 },
    N4: () => { const raw = '<html><body><h1>Synthetic course guide</h1><p>International students</p><h2>Fee year 2027</h2><p>Fees shown per year</p><p>Annual fee – 2027 intake A$33,280</p></body></html>'; const r = readFields(prepareText(raw), { page_view: { marker: 'International' }, patterns: { fee: 'Fee year[\\s\\S]{0,100}?{year}[\\s\\S]{0,100}?A?\\$\\s?([0-9,]+)' } }, Y, null, raw); return r.fee?.amount === 33280 },
    Q6: () => { const r = read(W('<p>Starts 1 March 2028</p>'), { patterns: { intakes: [{ kind: 'dated', re: 'Starts\\s+(?<day>\\d{1,2})\\s+(?<month>[A-Z][a-z]+)\\s+(?<year>{year}|{next_year})' }] } }).intakes[0]; return r?.date === '2028-03-01' && r?.year === 2028 },
  }
  const failed = Object.entries(cases).filter(([, fn]) => { try { return !fn() } catch { return true } }).map(([k]) => k)
  expect(failed, 'failed cases').toEqual([])
  // R9: the proof mirror uses the SQL twin's exact rule (security.d74_quote_other_year_only_v1)
  expect(M).toContain("select p_quote is not null and p_quote ~ '(^|[^0-9])20[0-9]{2}([^0-9]|$)' and p_quote !~ ('(^|[^0-9])' || p_year::text || '([^0-9]|$)')")
  const P = fs.readFileSync('supabase/functions/coverage-sweep/d74-proof.ts', 'utf8')
  expect((P.match(/\/\(\^\|\[\^0-9\]\)20\[0-9\]\{2\}\(\[\^0-9\]\|\$\)\/s\.test\(quote\) && !new RegExp\(`\(\^\|\[\^0-9\]\)\$\{year\}\(\[\^0-9\]\|\$\)`, "s"\)\.test\(quote\)/g) || []).length).toBe(2)
})

test('build identity: the release declares its own ten security.d74_* bodies, keeps the build key, and refuses any other drift (Build-Write #2772)', () => {
  const block = M.slice(M.indexOf('do $declare$'))
  expect(block).toContain("perform security.d74_build_declare_v1('s1959 Engine-V74 release: declares its own security.d74_* bodies (Build-Write #2772); key kept', false);")
  expect(block).toContain("raise exception 's1959: build drift holds bodies this release did not change: %'")
  expect(block).toContain("if exists (select from security.d74_build_drift_v1()) then raise exception 's1959 read-back: build drift is not empty after the declaration'")
  expect((block.match(/'d74_[a-z0-9_]+\(/g) || []).length).toBe(10)
})
