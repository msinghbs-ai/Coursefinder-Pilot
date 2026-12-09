// Guards: CF-247 v7.2 fee-schedule-etl v0.9.17 (Platform Admin 9 Dec 2026 20:57 AEDT: improve the existing fee-list reader generically, GOLD1/GOLD2; Rule 0 items 5 and 7): the year line, the amount choice and the own course code come from reader rules, the apply runs in batches of a setting with helpers once per row, one fault never stops a list (partial with counts), and the brain takes only a copy of the registration's own kind, re-opens on a rule or worker change and keeps worker requests under a setting
// CF-247 fee-schedule-etl v0.9.17. supabase/functions/fee-schedule-etl/index.ts, supabase/migrations/20261214060000_cf247_fee_etl_rules_settings_apply.sql
import fs from 'node:fs'
import { transform } from 'esbuild'
import { expect, test } from '@playwright/test'

const E = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const M1 = fs.readFileSync('supabase/migrations/20261214060000_cf247_fee_etl_rules_settings_apply.sql', 'utf8')
const M2 = M1.slice(M1.indexOf('-- 5. brain side:'))

// the worker's own functions (everything before Deno.serve), so the test runs what ships
async function worker() {
  const head = E.slice(0, E.indexOf('Deno.serve(')).replace(/^import .*$/gm, '')
  const out = await transform(head, { loader: 'ts', format: 'esm' })
  return import('data:text/javascript;base64,' + Buffer.from(out.code).toString('base64'))
}
// rule values as COORD sets them (configuration rows; none of these is in engine code)
const RULES = (W, sources = []) => ({ audience: W.wordsRx(['international']), fee: W.wordsRx(['tuition', 'fee', 'fees']),
  period: W.periodRxs(['year=annual(ly)?|per (year|annum|eftsl)|full[- ]time year|/[[:space:]]*(year|yr|annum)', 'semester=per[[:space:]]+semester'], 'year'), sources })
const SC = { fee_year: 2027 }

test('the year line is read from rules: the same receipt as before, a year beside an underscore counts, a different year or no rule proves nothing', async () => {
  const W = await worker()
  expect(W.retainedScheduleYearContext(['2027 Schedule of tuition', 'fees (International)', 'PROGRAM | CRICOS | ANNUAL'], SC, RULES(W)))
    .toBe('2027 Schedule of tuition\nfees (International)\nPROGRAM | CRICOS | ANNUAL')
  expect(W.retainedScheduleYearContext(['Intl_Fees_2027 International tuition fees per year'], SC, RULES(W))).toBe('Intl_Fees_2027 International tuition fees per year')
  expect(W.retainedScheduleYearContext(['2026-2027 International tuition fees per year'], SC, RULES(W))).toBeNull()
  expect(W.retainedScheduleYearContext(['International tuition fees per year'], SC, RULES(W))).toBeNull()   // the year is never inferred
  expect(W.retainedScheduleYearContext(['2027 International tuition fees per year'], SC, { ...RULES(W), audience: null })).toBeNull()
  expect(W.retainedScheduleYearContext(['2027 International tuition fees per year'], SC, { ...RULES(W), period: [] })).toBeNull()
  expect(W.periodRxs(['semester=per[[:space:]]+semester'], 'semester')[0].test('fees per  semester')).toBe(true)
  expect(W.wordsRx(['fee']).test('Fees')).toBe(false)
})

test('the period may come from every chosen amount cell, and the fee word from the document title on the cover, only where the rule allows', async () => {
  const W = await worker()
  const cells = { amountCells: ['A$49,330/year', 'A$40,000 / year'] }
  expect(W.retainedScheduleYearContext(['2027 International Tuition Fees'], SC, RULES(W), cells)).toBeNull()
  expect(W.retainedScheduleYearContext(['2027 International Tuition Fees'], SC, RULES(W, ['amount_cells']), cells)).toBe('2027 International Tuition Fees\nA$49,330/year')
  expect(W.retainedScheduleYearContext(['2027 International Tuition Fees'], SC, RULES(W, ['amount_cells']), { amountCells: ['A$49,330/year', '$40,000'] })).toBeNull()
  const cover = ['International students 2027', 'Annual costs']
  expect(W.retainedScheduleYearContext(cover, SC, RULES(W), { title: 'Course fee guide', coverRows: 2 })).toBeNull()
  expect(W.retainedScheduleYearContext(cover, SC, RULES(W, ['document_title']), { title: 'Course fee guide', coverRows: 2 })).toBe('International students 2027\nAnnual costs\nCourse fee guide')
  expect(W.retainedScheduleYearContext(cover, SC, RULES(W, ['document_title']), { title: 'Course fee guide 2026', coverRows: 2 })).toBeNull()
  expect(W.retainedScheduleYearContext(['x', 'y', 'z', ...cover], SC, RULES(W, ['document_title']), { title: 'Course fee guide', coverRows: 3 })).toBeNull()  // not on the cover
})

