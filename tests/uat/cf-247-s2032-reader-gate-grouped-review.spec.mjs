// Guards: CF-247 s2032 UI-ReaderGateMaintenance MAINT-08 grouped review (Platform Admin approval admin #3498; PC-V743-AU53-21 #3651 item 3): the screen shows the service's active and draft module state; only drafts the service marks reviewable and qualified (built on the active version, current build, unexpired, independent reviewer) can be ticked; failed, expired, own or stale drafts stay visible and unselectable; a selection is dropped on any scope, snapshot or proof change; activation sends only the snapshot and the selected review ids, and the service re-reads the snapshot and refuses the whole group on any change
// Desktop project (chromium-desktop). Mocked admin (tests/uat/support/admin-mock.mjs); nothing reaches a real backend.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { mockAdmin } from './support/admin-mock.mjs'
import { reviewSelection } from '../../src/lib/review-selection.js'

const URL = '/#layer-2-discovery?tab=maintenance'
const P1 = '11111111-1111-1111-1111-111111111111', P2 = '22222222-2222-2222-2222-222222222222'
const MEMBERS = { cohorts: [{ cohort: 'AU53', members: 2 }], members: [
  { code: 'AAA111A', scheme: 'cricos', provider_id: P1, provider_name: 'Alpha University', match_state: 'matched' },
  { code: 'BBB222B', scheme: 'cricos', provider_id: P2, provider_name: 'Beta University', match_state: 'matched' }] }
const row = (pid, code, name, field) => ({ code, provider_id: pid, provider: name, field, year: 2027, keys: 10, resolved: 4, draftable_open: 2, state: 'configuration_gap',
  last_checked: '2026-12-17T12:00:00Z', module_active_version: 7, rules: { provider: 3, global: 5 }, open_by_category: {} })
const SUMMARY = { cohort: 'AU53', year: 2027, members: MEMBERS.members, members_total: 2, members_matched: 2, unclassified_open: 0, computed_at: '2026-12-17T13:00:00Z',
  rows: [row(P1, 'AAA111A', 'Alpha University', 'fees'), row(P2, 'BBB222B', 'Beta University', 'fees')] }
const FUTURE = Date.now() + 86_400_000
const prow = (pid, code, extra = {}, q = {}) => ({ id: `${pid}:fees:8`, provider_id: pid, field: 'fees', code, year: 2027, cohort: 'AU53', module: 'fees',
  active: { version: 7, digest: 'a7' }, draft: { version: 8, state: 'qualified', parent: 'a7', digest: 'd8', author: 'cron', reason: 'period phrase', diff: [{ path: 'fee', before: 1, after: 2 }] },
  qualification: { state: 'passed', id: '9', reviewer: 'postgres', digest: 'd8', image: 'img', gate: 'mapping_module_qualification', dependencies: 'dep', review_id: `${pid}:fees:8`, expires_ms: FUTURE, ...q },
  image: 'img', gate: 'mapping_module_qualification', dependencies: 'dep', guard: 'clear', descendants: 'clear', blocked: false, locked: false, paused: false, reviewable: true, ...extra })
const PANEL = { scope: { cohort: 'AU53', provider: '', field: '', year: 2027 }, snapshot: 'snap0001', image: 'img',
  rows: [prow(P1, 'AAA111A'), prow(P2, 'BBB222B', { reviewable: false }, { state: 'failed' })] }

async function open(page, { activate } = {}) {
  await mockAdmin(page)
  const sent = []
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_reader_gate_maintenance_members_v1', r => r.fulfill({ json: MEMBERS }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_reader_gate_maintenance_v1', r => r.fulfill({ json: SUMMARY }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_reader_gate_review_v1', r => r.fulfill({ json: PANEL }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_reader_gate_review_activate_v1', r => { sent.push(r.request().postDataJSON()); return activate ? activate(r) : r.fulfill({ json: { count: 1, activated: [{ code: 'AAA111A', field: 'fees', version: 8, previous_version: 7 }] } }) })
  await page.goto(URL)
  await expect(page.locator('[data-rgm-review-rows]')).toBeVisible({ timeout: 20_000 })
  return sent
}

