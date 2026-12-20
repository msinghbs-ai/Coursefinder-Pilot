// Guards: S3-Build QA-1 20 Dec 2026 16:08 ("lost request IDs on first status failure") and 15:09 items 3 and 4, on COORD-S1 releases 62 and 69 §7
// (Run now) and UI-11 to UI-18 (Admit now): the request the server starts is kept at once, so a failed first status read never loses it or lets a second
// press start another; the scope stays locked while it is unsettled; the status read alone is retried; a reply for another request is dropped; a
// count the server does not give is shown as not known, never zero; a course-only Admit now says the fresh read and its fee admission cover the university.
import { test, expect } from '@playwright/test'

const RPC = 'https://example.supabase.co/rest/v1/rpc/'
const UNI = { id: 'p-a', name: 'Test University', country: 'AU' }
const fail = route => route.fulfill({ status: 500, json: { message: 'status read failed', code: 'XX000' } })

async function base(page, rank = 4) {
  const { mockAdmin } = await import('./support/admin-mock.mjs')
  await mockAdmin(page, { rank })
  await page.route(`${RPC}admin_provider_pick_v1`, route => {
    const b = route.request().postDataJSON() || {}
    return route.fulfill({ json: b.p_ids ? { named: b.p_ids.map(id => ({ ...UNI, id })) } : { found: [UNI] } })
  })
}

// Run now: start A; A's first status read fails, later reads settle it; B's first read answers with A's request (dropped), its second with B
async function runNowServer(page) {
  const starts = [], lookups = []
  await page.route(`${RPC}admin_ondemand_run_v1`, route => {
    const b = route.request().postDataJSON() || {}
    if (b.p_mode !== 'run') return route.fulfill({ json: { available_steps: ['read', 'admit', 'validate', 'publish'], can_run: true, universities: [{ provider_id: b.p_scope?.provider_ids?.[0], action: 'starts a run' }] } })
    starts.push(b)
    return route.fulfill({ json: { request: starts.length === 1 ? 'req-A' : 'req-B', state: 'running', refused: [] } })
  })
  await page.route(`${RPC}admin_ondemand_requests_v1`, route => {
    const id = (route.request().postDataJSON() || {}).p_request; lookups.push(id)
    const n = lookups.filter(x => x === id).length
    if (id === 'req-A' && n === 1) return fail(route)
    if (id === 'req-B' && n === 1) return route.fulfill({ json: { requests: [{ request: 'req-A', state: 'closed', runs: [], refused: [] }] } })
    return route.fulfill({ json: { requests: [{ request: id, state: 'closed', runs: [], refused: [], result: { fields: { fees: { admitted: 1, held_by_reason: { NOT_ACTIVE: null }, receipts: [] } } } }] } })
  })
  return { starts, lookups }
}

// Admit now: the same story through admin_basic_admit_now_v1 and admit_now_status_v1
async function admitNowServer(page) {
  const starts = [], lookups = []
  await page.route(`${RPC}admin_basic_admit_now_v1`, route => {
    starts.push(route.request().postDataJSON() || {})
    return route.fulfill({ json: { request_id: starts.length === 1 ? 'adm-A' : 'adm-B', state: 'running', refused: [] } })
  })
  await page.route(`${RPC}admit_now_status_v1`, route => {
    const id = (route.request().postDataJSON() || {}).p_request; lookups.push(id)
    const n = lookups.filter(x => x === id).length
    if (id === 'adm-A' && n === 1) return fail(route)
    if (id === 'adm-B' && n === 1) return route.fulfill({ json: { found: true, request_id: 'adm-A', state: 'done', universities: [] } })
    return route.fulfill({ json: { found: true, request_id: id, state: 'done', universities: [{ provider_id: 'p-a', name: 'Test University', courses: 3, state: 'done', receipts: 2,
      fees: { read: 3, filled: 1, replaced: 0, unchanged: 1, failed: 0, held: { NOT_ACTIVE: null, PERIOD_NOT_PRINTED_OR_PINNED: 1 } } }] } })
  })
  return { starts, lookups }
}

test('Data delivery › Run now, rank 4: a failed first status read keeps request A, one start only, the scope locked; retry settles it; a late A reply never replaces B', async ({ page }) => {
  await base(page); const { starts, lookups } = await runNowServer(page)
  await page.goto('/#data-delivery')
  const card = page.locator('[data-run-now-card]')
  await card.locator('[data-provider-picker] input[type="search"]').fill('Test')
  await card.getByRole('option', { name: /Test University/ }).click()
  await card.locator('[data-run-now-preview-btn]').click()
  await card.locator('[data-run-now-run-btn]').click()
  await expect(card.locator('[data-run-now-status-error]')).toContainText('req-A')
  await expect(card.locator('[data-run-now-result="req-A"]')).toBeVisible()
  await expect(card.locator('[data-run-now-run-btn]')).toBeDisabled()
  await expect(card.locator('[data-run-now-scope-lock]')).toHaveAttribute('disabled', '')
  await expect(card.locator('[data-provider-picker] input[type="search"]')).toBeDisabled()
  await card.locator('[data-run-now-run-btn]').click({ force: true })
  expect(starts).toHaveLength(1)
  await card.locator('[data-run-now-status-retry]').click()
  await expect(card.locator('[data-run-now-result="req-A"]')).toHaveAttribute('data-run-now-state', 'closed')
  await expect(card.locator('[data-run-now-status-error]')).toHaveCount(0)
  await expect(card.locator('[data-run-now-fields]')).toContainText('count not known')
  expect(lookups.filter(x => x === 'req-A').length).toBeGreaterThanOrEqual(2)
  expect(new Set(lookups)).toEqual(new Set(['req-A']))
  // B: its first read answers for A, which is dropped; B stays on screen
  await card.locator('[data-run-now-new]').click()
  await card.locator('[data-run-now-preview-btn]').click()
  await card.locator('[data-run-now-run-btn]').click()
  await expect(card.locator('[data-run-now-result="req-B"]')).toBeVisible()
  await expect(card.locator('[data-run-now-result="req-A"]')).toHaveCount(0)
  expect(starts).toHaveLength(2)
})

