// Guards: UI-AdmissionDiagnosticsCohort (Platform Admin named approval, 14 Dec 2026 12:11, PC-V73-20261214-05; PA-P0-ADMISSION-RECOVERY-01): a frozen admission cohort pages once per row and is traced key by key to its first failed check, rank 6 only.
// CF-247 s1950. supabase/migrations/20261217040000_cf247_s1950_ui_admission_diagnostics_cohort.sql, src/ui-v1/AdmissionDiagnosticsView.jsx
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { mockAdmin } from './support/admin-mock.mjs'

const read = (p) => fs.readFileSync(p, 'utf8')
const SQL = 'supabase/migrations/20261217040000_cf247_s1950_ui_admission_diagnostics_cohort.sql'

test('the read: guarded replace of the s1947 body, keyset cursor, cohort view checked for rank 6 twice, no writer or catalogue value', () => {
  const m = read(SQL)
  expect(m).toMatch(/^-- Replaces: security\.admission_diagnostics_v1 \(prosrc md5 ebf91717aed12f06e43d4e7830753e68/m)
  expect(m).toMatch(/^-- Retires: nothing\./m)
  expect(m).toContain("if v is distinct from 'ebf91717aed12f06e43d4e7830753e68' then raise exception")
  expect(m).toContain('order by at desc, trace desc')
  expect(m).toContain('(allr.at, allr.trace) < (v_after_at, coalesce(v_after_trace, \'\'))')
  expect(m).toContain("if v_view = 'cohort' then return security.admission_cohort_v1(v_args); end if;")
  expect((m.match(/coalesce\(security\.current_role_rank\(\), 0\) < 6/g) || []).length).toBe(2)
  expect(m).toContain("revoke all on function security.admission_cohort_v1(jsonb) from public, anon, authenticated, service_role;")
  expect(m).toContain("'diagnostics.cohort_max'")
  // an operator read only: no catalogue or queue table is written
  expect(m).not.toMatch(/\b(insert into|update|delete from)\s+(catalogue|pipeline\.(admit_ready_items|d74_|pilot_write))/i)
  // never a quote, page text or value in the cohort result
  const cohort = m.slice(m.indexOf('create or replace function security.admission_cohort_v1'), m.indexOf('$c$;'))
  expect(cohort).not.toMatch(/'quote'|'value'|pc\.quote|pr\.quote/)
  // each first failed check has its own plain reason, in order
  for (const w of ['receipt not yet validated', 'proof row not found', 'waiting for its page proof', 'proof has no course', 'queued, never offered yet',
    "writer made no decision for this page in the job''s recent batches", 'writer decided other rows of this page, not this row', 'this row was decided for another course',
    'decided for this course without a receipt']) expect(cohort, w).toContain(w)
  // the D74 build key does not move
  expect(m).toContain("raise exception 's1950: the D74 build key moved")
})

test('the screen: a search freezes its window, Next moves by the last row shown, export takes the whole cohort', () => {
  const v = read('src/ui-v1/AdmissionDiagnosticsView.jsx')
  expect(v).toContain('after_at:cur.at,after_trace:cur.trace')
  expect(v).toContain('if(!w)setWin({from:data.from,until:data.until})')
  expect(v).toContain("save('admission-cohort.json'")
  expect(v).toContain("view:'cohort'")
  expect(v).not.toContain('offset:f.offset+page})')
})

const LIST1 = { view: 'list', total: 3, from: '2026-12-07T01:00:00Z', until: '2026-12-14T01:00:00Z', limit: 2,
  rows: [{ trace: 'ar:3', writer: 'fast', field: 'intakes', queued_code: 'Q1', state: 'held', reason: 'NO_ROW_OFFERED', owner: 'S1-Build', attempts: 1, at: '2026-12-14T00:00:00Z' },
    { trace: 'ar:2', writer: 'fast', field: 'intakes', queued_code: 'Q1', state: 'held', reason: 'NO_ROW_OFFERED', owner: 'S1-Build', attempts: 1, at: '2026-12-14T00:00:00Z' }] }
const LIST2 = { ...LIST1, rows: [{ trace: 'ar:1', writer: 'fast', field: 'intakes', queued_code: 'Q2', state: 'held', reason: 'NO_ROW_OFFERED', owner: 'S1-Build', attempts: 3, at: '2026-12-13T23:00:00Z' }] }
const COHORT = { view: 'cohort', size: 3, limit: 200, repeated: 1, next_after_id: 3, filters: { field: 'intakes', reason: 'NO_ROW_OFFERED' },
  by_first_failed: { offer: 2, identity: 1 },
  by_why: [{ first_failed: 'offer', why: 'writer decided other rows of this page, not this row', count: 2, repeated: 1, example: 'ar:1' },
    { first_failed: 'identity', why: 'this row was decided for another course', count: 1, repeated: 0, example: 'ar:3' }] }

test('browser: Next sends the frozen window and the last row shown; Trace cohort shows where each key stopped', async ({ page }) => {
  const asked = []
  await mockAdmin(page, { rank: 6 })
  await page.route('**/rest/v1/rpc/admin_course_delivery_v1', async (route) => {
    const body = JSON.parse(route.request().postData() || '{}')
    if (body.p_section !== 'diagnostics') return route.fallback()
    const a = body.p_args || {}
    asked.push(a)
    const out = a.view === 'summary' ? { view: 'summary', as_of: '2026-12-14T01:00:00Z', release: {}, unresolved: 0, page_size: 2, sources: [], classes: [] }
      : a.view === 'cohort' ? COHORT : a.after_trace ? LIST2 : LIST1
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(out) })
  })
  await page.goto('/#coverage')
  const panel = page.locator('[data-admission-diagnostics]')
  await expect(panel.locator('[data-diag-list] tr[data-trace="ar:2"]')).toBeVisible()
  await panel.getByRole('button', { name: 'Next' }).click()
  await expect(panel.locator('[data-diag-list] tr[data-trace="ar:1"]')).toBeVisible()
  const next = asked.filter((a) => a.view === 'list').at(-1)
  expect(next).toMatchObject({ from: LIST1.from, until: LIST1.until, after_at: '2026-12-14T00:00:00Z', after_trace: 'ar:2' })
  expect(next.offset).toBeUndefined()
  await panel.getByRole('button', { name: 'Trace cohort' }).click()
  await expect(panel.locator('[data-diag-cohort-why] tr[data-first-failed="offer"]')).toContainText('writer decided other rows of this page, not this row')
  await expect(panel.locator('[data-diag-cohort-why] tr[data-first-failed="identity"]')).toContainText('this row was decided for another course')
  expect(asked.find((a) => a.view === 'cohort')).toMatchObject({ view: 'cohort', from: LIST1.from, until: LIST1.until })
})

