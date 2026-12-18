// Guards: CF-247 s2050 UI-ReaderGateMaintenance MAINT-08 shared module drafts (Platform Admin approval admin #3498; PC-V743-ACCEPT-2352 #3722): every service field row is shown, including the intakes and deadline rows of one module draft, with the fields that draft serves; the totals count field rows and distinct drafts; a shared or conflicting review ID is never selectable, also in a field-filtered view (which reads the all-fields review and selects nothing without it); a healthy independent draft stays selectable; stale or tampered selections select nothing
// Desktop project (chromium-desktop). Mocked admin (tests/uat/support/admin-mock.mjs); nothing reaches a real backend.
import { test, expect } from '@playwright/test'
import { mockAdmin } from './support/admin-mock.mjs'
import { reviewSelection } from '../../src/lib/review-selection.js'

const URL = '/#layer-2-discovery?tab=maintenance'
const P1 = '11111111-1111-1111-1111-111111111111', P2 = '22222222-2222-2222-2222-222222222222'
const MEMBERS = { cohorts: [{ cohort: 'AU53', members: 2 }], members: [
  { code: 'AAA111A', scheme: 'cricos', provider_id: P1, provider_name: 'Alpha University', match_state: 'matched' },
  { code: 'BBB222B', scheme: 'cricos', provider_id: P2, provider_name: 'Beta University', match_state: 'matched' }] }
const row = (pid, code, name, field, v = 7) => ({ code, provider_id: pid, provider: name, field, year: 2027, keys: 10, resolved: 4, draftable_open: 2, state: 'configuration_gap',
  last_checked: '2026-12-17T12:00:00Z', module_active_version: v, rules: { provider: 3, global: 5 }, open_by_category: {} })
const FUTURE = Date.now() + 86_400_000
const prow = (pid, code, field, module, id, draftDigest = 'd8', extra = {}) => ({ id, provider_id: pid, field, code, year: 2027, cohort: 'AU53', module,
  active: { version: 7, digest: 'a7' }, draft: { version: 8, state: 'qualified', parent: 'a7', digest: draftDigest, author: 'cron', reason: 'term phrase', diff: [{ path: 'terms', before: 1, after: 2 }] },
  qualification: { state: 'passed', id: '9', reviewer: 'reviewer@x', digest: draftDigest, image: 'img', gate: 'g', dependencies: 'dep', review_id: id, expires_ms: FUTURE },
  image: 'img', gate: 'g', dependencies: 'dep', guard: 'clear', descendants: 'clear', blocked: false, locked: false, paused: false, reviewable: true, ...extra })
const SHARED = `${P1}:intakes:8`, HEALTHY = `${P2}:fees:8`, CONFLICT = `${P1}:english:8`
const ALL_ROWS = [
  prow(P1, 'AAA111A', 'intakes', 'intakes', SHARED), prow(P1, 'AAA111A', 'deadline', 'intakes', SHARED),  // one intakes-module draft, two fields
  prow(P2, 'BBB222B', 'fees', 'fees', HEALTHY),                                                           // healthy independent control
  prow(P1, 'AAA111A', 'english', 'english', CONFLICT, 'd8'), prow(P1, 'AAA111A', 'fees', 'fees', CONFLICT, 'other')]  // one ID, two different drafts
const SUMMARY_ALL = { cohort: 'AU53', year: 2027, members: MEMBERS.members, members_total: 2, members_matched: 2, unclassified_open: 0, computed_at: '2026-12-17T13:00:00Z',
  rows: [row(P1, 'AAA111A', 'Alpha University', 'intakes'), row(P1, 'AAA111A', 'Alpha University', 'deadline'), row(P2, 'BBB222B', 'Beta University', 'fees'),
         row(P1, 'AAA111A', 'Alpha University', 'english'), row(P1, 'AAA111A', 'Alpha University', 'fees')] }
const panelFor = (field) => ({ scope: { cohort: 'AU53', provider: '', field: field || '', year: 2027 }, snapshot: `snap-${field || 'all'}`, image: 'img',
  rows: ALL_ROWS.filter(r => !field || r.field === field) })
const summaryFor = (field) => ({ ...SUMMARY_ALL, rows: SUMMARY_ALL.rows.filter(r => !field || r.field === field) })

async function open(page) {
  await mockAdmin(page)
  const sent = []
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_reader_gate_maintenance_members_v1', r => r.fulfill({ json: MEMBERS }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_reader_gate_maintenance_v1', r => r.fulfill({ json: summaryFor(r.request().postDataJSON()?.p_field) }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_reader_gate_review_v1', r => r.fulfill({ json: panelFor(r.request().postDataJSON()?.p_field) }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_reader_gate_review_activate_v1', r => { sent.push(r.request().postDataJSON()); return r.fulfill({ json: { count: 1, activated: [] } }) })
  await page.goto(URL)
  await expect(page.locator('[data-rgm-review-rows]')).toBeVisible({ timeout: 20_000 })
  return sent
}