test('Data delivery › Admit now, rank 4: a failed first status read keeps request A, one start only, the choice locked; retry settles it; a late A reply never replaces B', async ({ page }) => {
  await base(page); const { starts, lookups } = await admitNowServer(page)
  await page.goto('/#data-delivery')
  const card = page.locator('[data-admit-now-card]')
  await card.locator('[data-provider-picker] input[type="search"]').fill('Test')
  await card.getByRole('option', { name: /Test University/ }).click()
  await card.locator('[data-admit-now-btn]').click()
  await expect(card.locator('[data-admit-now-status-error]')).toContainText('adm-A')
  await expect(card.locator('[data-admit-now-result="adm-A"]')).toBeVisible()
  await expect(card.locator('[data-admit-now-btn]')).toBeDisabled()
  await expect(card.locator('[data-admit-now-scope]')).toHaveAttribute('disabled', '')
  await expect(card.locator('[data-admit-now-scope] input[type="radio"]').first()).toBeDisabled()
  await card.locator('[data-admit-now-btn]').click({ force: true })
  expect(starts).toHaveLength(1)
  await card.locator('[data-admit-now-status-retry]').click()
  await expect(card.locator('[data-admit-now-result="adm-A"]')).toHaveAttribute('data-admit-now-state', 'done')
  await expect(card.locator('[data-admit-now-held="unknown"]')).toContainText('count not known')
  await expect(card.locator('[data-admit-now-university-line]')).toContainText('2 receipts for the university')
  expect(new Set(lookups)).toEqual(new Set(['adm-A']))
  await card.getByRole('button', { name: 'New request' }).click()
  await card.locator('[data-admit-now-btn]').click()
  await expect(card.locator('[data-admit-now-result="adm-B"]')).toBeVisible()
  await expect(card.locator('[data-admit-now-result="adm-A"]')).toHaveCount(0)
  expect(starts).toHaveLength(2)
})

test('Admit now, chosen courses: the screen says the fresh read and what it admits cover the whole university', async ({ page }) => {
  await base(page); await admitNowServer(page)
  await page.goto('/#data-delivery')
  const card = page.locator('[data-admit-now-card]')
  await card.locator('[data-admit-now-courses]').check()
  await expect(card.locator('[data-admit-now-course-scope]')).toContainText('Links and intakes are written for the chosen courses only')
  await expect(card.locator('[data-admit-now-course-scope]')).toContainText('admitted for the university\'s other courses too')
})

test('Universities rows, rank 4: Run now and Admit now keep the started request when the first status read fails, and retry the status only', async ({ page }) => {
  await base(page); const run = await runNowServer(page); const adm = await admitNowServer(page)
  await page.goto('/#layer-2-discovery?tab=universities')
  const row = page.locator('[data-adapter-row]').first()
  const pid = await row.getAttribute('data-adapter-row')
  await row.locator(`[data-run-now-row="${pid}"]`).click()
  const rp = page.locator(`[data-run-now-row-panel="${pid}"]`)
  await expect(rp.locator('[data-run-now-run-btn]')).toBeEnabled()
  await rp.locator('[data-run-now-run-btn]').click()
  await expect(rp.locator('[data-run-now-status-error]')).toContainText('req-A')
  await expect(rp.locator('[data-run-now-run-btn]')).toBeDisabled()
  await rp.locator('[data-run-now-status-retry]').click()
  await expect(rp.locator('[data-run-now-result="req-A"]')).toHaveAttribute('data-run-now-state', 'closed')
  expect(run.starts).toHaveLength(1)
  await row.locator(`[data-admit-now-row="${pid}"]`).click()
  const ap = page.locator(`[data-admit-now-row-panel="${pid}"]`)
  await ap.locator('[data-admit-now-btn]').click()
  await expect(ap.locator('[data-admit-now-status-error]')).toContainText('adm-A')
  await expect(ap.locator('[data-admit-now-btn]')).toBeDisabled()
  await ap.locator('[data-admit-now-status-retry]').click()
  await expect(ap.locator('[data-admit-now-result="adm-A"]')).toHaveAttribute('data-admit-now-state', 'done')
  expect(adm.starts).toHaveLength(1)
  expect(new Set(adm.lookups)).toEqual(new Set(['adm-A']))
})
