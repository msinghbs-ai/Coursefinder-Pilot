// Guards: COORD-S1 release 62 UI-OnDemandRunNow (Platform Admin approval by name, 20 Dec 2026 about 11:20 AEDT; S2-Build #3972, Pilot #2396; release 66
// item 4): the Run now card on Admission › Data delivery: hidden below rank 4; at rank 4 only the stored-only steps are offered and the run sends no
// reason; at rank 6 the fetch and AI steps are offered too; the result shows one row per field with reasons as words, live (by_university) or settled.
import { test, expect } from '@playwright/test'

const PREVIEW = { stored_only: true, available_steps: ['read', 'admit', 'validate', 'publish', 'fetch', 'uniscout'], universities: [{ provider_id: 'p-a', name: 'Test University', action: 'runs' }] }
const FIELDS = {
  fees: { admitted: 0, unchanged: 0, failed: 0, held_by_reason: { NOT_ACTIVE: 12 }, receipts: [], state: 'running' },
  intakes: { admitted: 2, unchanged: 3, failed: 1, held_by_reason: { layer4: 1 }, receipts: [{ receipt_id: 'aaaaaaaa-0000-4000-8000-000000000001' }], state: 'running' },
  links: { admitted: 0, unchanged: 0, failed: 0, held_by_reason: { 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE': 12 }, receipts: [], state: 'running' },
}

async function setup(page, rank) {
  const { mockAdmin } = await import('./support/admin-mock.mjs')
  await mockAdmin(page, { rank })
  const calls = []
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_provider_pick_v1', route => {
    const b = route.request().postDataJSON() || {}
    return route.fulfill({ json: b.p_ids ? { named: [{ id: 'p-a', name: 'Test University', country: 'AU' }] } : { found: [{ id: 'p-a', name: 'Test University', country: 'AU' }] } })
  })
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_ondemand_run_v1', route => {
    const b = route.request().postDataJSON() || {}; calls.push(b)
    return route.fulfill({ json: b.p_mode === 'run' ? { request: 'req-1', state: 'running', refused: [] } : { ...PREVIEW, can_run: true } })
  })
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_ondemand_requests_v1', route => route.fulfill({ json: { requests: [{
    request: 'req-1', state: 'running', requested_at: '2026-12-20T02:00:00Z', runs: [], result: null,
    by_university: [{ provider_id: 'p-a', name: 'Test University', run_id: 'run-1', fields: FIELDS }] }] } }))
  return calls
}

async function chooseUniversity(page) {
  const card = page.locator('[data-run-now-card]')
  await card.locator('[data-provider-picker] input[type="search"]').fill('Test')
  await card.getByRole('option', { name: /Test University/ }).click()
  await card.locator('[data-run-now-preview-btn]').click()
  return card
}

test('rank 3: no Run now card', async ({ page }) => {
  await setup(page, 3)
  await page.goto('/#data-delivery')
  await expect(page.locator('[data-operations-progress]')).toBeVisible()
  await expect(page.locator('[data-run-now-card]')).toHaveCount(0)
})

test('rank 4: only the stored-only steps; Run sends no reason; the live result has one row per field', async ({ page }) => {
  const calls = await setup(page, 4)
  await page.goto('/#data-delivery')
  const card = await chooseUniversity(page)
  await expect(card.locator('[data-run-now-step]')).toHaveCount(4)
  expect(await card.locator('[data-run-now-step]').evaluateAll(els => els.map(e => e.getAttribute('data-run-now-step')))).toEqual(['read', 'admit', 'validate', 'publish'])
  await card.locator('[data-run-now-run-btn]').click()
  const run = calls.find(c => c.p_mode === 'run')
  expect(run).toBeTruthy()
  expect(Object.keys(run)).not.toContain('p_reason')
  expect(run.p_steps).toEqual(['read', 'admit', 'validate', 'publish'])
  const table = card.locator('[data-run-now-fields]')
  await expect(table.locator('tbody tr')).toHaveCount(3)
  await expect(table).toContainText('Intakes')
  await expect(table).toContainText(/field not on container route: 12/i)
  await expect(table).toContainText(/Not active: 12/)
})

test('rank 6: the fetch and AI steps are offered too', async ({ page }) => {
  await setup(page, 6)
  await page.goto('/#data-delivery')
  const card = await chooseUniversity(page)
  await expect(card.locator('[data-run-now-step="fetch"]')).toHaveCount(1)
  await expect(card.locator('[data-run-now-step="uniscout"]')).toHaveCount(1)
})