test('release 2: guarded replace of the release 1 cohort; a sibling decision says how it was decided; an unoffered key says what it waits on', () => {
  const m = read('supabase/migrations/20261217060000_cf247_s1950_r2_admission_cohort_signals.sql')
  expect(m).toMatch(/^-- Replaces: security\.admission_cohort_v1 \(prosrc md5 fb8b2a1229bb20d22e4101a8de7ea9d8/m)
  expect(m).toMatch(/^-- Retires: nothing\./m)
  expect(m).toContain("if v is distinct from 'fb8b2a1229bb20d22e4101a8de7ea9d8' then raise exception")
  expect(m).toContain("'this row was decided for another course: ' || coalesce(k.other_reason, 'no reason')")
  for (const w of ['queued, never offered: its job has an open page-proof claim', 'queued, never offered: not due until its next time', 'queued, never offered: due, not yet reached']) expect(m).toContain(w)
  expect(m).toContain("'oldest_unoffered_s'")
  expect(m).toContain('coalesce(security.current_role_rank(), 0) < 6')
  expect(m).not.toMatch(/\b(insert into|update|delete from)\s+(catalogue|pipeline\.)/i)
})

test('release 3: guarded replace of release 2; an unoffered key names the tick selection condition that keeps it from being picked', () => {
  const m = read('supabase/migrations/20261217070000_cf247_s1950_r3_admission_cohort_not_picked.sql')
  expect(m).toMatch(/^-- Replaces: security\.admission_cohort_v1 \(prosrc md5 66cb4dc5161998fed095ce9e2f87f257/m)
  expect(m).toMatch(/^-- Retires: nothing\./m)
  expect(m).toContain("if v is distinct from '66cb4dc5161998fed095ce9e2f87f257' then raise exception")
  for (const w of ['university not active', "country not in the engine''s country list", 'provider type outside the fast path', 'university paused on Engine control',
    'security.d74_write_stop_v1(s.provider_id, s.field, s.reporting_year)', "'queued, never offered: never picked: ' || k.not_picked"]) expect(m, w).toContain(w)
  expect(m).toContain("security.toolset_setting('pipeline', 'd74.countries')")
  expect(m).not.toMatch(/\b(insert into|update|delete from)\s+(catalogue|pipeline\.)/i)
})

test('release 4: guarded replace of release 3; reporting year first; a key passing every recorded condition says rank, slots and time cannot be told apart', () => {
  const m = read('supabase/migrations/20261217090000_cf247_s1950_r4_admission_cohort_year_time.sql')
  expect(m).toMatch(/^-- Replaces: security\.admission_cohort_v1 \(prosrc md5 665d197663872294e967704b5e0757d0/m)
  expect(m).toContain("if v is distinct from '665d197663872294e967704b5e0757d0' then raise exception")
  expect(m).toContain("when s.reporting_year is distinct from security.d74_reporting_year_v1()")
  expect(m).toContain('cannot be told apart from stored records')
  expect(m).toContain('security.admit_job_expected_seconds_v1(s.job_id, s.field, s.reporting_year)')
  expect(m).not.toMatch(/\b(insert into|update|delete from)\s+(catalogue|pipeline\.)/i)
})

test('release 5: guarded replace of release 4; entry keep events of s1953 are counted and listed without values', () => {
  const m = read('supabase/migrations/20261217110000_cf247_s1950_r5_admission_effects.sql')
  expect(m).toMatch(/^-- Replaces: security\.admission_cohort_v1 \(prosrc md5 da2f168229e427c9ceebc7812a5db934/m)
  expect(m).toContain("if v is distinct from 'da2f168229e427c9ceebc7812a5db934' then raise exception")
  expect(m).toContain("if v_args->>'kind' = 'entry_keeps' then")
  expect(m).toContain("e.area = 'entry_matrix' and e.action = 'keep_last_approved'")
  // the access check runs before the new kind
  expect(m.indexOf("Access to admission diagnostics is not permitted")).toBeLessThan(m.indexOf("if v_args->>'kind' = 'entry_keeps' then"))
  expect(m).not.toMatch(/'min_value'|'quote'/)
  expect(m).not.toMatch(/\b(insert into|update|delete from)\s+(catalogue|pipeline\.)/i)
})