test.describe('Configuration Review, shared module drafts (MAINT-08, s2050)', () => {
  test('all fields: every service row shown, shared fields named, totals agree, only the healthy draft can be ticked', async ({ page }) => {
    const sent = await open(page)
    await expect(page.locator('[data-rgm-review-row]')).toHaveCount(5)
    await expect(page.locator('[data-rgm-review-snapshot]')).toContainText('5 field rows · 3 distinct drafts · 1 selectable')
    await expect(page.locator('[data-rgm-review-not-shown]')).toHaveCount(0)
    for (const f of ['intakes', 'deadline']) {
      const r = page.locator(`[data-rgm-review-row="AAA111A:${f}"]`)
      await expect(r.locator('[data-rgm-review-fields]')).toContainText('deadline, intakes')
      await expect(r).toContainText('v7'); await expect(r).toContainText('v8')
      await expect(r).toContainText('Shared by several fields')
      await expect(r.locator('input[type=checkbox]')).toHaveCount(0)
    }
    for (const f of ['english', 'fees']) {
      const r = page.locator(`[data-rgm-review-row="AAA111A:${f}"]`)
      await expect(r).toContainText('Conflicting review identity'); await expect(r.locator('input[type=checkbox]')).toHaveCount(0)
    }
    await page.locator('[data-rgm-review-row="BBB222B:fees"] input[type=checkbox]').check()
    await page.locator('[data-rgm-review-reason]').fill('reviewed')
    await page.locator('[data-rgm-review-activate]').click()
    await expect(page.locator('[data-rgm-review-result]')).toBeVisible()
    expect(sent).toHaveLength(1)
    expect(sent[0].p_review_ids).toEqual([HEALTHY])
  })

  test('intakes filter: the shared draft stays unselectable, with its fields from the all-fields review', async ({ page }) => {
    await open(page)
    await page.locator('[data-rgm-field]').selectOption('intakes')
    const r = page.locator('[data-rgm-review-row="AAA111A:intakes"]')
    await expect(r).toBeVisible()
    await expect(page.locator('[data-rgm-review-row]')).toHaveCount(1)
    await expect(r.locator('[data-rgm-review-fields]')).toContainText('deadline, intakes')
    await expect(r).toContainText('Shared by several fields')
    await expect(r.locator('input[type=checkbox]')).toHaveCount(0)
    await expect(page.locator('[data-rgm-review-snapshot]')).toContainText('1 field row · 1 distinct draft · 0 selectable')
  })
})

test('selector: shared, conflicting and filtered-without-all-fields rows are never selected; the healthy control and its token stand', () => {
  const members = MEMBERS.members, now = Date.now()
  const scope = { cohort: 'AU53', provider: '', field: '', year: 2027, seq: 1 }
  const panel = { ...panelFor(''), scope }
  const base = reviewSelection({ d: SUMMARY_ALL, members, scope, panel, now })
  const by = (code, field) => base.rows.find(x => x.row.code === code && x.row.field === field)
  expect(base.rows).toHaveLength(5)
  expect(by('AAA111A', 'intakes')).toMatchObject({ reason: 'shared_draft', token: null, fieldsOfDraft: ['deadline', 'intakes'] })
  expect(by('AAA111A', 'deadline')).toMatchObject({ reason: 'shared_draft', token: null })
  expect(by('AAA111A', 'english').reason).toBe('conflicting_review')
  expect(by('AAA111A', 'fees').reason).toBe('conflicting_review')
  const token = by('BBB222B', 'fees').token
  expect(token).toBeTruthy()
  expect(reviewSelection({ d: SUMMARY_ALL, members, scope, panel, now, selected: [token] }).reviewIds).toEqual([HEALTHY])
  // stale and tampered selections select nothing
  expect(reviewSelection({ d: SUMMARY_ALL, members, scope: { ...scope, seq: 2 }, panel, now, selected: [token] }).reviewIds).toEqual([])
  expect(reviewSelection({ d: SUMMARY_ALL, members, scope, panel, now, selected: ['forged', SHARED] }).reviewIds).toEqual([])
  // a field-filtered view: unique in its own snapshot, shared in the all-fields review
  const fscope = { ...scope, field: 'intakes' }, fpanel = { ...panelFor('intakes'), scope: fscope }, fd = summaryFor('intakes')
  const shared = new Map([[SHARED, ALL_ROWS.filter(r => r.id === SHARED)], [HEALTHY, [ALL_ROWS[2]]]])
  expect(reviewSelection({ d: fd, members, scope: fscope, panel: fpanel, now, sharedFields: shared }).rows[0]).toMatchObject({ reason: 'shared_draft', token: null })
  expect(reviewSelection({ d: fd, members, scope: fscope, panel: fpanel, now }).rows[0]).toMatchObject({ reason: 'filtered_view', token: null })
  // CF-247 s2057: the filtered healthy control is shown for inspection only; it is selected from the all-fields review
  const hscope = { ...scope, field: 'fees' }, hpanel = { scope: hscope, snapshot: 's', image: 'img', rows: [ALL_ROWS[2]] }
  const hd = { ...SUMMARY_ALL, rows: [SUMMARY_ALL.rows[2]] }
  expect(reviewSelection({ d: hd, members, scope: hscope, panel: hpanel, now, sharedFields: shared }).rows[0]).toMatchObject({ reason: 'filtered_view', token: null })
})
