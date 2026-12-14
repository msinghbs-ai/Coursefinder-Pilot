// Guards: Engine-AdmissionObservability (Platform Admin named approval, 13 Dec 2026 21:45; PC-OD3-20261213-08; F-OPS.07 part 2): a permitted operator traces a success and each failure class from Coverage & completeness without SQL (sources and freshness, classes with owner and retry, search on both writer paths, capture-to-consumer trace with queued and resolved identity, redacted export); attempts are kept by statement-level triggers with idempotent event keys; rank 6 enforced on the server; no admission or identity rule, consumer API, job or catalogue value is changed.
// CF-247 s1947. supabase/migrations/20261217030000_cf247_s1947_engine_admission_observability.sql, src/ui-v1/AdmissionDiagnosticsView.jsx, src/ui-v1/admissionDiagnostics.js
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { mockAdmin } from './support/admin-mock.mjs'
import { age, identity, toCsv, CLASS } from '../../src/ui-v1/admissionDiagnostics.js'

const read = p => fs.readFileSync(p, 'utf8')
const SQL = 'supabase/migrations/20261217030000_cf247_s1947_engine_admission_observability.sql'

test('helpers: unknown age is never zero; identity says when the page row was decided for another course; CSV is redacted-row safe', () => {
  expect(age(null)).toBe('unknown')
  expect(age(0)).toBe('0 min')
  expect(age(7200)).toBe('2 h')
  expect(age(70 * 3600)).toBe('3 days')
  // reproductions from the existing records (PC-OD3-20261213-08): a queued code decided for a sibling, a genuine hold, an unresolved proof
  expect(identity({ queued_code: 'Q1', resolved_codes: ['S1'] })).toBe('differs')
  expect(identity({ queued_code: 'Q1', resolved_codes: ['Q1'] })).toBe('same')
  expect(identity({ queued_code: 'Q1', resolved_codes: ['Q1', 'S1'] })).toBe('shared')
  expect(identity({ queued_code: null, unresolved: true, resolved_codes: [] })).toBe('unresolved')
  expect(identity({ queued_code: 'Q1', resolved_codes: [] })).toBe('no decision')
  const csv = toCsv([{ trace: 'ar:1', reason: 'NO_ROW_OFFERED', receipts: null }, { trace: 'bk:2', reason: '=cmd', receipts: [5, 6], note: 'a "b", c' }])
  const lines = csv.split('\r\n')
  expect(lines[0]).toBe('trace,reason,receipts,note')
  expect(lines[1]).toBe('ar:1,NO_ROW_OFFERED,,')
  expect(lines[2]).toBe(`bk:2,'=cmd,"[5,6]","a ""b"", c"`)
  expect(Object.keys(CLASS)).toEqual(['admitted', 'unchanged', 'policy_hold', 'evidence', 'identity', 'no_offer', 'unfinished', 'failure', 'unclassified'])
})