test('every amount cell after the key is considered: the first inside the range is the fee; a row without one is refused with its reason', async () => {
  const W = await worker()
  const m = E.match(/function parseRows\(rows: string\[\], rules: ReadRules\) \{[\s\S]*?\n\}\n/)
  expect(m).toBeTruthy()
  const body = m[0].replace(/^function parseRows\(rows: string\[\], rules: ReadRules\) \{/, '').replace(/\n\}\n$/, '')
    .replace(/const out: [^=]+= \[\];/, 'const out = [];').replace(/const rejected: string\[\] = \[\];/, 'const rejected = [];').replace(/\(c: string\)/g, '(c)')
  const CODE_CELL = /^\d{6}[0-9A-Z]$/
  const rules = { cells: [/^(?:A|AU|AUD)?\s?\$\s?(\d{1,3}(?:,\d{3})+|\d{4,6})(?:\.00)?(?:\s*\/\s*(?:year|yr|annum))?$/i], range: [12000, 150000], exclude: [],
    ownCode: W.ownCodeCell('/courses/(?:view/)?([A-Za-z]{2}[0-9]{2})') }
  const parse = (rows) => new Function('CODE_CELL', 'rows', 'rules', body)(CODE_CELL, rows, rules)
  const out = parse(['Bachelor of Arts | 012345A | $5,000 | $49,330/year', 'Master of IT | 054321B | $8,000', 'Diploma of Music | EB01 | 2 years | $29,500',
    'Two own codes | EB01 | EB02 | $30,000'])
  expect(out.rows.map((r) => [r.course_cricos, r.amount, r.cell])).toEqual([['012345A', 49330, '$49,330/year'], ['EB01', 29500, '$29,500']])
  expect(out.refused).toEqual({ no_amount_in_range: 1, not_a_course: 0, key_ambiguous: 1 })
  expect(W.firstGroup('/a/(?:b/)?([a-z]{4})/')).toBe('[a-z]{4}')
  expect(W.ownCodeCell('')).toBeNull()
})

test('apply runs in batches of the setting; a failing batch is recorded and the others are applied: the step finishes partial with counts', async () => {
  const W = await worker()
  const sent = []
  const c = { rpc: async (fn, a) => {
    if (fn === 'svc_worker_settings_v1') return { data: { 'fees.schedule_apply_batch_rows': 10 }, error: null }
    sent.push(a.p_rows.length)
    if (sent.length === 2) return { data: null, error: { message: 'canceling statement due to statement timeout' } }
    return { data: { applied: a.p_rows.length - 1, receipts: a.p_rows.slice(1).map((r) => r.course_cricos), status: 'partial',
      counts: { rows_sent: a.p_rows.length, not_read: 0, by_outcome: { eligible: a.p_rows.length - 1, refused_not_bound: 1 } } }, error: null }
  } }
  const rows = Array.from({ length: 37 }, (_, i) => ({ course_cricos: String(100000 + i) + 'A', title: 't', amount: 30000, quote: 'q' }))
  const r = await W.applyVerifiedInBatches(c, { provider_cricos: '00000X', fee_year: 2027 }, 's', { evidence_id: 'e', content_hash: 'h' }, 'y', rows, { no_amount_in_range: 2 })
  expect(sent).toEqual([10, 10, 10, 7])
  expect(r.error).toBeNull()
  expect(r.data.status).toBe('partial')
  expect(r.data.applied).toBe(24)
  expect(r.data.counts).toEqual({ rows: 37, applied: 24, held: 0, refused: 15, by_reason: { refused_not_bound: 3, refused_batch_failed: 10, reader_no_amount_in_range: 2 } })
  // a registration gate (no counts) stops at once and says why; no setting applies nothing
  const gate = { rpc: async (fn) => fn === 'svc_worker_settings_v1' ? { data: { 'fees.schedule_apply_batch_rows': 10 }, error: null } : { data: { applied: 0, reason: 'EXACT_SCHEDULE_QUALIFICATION_MISSING' }, error: null } }
  const g = await W.applyVerifiedInBatches(gate, { provider_cricos: '00000X', fee_year: 2027 }, 's', { evidence_id: 'e', content_hash: 'h' }, 'y', rows)
  expect([g.data.status, g.data.reason, g.data.batches.length]).toEqual(['refused', 'EXACT_SCHEDULE_QUALIFICATION_MISSING', 1])
  const none = await W.applyVerifiedInBatches({ rpc: async () => ({ data: {}, error: null }) }, { provider_cricos: '00000X', fee_year: 2027 }, 's', { evidence_id: 'e', content_hash: 'h' }, 'y', rows)
  expect(none.error.message).toContain('fees.schedule_apply_batch_rows')
})