test.describe('Configuration Review, grouped (MAINT-08)', () => {
  test('active and draft state as the service gives it; a failed draft is shown and cannot be ticked', async ({ page }) => {
    await open(page)
    const a = page.locator('[data-rgm-review-row="AAA111A:fees"]'), b = page.locator('[data-rgm-review-row="BBB222B:fees"]')
    await expect(a).toContainText('v7'); await expect(a).toContainText('v8 qualified'); await expect(a).toContainText('fee')
    await expect(a.locator('input[type=checkbox]')).toHaveCount(1)
    await expect(b.locator('input[type=checkbox]')).toHaveCount(0)
    await expect(b).toContainText('Held')
    await expect(page.locator('[data-rgm-review-snapshot]')).toContainText('1 selectable')
  })

  test('activation sends only the snapshot and the selected review ids, with a reason', async ({ page }) => {
    const sent = await open(page)
    const btn = page.locator('[data-rgm-review-activate]')
    await expect(btn).toBeDisabled()
    await page.locator('[data-rgm-review-row="AAA111A:fees"] input[type=checkbox]').check()
    await expect(btn).toBeDisabled()
    await page.locator('[data-rgm-review-reason]').fill('reviewed with COORD')
    await btn.click()
    await expect(page.locator('[data-rgm-review-result]')).toContainText('Activated 1')
    expect(sent).toHaveLength(1)
    expect(sent[0]).toMatchObject({ p_cohort: 'AU53', p_snapshot: 'snap0001', p_review_ids: [`${P1}:fees:8`], p_reason: 'reviewed with COORD' })
  })

  test('a refused group shows the service refusal and changes nothing on screen', async ({ page }) => {
    await open(page, { activate: r => r.fulfill({ status: 400, json: { message: 'REVIEW_SNAPSHOT_CHANGED: the review changed after it was shown; read it again' } }) })
    await page.locator('[data-rgm-review-row="AAA111A:fees"] input[type=checkbox]').check()
    await page.locator('[data-rgm-review-reason]').fill('x')
    await page.locator('[data-rgm-review-activate]').click()
    await expect(page.locator('[data-rgm-review-result]')).toContainText('REVIEW_SNAPSHOT_CHANGED')
  })
})

test('the selection excludes failed, expired, own, stale and tampered reviews', () => {
  const members = MEMBERS.members, d = SUMMARY, scope = { ...PANEL.scope, seq: 1 }
  const panel = { ...PANEL, scope }, now = Date.now()
  const base = reviewSelection({ d, members, scope, panel, now })
  const token = base.rows.find(x => x.row.code === 'AAA111A').token
  expect(token).toBeTruthy()
  expect(reviewSelection({ d, members, scope, panel, now, selected: [token] }).reviewIds).toEqual([`${P1}:fees:8`])
  expect(base.rows.find(x => x.row.code === 'BBB222B').token).toBeNull()
  const variant = (f) => { const p = structuredClone(panel); f(p.rows[0]); return reviewSelection({ d, members, scope, panel: p, now, selected: [token] }).reviewIds }
  for (const f of [r => r.qualification.state = 'failed', r => r.qualification.expires_ms = now - 1, r => r.qualification.reviewer = 'cron',
                   r => r.draft.parent = 'other', r => r.paused = true, r => r.blocked = true, r => r.reviewable = false, r => r.qualification.image = 'old',
                   r => r.draft.diff = [{ path: 'fee', before: 1, after: 3 }]]) expect(variant(f)).toEqual([])
  expect(reviewSelection({ d, members, scope: { ...scope, seq: 2 }, panel, now, selected: [token] }).reviewIds).toEqual([])
  expect(reviewSelection({ d, members, scope, panel: { ...panel, snapshot: 'other' }, now, selected: [token] }).reviewIds).toEqual([])
  expect(reviewSelection({ d, members, scope, panel, now, selected: ['forged'] }).reviewIds).toEqual([])
})

test('the service re-reads the snapshot, refuses the whole group and activates only through the existing audited route', () => {
  const M = fs.readFileSync('supabase/migrations/20261217182900_cf247_s2032_reader_gate_grouped_review.sql', 'utf8')
  for (const s of ["'REVIEW_SNAPSHOT_CHANGED", "'REVIEW_SELECTION_REFUSED: a review is selected twice'", "is not reviewable", "is your own draft",
                   "a selected review is not in this snapshot", "security.mapping_module_activate_v1(", "pg_advisory_xact_lock(hashtext('cf247_s2032_reader_gate_review'))",
                   "security.maintenance_caller_ok_v1(4)", "coalesce(security.current_role_rank(), 0) < 6", "'maintenance.review_qualification_days'"]) expect(M).toContain(s)
  expect(M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')).not.toMatch(/drop |delete from|update pipeline\.|cron\.schedule|https?:\/\//i)
  expect(fs.readFileSync('src/lib/review-selection.js', 'utf8')).toContain('export function reviewSelection')
})