test('database: one bounded read, rank 6 on the server, attempts kept idempotently, nothing about admission changed', () => {
  const sql = read(SQL)
  expect(sql).toMatch(/^-- Replaces: security\.rollup_runs_trim_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing\./m)
  expect(sql).toContain('Approval (RULE 0.1): Platform Admin, 13 Dec 2026 21:45 AEDT')
  // access: both entry points refuse below rank 6 and without a signed-in user; no owner-role bypass
  expect(sql.match(/auth\.uid\(\) is null or coalesce\(security\.current_role_rank\(\), 0\) < 6/g).length).toBe(2)
  expect(sql).not.toMatch(/current_user\s+(not\s+)?in/i)
  expect(sql).toContain('revoke all on function security.admission_diagnostics_v1(jsonb) from public, anon, authenticated, service_role;')
  expect(sql).toContain('grant execute on function public.admin_course_delivery_v1(text, jsonb) to authenticated;')
  expect(sql).toContain("if p_section is distinct from 'diagnostics' then\n    return security.admin_course_delivery_v1(p_section);")
  // attempts: statement-level triggers (no per-row subtransaction), stable event key, replay writes nothing
  expect(sql.match(/for each statement execute function security\.admission_trace_capture_v1\(\)/g).length).toBe(2)
  expect(sql).not.toMatch(/for each row/i)
  expect(sql).not.toMatch(/exception when others then null/i)
  expect(sql).toContain('create unique index if not exists admission_trace_events_key on pipeline.admission_trace_events (event_key);')
  expect(sql.match(/on conflict \(event_key\) do nothing/g).length).toBe(3)
  expect(sql).toContain('is distinct from (o.state, o.reason, o.offers, o.run_id, o.receipt_ids)')
  // redaction: page text never selected into the output; proof values pass through the redactor; hashes shortened
  expect(sql).toContain("security.admission_value_redact_v1(p.value)")
  expect(sql).toContain("k !~* '(quote|text|html|raw|snippet|markdown|page|body|context)'")
  expect(sql).not.toMatch(/'quote',\s*[a-z]+\.quote\b/)
  expect(sql).not.toMatch(/'source_url',/)
  // truth about time and consumers: receipt time is labelled, HTTP is not claimed, missing signals are listed
  for (const s of ["'receipt time (commit time not recorded)'", "'http', 'not checked'", "'commit time not recorded (receipt time shown)'",
    "'the page row was decided for another course (queued and resolved identities differ)'",
    "'this bulk receipt is not validated yet; the latest validation of the row belongs to an earlier receipt'"]) expect(sql).toContain(s)
  // the independent run log covers timeouts the dispatcher cannot record
  expect(sql).toContain("from cron.job_run_details d join cron.job j on j.jobid = d.jobid")
  // retention through the existing daily trim, bounded by settings; no new job
  expect(sql).toContain('perform security.admission_trace_events_trim_v1(); return v_n;')
  for (const k of ['diagnostics.events_keep_days', 'diagnostics.trim_batch', 'diagnostics.page_size']) expect(sql).toContain(`'${k}'`)
  expect(sql).not.toMatch(/cron\.schedule/)
  // no admission, identity or consumer change; the D74 build key is checked unchanged
  expect(sql).not.toMatch(/create or replace function security\.d74_/)
  expect(sql).not.toMatch(/create or replace function security\.admit_ready_tick_v1/)
  expect(sql).not.toMatch(/(website|zoho)_(v2|edge|api)/)
  expect(sql).toContain("raise exception 's1947: the D74 build key moved")
  // no catalogue value: no course code, university, URL or year written in
  expect(sql).not.toMatch(/\b\d{6}[A-Z]\b/)
  expect(sql).not.toMatch(/https?:\/\//)
  expect(sql).not.toMatch(/university of|\bUNSW\b|Monash/i)
})

test('screen: one section for the operational rank, filters from the live summary, both exports, no reason list written in', () => {
  const page = read('src/ui-v1/StudySearchCoverage/index.jsx')
  expect(page).toContain("const AdmissionDiagnostics = lazy(() => import('../AdmissionDiagnosticsView'))")
  expect(page).toContain('{operational && <Section id="diagnostics" title="Admission diagnostics"')
  const view = read('src/ui-v1/AdmissionDiagnosticsView.jsx')
  expect(view).toContain("supabase.rpc('admin_course_delivery_v1',{p_section:'diagnostics',p_args:args})")
  expect(view).toContain("const opts=key=>[...new Set(classes.map(c=>c[key]).filter(Boolean))].sort()")
  for (const s of ['Export cohort CSV', 'Export cohort JSON', 'Export trace', 'data-diag-timeline', 'data-diag-gaps', 'data-identity={identity(s)}', 'data-diag-unresolved']) expect(view).toContain(s)  // s1950: the list exports the whole frozen cohort
  for (const gone of ['NO_ROW_OFFERED', 'FIELD_ALREADY_FILLED', 'UniFinder', 'Layer 4 reviewer']) expect(view).not.toContain(gone)
})

const DIAG = {
  summary: { view: 'summary', as_of: '2026-12-13T11:00:00Z', release: { migration_head: '20261217030000', build_key: 'k' }, unresolved: 2, page_size: 50,
    sources: [{ source: 'Fast-path queue', latest: '2026-12-13T10:59:00Z', retention: 'kept; no purge path' }, { source: 'Commit time', latest: null, retention: 'not recorded' }],
    classes: [{ writer: 'fast', field: 'intakes', reason: 'NO_ROW_OFFERED', class: 'no_offer', owner: 'S1-Build', retry: 'identity reconciled', count: 3, unresolved: 0, oldest_age_s: 7200, example: 'ar:333' },
      { writer: 'fast', field: 'intakes', reason: 'RULE_B_APPROVED_CALENDAR_REQUIRED', class: 'policy_hold', owner: 'UniFinder', retry: 'calendar registered', count: 1, unresolved: 0, oldest_age_s: 60, example: 'ar:1218' }],
    scheduler_failures: [{ job: 'rollup-scheduler', count: 4 }] },
  list: { view: 'list', total: 1, from: '2026-12-06T11:00:00Z', until: '2026-12-13T11:00:00Z', offset: 0, limit: 50,
    rows: [{ trace: 'ar:333', writer: 'fast', field: 'intakes', queued_code: 'Q1', unresolved: false, state: 'judged', reason: 'NO_ROW_OFFERED', owner: 'S1-Build', attempts: 1, at: '2026-12-13T10:00:00Z' }] },
  trace: { view: 'trace', trace: 'ar:333', found: true, as_of: '2026-12-13T11:00:00Z', writer: 'fast',
    scope: { field: 'intakes', year: 2027, queued_code: 'Q1', unresolved: false, resolved_codes: ['S1'] },
    current: { state: 'judged', reason: 'NO_ROW_OFFERED', attempts: 1 },
    owner: { class: 'no_offer', owner: 'S1-Build', explanation: 'No row decided for this course.', retry: 'identity reconciled' },
    timeline: [{ stage: 'proof', at: '2026-12-12T09:17:42Z', reused: true }, { stage: 'decision', at: '2026-12-13T08:51:00Z', resolved_code: 'S1', same_course: false, reason: 'FIELD_ALREADY_FILLED' }],
    gaps: ['the page row was decided for another course (queued and resolved identities differ)'] }
}

test('browser: Platform Admin finds the class, opens the example and sees the sibling decision; a lower rank never reads it', async ({ page }) => {
  const asked = []
  await mockAdmin(page, { rank: 6 })
  await page.route('**/rest/v1/rpc/admin_course_delivery_v1', async route => {
    const body = JSON.parse(route.request().postData() || '{}')
    if (body.p_section !== 'diagnostics') return route.fallback()
    asked.push(body.p_args?.view)
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(DIAG[body.p_args?.view] || {}) })
  })
  await page.goto('/#coverage')
  const panel = page.locator('[data-admission-diagnostics]')
  await expect(panel.locator('[data-diag-classes] tr[data-class="no_offer"]')).toContainText('NO_ROW_OFFERED')
  await expect(panel.locator('[data-diag-sources]')).toContainText('Not recorded')
  await expect(panel.locator('[data-diag-unresolved]')).toContainText('rollup-scheduler 4')
  await panel.locator('[data-diag-classes] tr[data-class="no_offer"]').getByRole('button', { name: 'Example' }).click()
  await expect(panel.locator('[data-diag-resolved][data-identity="differs"]')).toContainText('S1')
  await expect(panel.locator('[data-diag-gaps]')).toContainText('queued and resolved identities differ')
  expect(asked).toEqual(expect.arrayContaining(['summary', 'list', 'trace']))
})

test('browser: a rank below 6 gets no Admission diagnostics section and sends no diagnostics read', async ({ page }) => {
  const asked = []
  await mockAdmin(page, { rank: 4 })
  await page.route('**/rest/v1/rpc/admin_course_delivery_v1', async route => {
    const body = JSON.parse(route.request().postData() || '{}')
    if (body.p_section === 'diagnostics') asked.push(body)
    return route.fallback()
  })
  await page.goto('/#coverage')
  await expect(page.locator('[data-coverage-section="fields"]')).toBeVisible()
  await expect(page.locator('[data-coverage-section="diagnostics"]')).toHaveCount(0)
  expect(asked).toEqual([])
})