test('the worker reads its rules and setting, refuses a registration it cannot read with a reason, and holds no catalogue value', () => {
  for (const k of ['schedule_year_line_sources', 'schedule_year_line_audience_words', 'schedule_year_line_fee_words', 'period_patterns']) expect(E).toContain(`get("${k}")`)
  expect(E).toContain('c.rpc("svc_fee_schedule_course_code_pattern_v1", { p_provider_cricos: providerCricos })')
  expect(E).toContain('ws?.["fees.schedule_apply_batch_rows"]')
  expect(E).toContain('if (isHtml && !sc.header) throw Error(')
  expect(E).toContain('reason: "FEE_SCHEDULE_REGISTRATION_REFUSED"')
  expect(E).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(1[7-9]|[2-9][0-9])";/)
  expect(E).not.toMatch(/\binternational\b.*\btuition\b|annual\(\?:ly\)|per \(\?:year|\.edu\.au|12000|150000|elicos/i)
  expect(E).not.toMatch(/fees\.schedule_apply_batch_rows"\]\)\s*\|\|\s*\d/)
})

test('the verified apply computes the amount pattern once per row in a materialised step and counts each row outcome', () => {
  const body = M1.slice(M1.indexOf('create or replace function public.svc_fee_schedule_apply_verified_v1'))
  const inputs = body.slice(body.indexOf('with inputs as materialized ('), body.indexOf('), bound as materialized ('))
  expect(inputs).toContain("security.fee_amount_forms_rx_v1(x.amount,fee_source.provider_id) amount_rx")
  expect(body).toContain('), judged as materialized (')
  expect(body.slice(body.indexOf('), judged as materialized ('))).not.toContain('fee_amount_forms_rx_v1')   // never under the join
  expect(body).toContain("when not coalesce(replace(x.quote,',','') ~ x.amount_rx,false) then 'refused_amount_not_in_quote'")
  expect(body).toContain('security.fee_schedule_bind_v1(fee_source.provider_id,i.course_cricos,i.title)')
  expect(body).toContain("'status',case when jsonb_array_length(written)+settled>=jsonb_array_length(p_rows) then 'complete' else 'partial' end")
  expect(body).toContain('security.fee_schedule_year_line_ok_v1(fee_source.provider_id,p_year_context,p_fee_year)')
  expect(body).not.toMatch(/\\minternational\\M|\(tuition\|fees\?\)/)
  expect(M1).toContain("<> '01fcb7e5686407555a948291576cd4b9' then")
  expect(M1).toContain("('pipeline', 'fees.schedule_apply_batch_rows', 'Fee list rows applied a call',")
  expect(M1).toMatch(/'number', '25'::jsonb, 1, 200, 'rows a call'/)
  expect(M1).toMatch(/'number', '2'::jsonb, 1, 6, 'requests'/)
  for (const k of ['schedule_year_line_audience_words', 'schedule_year_line_fee_words', 'schedule_year_line_sources']) expect(M1).toContain(`('fees', '${k}',`)
  expect(M1).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v1\(/)   // keys only: COORD sets the values
})

test('the brain takes only a copy of the registration\'s own kind, re-opens on a rule or worker change and keeps worker requests under the setting', () => {
  expect(M2).toContain("ecbbd669203f77db36978115a4deda3e")
  expect(M2).toContain("fd01677c1797d7994e3c467b7c552502")
  expect(M2).toContain("coalesce(p_evidence_type, '') <> 'firecrawl_monitor_snapshot'")
  expect(M2).toContain("else security.fee_schedule_copy_kind_v1(p_storage_path, p_mime) = 'pdf' end")
  expect(M2).toContain("and security.provider_page_host_v1(p_provider, p_source_url) = 'own'")
  expect(M2).toContain("security.fee_schedule_rules_hash_v1(p.id) source_marker")
  expect(M2).toContain(">=greatest(security.pipeline_num_v1('fees.schedule_worker_concurrency',2),1) then")
  expect(M2).toContain("when answer->>'reason' ~ '^FEE_SCHEDULE_[A-Z_]{3,60}$' then answer->>'reason'")
  expect(M2.length).toBeGreaterThan(0)
  for (const m of [M1]) {
    expect(m).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
    expect(m).toMatch(/^-- Replaces: /m)
    expect(m).toMatch(/^-- Retires: nothing$/m)
    expect(m).not.toMatch(/https?:\/\/|\.edu\.au/i)
  }
})
