// Guards: CF-247 s2003 UI-ReaderGateMaintenance part 1 (v7.4.3 MAINT-08, Platform Admin approval admin #3498): Layer 2/3 › Reader & gate maintenance shows each cohort university field by field with the first failed stage of every open key, its owner and how many configuration could address; the cohorts and members come from the database; a failed whole-cohort summary never hides a university, which can still be read on its own; the screen only reads
// Desktop project (chromium-desktop). Mocked admin (tests/uat/support/admin-mock.mjs); nothing reaches a real backend.
import { test, expect } from '@playwright/test'
import { mockAdmin } from './support/admin-mock.mjs'

const URL = '/#layer-2-discovery?tab=maintenance'
const P1 = '11111111-1111-1111-1111-111111111111', P2 = '22222222-2222-2222-2222-222222222222'
const MEMBERS = { cohorts: [{ cohort: 'AU53', members: 3 }], members: [
  { code: 'AAA111A', scheme: 'cricos', provider_id: P1, provider_name: 'Alpha University', match_state: 'matched' },
  { code: 'BBB222B', scheme: 'cricos', provider_id: P2, provider_name: 'Beta University', match_state: 'matched' },
  { code: 'CCC333C', scheme: 'cricos', provider_id: null, provider_name: null, match_state: 'missing' }] }
const row = (pid, code, name, field, extra = {}) => ({ code, provider_id: pid, provider: name, field, year: 2027, keys: 10, resolved: 4, draftable_open: 2, state: 'configuration_gap',
  last_checked: '2026-12-17T12:00:00Z', module_active_version: 7, rules: { provider: 3, global: 5 },
  open_by_category: { reader_interpretation: { open: 2, owner: 'configuration (reader rules or mapping)' }, identity_conflict: { open: 4, owner: 'identity (link binding)' } }, ...extra })
const SUMMARY = { cohort: 'AU53', year: 2027, members: MEMBERS.members, members_total: 3, members_matched: 2, unclassified_open: 0, computed_at: '2026-12-17T13:00:00Z',
  rows: [row(P1, 'AAA111A', 'Alpha University', 'intakes'), row(P1, 'AAA111A', 'Alpha University', 'english', { state: 'complete', draftable_open: 0, resolved: 10, open_by_category: {} }),
         row(P2, 'BBB222B', 'Beta University', 'intakes', { state: 'blocked_elsewhere', draftable_open: 0 })] }

async function open(page, { summaryFails = false } = {}) {
  await mockAdmin(page)
  const calls = []
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_reader_gate_maintenance_members_v1', r => r.fulfill({ json: MEMBERS }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_reader_gate_maintenance_v1', r => {
    const b = r.request().postDataJSON?.() || {}; calls.push(b)
    if (b.p_provider) return r.fulfill({ json: { ...SUMMARY, rows: SUMMARY.rows.filter(x => x.provider_id === b.p_provider) } })
    if (summaryFails) return r.fulfill({ status: 500, json: { message: 'canceling statement due to statement timeout' } })
    return r.fulfill({ json: SUMMARY })
  })
  await page.goto(URL)
  await expect(page.locator('[data-testid="reader-gate-maintenance"]')).toBeVisible({ timeout: 20_000 })
  return calls
}

test.describe('Reader & gate maintenance', () => {
  test('each university field by field: state, open keys by first failed stage with owner, what configuration could address', async ({ page }) => {
    await open(page)
    await expect(page.locator('[data-rgm-row]')).toHaveCount(3)
    const r = page.locator('[data-rgm-row="AAA111A:intakes"]')
    await expect(r).toContainText('Configuration gap')
    await expect(r).toContainText('Reader interpretation: 2')
    await expect(r).toContainText('identity (link binding)')
    await expect(r).toContainText('4 of 10')
    await expect(r).toContainText('v7')
    await expect(page.locator('[data-rgm-row="AAA111A:english"]')).toContainText('Complete')
    await expect(page.locator('[data-rgm-summary]')).toContainText('2 of 3 universities matched')
    await expect(page.locator('[data-rgm-unmatched]')).toContainText('CCC333C (missing)')
  })

  test('the cohorts and members come from the database; an unmatched member cannot be picked', async ({ page }) => {
    await open(page)
    await expect(page.locator('[data-rgm-provider] option')).toHaveCount(4)
    await expect(page.locator('[data-rgm-provider] option', { hasText: 'CCC333C' })).toHaveAttribute('disabled', '')
  })

  test('a failed whole-cohort summary never hides a university: picking one reads it alone', async ({ page }) => {
    const calls = await open(page, { summaryFails: true })
    await expect(page.locator('[role="alert"]')).toContainText('Pick one university to read it on its own')
    await page.locator('[data-rgm-provider]').selectOption(P2)
    await expect(page.locator('[data-rgm-row="BBB222B:intakes"]')).toBeVisible()
    await expect(page.locator('[data-rgm-row]')).toHaveCount(1)
    expect(calls.some(b => b.p_provider === P2)).toBe(true)
  })

  test('the screen only reads: it calls no setter (the one write is the s2032 grouped review activation)', async () => {
    const fs = await import('node:fs')
    const src = fs.readFileSync('src/ReaderGateMaintenance.jsx', 'utf8').replace(/admin_reader_gate_review_activate_v1/g, '')
    expect(src).not.toMatch(/reader_rule_set|_set_v1|_apply_v1|_activate|_approve/)
  })
})
