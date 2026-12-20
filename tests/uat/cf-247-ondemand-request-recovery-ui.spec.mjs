// Guards: S3-Build QA-1 20 Dec 2026 16:08 ("lost request IDs on first status failure") and 15:09 items 3 and 4, on COORD-S1 releases 62 and 69 §7
// (Run now) and UI-11 to UI-18 (Admit now): the request the server starts is kept at once, so a failed first status read never loses it or lets a second
// press start another; the scope stays locked while it is unsettled; the status read alone is retried; a reply for another request is dropped; a
// count the server does not give is shown as not known, never zero; a course-only Admit now says the fresh read and its fee admission cover the university.
// QA-1 17:09 and 18:07 (COORD-S1 UI-20 item 2): a late reply never reopens a settled request; a Universities row keeps its unsettled request through
// Close; an absent or null held map is not known; the receipt figures follow release 81 (filled plus replaced) with the row's own university.
import { test, expect } from '@playwright/test'
import { asRole } from './support/role-fixtures.mjs'

const RPC = 'https://example.supabase.co/rest/v1/rpc/'
const UNI = { id: 'p-a', name: 'Test University', country: 'AU' }
const fail = route => route.fulfill({ status: 500, json: { message: 'status read failed', code: 'XX000' } })

async function base(page, rank = 4) {
  await asRole(page, rank)  // QA-1 17:09: the rank's own role (Pipeline Operator at 4), not a viewer with a rank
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

// Admit now: the same story through admin_basic_admit_now_v1 and admit_now_status_v1. QA-1 18:07 (release 81): a fees-only request of four courses,
// read 4, filled 1, replaced 1, unchanged 1, one counted hold and one unknown, has 2 receipts (filled plus replaced); the university is the row's own.
const FEES_81 = { read: 4, filled: 1, replaced: 1, unchanged: 1, failed: 0, held: { NOT_ACTIVE: null, PERIOD_NOT_PRINTED_OR_PINNED: 1 } }
async function admitNowServer(page, { uni = UNI, fees = FEES_81, receipts = 2, courses = 4 } = {}) {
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
    return route.fulfill({ json: { found: true, request_id: id, state: 'done', universities: [{ provider_id: uni.id, name: uni.name, courses, state: 'done', receipts, fees }] } })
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
  // QA-1 18:07: a fees-only case asks for fees only
  for (const f of ['links', 'intakes']) await card.locator(`[data-admit-now-field-option="${f}"] input`).uncheck()
  await card.locator('[data-admit-now-btn]').click()
  await expect(card.locator('[data-admit-now-status-error]')).toContainText('adm-A')
  expect(starts[0].p_request).toMatchObject({ universities: [UNI.id], fields: ['fees'] })
  await expect(card.locator('[data-admit-now-result="adm-A"]')).toBeVisible()
  await expect(card.locator('[data-admit-now-btn]')).toBeDisabled()
  await expect(card.locator('[data-admit-now-scope]')).toHaveAttribute('disabled', '')
  await expect(card.locator('[data-admit-now-scope] input[type="radio"]').first()).toBeDisabled()
  await card.locator('[data-admit-now-btn]').click({ force: true })
  expect(starts).toHaveLength(1)
  await card.locator('[data-admit-now-status-retry]').click()
  await expect(card.locator('[data-admit-now-result="adm-A"]')).toHaveAttribute('data-admit-now-state', 'done')
  await expect(card.locator('[data-admit-now-held="unknown"]')).toContainText('count not known')
  await expect(card.locator('[data-admit-now-university-line]')).toContainText('4 courses, Done')
  await expect(card.locator('[data-admit-now-university-line]')).toContainText('2 receipts for the university')
  await expect(card.locator('[data-admit-now-field="fees"]')).toContainText('Test University')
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

const ROW_UNI = { id: 'u1', name: 'Example University' }  // the first Universities row of the admin fixture (admin-fixtures.mjs adaptersList)
test('Universities rows, rank 4: Run now and Admit now keep the started request when the first status read fails, and retry the status only', async ({ page }) => {
  await base(page); const run = await runNowServer(page); const adm = await admitNowServer(page, { uni: ROW_UNI, fees: { ...FEES_81, held: {} }, receipts: 2 })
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
  // QA-1 17:09: the submitted university, the returned one and the name shown are the row's own
  expect(pid).toBe(ROW_UNI.id)
  expect(adm.starts[0].p_request).toMatchObject({ universities: [ROW_UNI.id] })
  await expect(ap.locator('[data-admit-now-field="fees"]')).toContainText(ROW_UNI.name)
  // an explicitly empty held map is a known zero
  await expect(ap.locator('[data-admit-now-held="0"]')).toHaveCount(1)
})

test('release 81 control: a single fill gives one receipt; an absent or null held map is not known, never zero (QA-1 17:09 item 3, 18:07)', async ({ page }) => {
  await base(page)
  await admitNowServer(page, { courses: 1, receipts: 1, fees: { read: 1, filled: 1, replaced: 0, unchanged: 0, failed: 0, held: {} } })
  await page.route(`${RPC}admit_now_status_v1`, async (route) => {
    const id = (route.request().postDataJSON() || {}).p_request
    return route.fulfill({ json: { found: true, request_id: id, state: 'done', universities: [{ provider_id: UNI.id, name: UNI.name, courses: 1, state: 'done', receipts: 1,
      links: { filled: 1, replaced: 0, unchanged: 0, failed: 0, held: {} }, fees: { read: 1, filled: 0, replaced: 0, unchanged: 1, failed: 0 }, intakes: { read: 1, filled: 0, replaced: 0, unchanged: 1, failed: 0, held: null } }] } })
  })
  await page.goto('/#data-delivery')
  const card = page.locator('[data-admit-now-card]')
  await card.locator('[data-provider-picker] input[type="search"]').fill('Test')
  await card.getByRole('option', { name: /Test University/ }).click()
  await card.locator('[data-admit-now-btn]').click()
  await expect(card.locator('[data-admit-now-university-line]')).toContainText('1 receipts for the university')
  await expect(card.locator('[data-admit-now-field="links"] [data-admit-now-held="0"]')).toHaveCount(1)
  await expect(card.locator('[data-admit-now-field="fees"] [data-admit-now-held="unknown"]')).toContainText('count not known')
  await expect(card.locator('[data-admit-now-field="intakes"] [data-admit-now-held="unknown"]')).toContainText('count not known')
})

// QA-1 17:09 item 1: two reads of A in flight; the newer settles it, then the older arrives (running, or an error): neither reopens it
for (const late of ['running', 'error']) {
  test(`a late ${late} reply after settlement never reopens the request (Admit now and Run now)`, async ({ page }) => {
    await page.clock.install()
    await base(page)
    let release = () => {}
    const gate = new Promise((r) => { release = r })
    const adm = { starts: 0, n: 0 }, run = { starts: 0, n: 0 }
    await page.route(`${RPC}admin_basic_admit_now_v1`, (r) => { adm.starts++; return r.fulfill({ json: { request_id: 'adm-A', state: 'running', refused: [] } }) })
    await page.route(`${RPC}admit_now_status_v1`, async (r) => {
      const n = ++adm.n
      if (n === 1) { await gate; return late === 'error' ? fail(r) : r.fulfill({ json: { found: true, request_id: 'adm-A', state: 'running', universities: [] } }) }
      return r.fulfill({ json: { found: true, request_id: 'adm-A', state: 'done', universities: [{ provider_id: UNI.id, name: UNI.name, courses: 1, state: 'done', receipts: 0, fees: { read: 1, filled: 0, replaced: 0, unchanged: 1, failed: 0, held: {} } }] } })
    })
    await page.route(`${RPC}admin_ondemand_run_v1`, (r) => {
      const b = r.request().postDataJSON() || {}
      if (b.p_mode !== 'run') return r.fulfill({ json: { available_steps: ['read', 'admit', 'validate', 'publish'], can_run: true, universities: [{ provider_id: UNI.id, action: 'starts a run' }] } })
      run.starts++; return r.fulfill({ json: { request: 'req-A', state: 'running', refused: [] } })
    })
    await page.route(`${RPC}admin_ondemand_requests_v1`, async (r) => {
      const n = ++run.n
      if (n === 1) { await gate; return late === 'error' ? fail(r) : r.fulfill({ json: { requests: [{ request: 'req-A', state: 'open', runs: [], refused: [] }] } }) }
      return r.fulfill({ json: { requests: [{ request: 'req-A', state: 'closed', runs: [], refused: [] }] } })
    })
    await page.goto('/#data-delivery')
    const ac = page.locator('[data-admit-now-card]'), rc = page.locator('[data-run-now-card]')
    await ac.locator('[data-provider-picker] input[type="search"]').fill('Test')
    await ac.getByRole('option', { name: /Test University/ }).click()
    await ac.locator('[data-admit-now-btn]').click()
    await rc.locator('[data-provider-picker] input[type="search"]').fill('Test')
    await rc.getByRole('option', { name: /Test University/ }).click()
    await rc.locator('[data-run-now-preview-btn]').click()
    await rc.locator('[data-run-now-run-btn]').click()
    // the poll sends the second read of each, which settles it while the first is still out
    await page.clock.runFor(16000)
    await expect(ac.locator('[data-admit-now-result="adm-A"]')).toHaveAttribute('data-admit-now-state', 'done')
    await expect(rc.locator('[data-run-now-result="req-A"]')).toHaveAttribute('data-run-now-state', 'closed')
    release()
    await page.waitForTimeout(300)
    await page.clock.runFor(16000)
    // still settled: no reopened state, no retry alert, New request enabled, and no further polling
    await expect(ac.locator('[data-admit-now-result="adm-A"]')).toHaveAttribute('data-admit-now-state', 'done')
    await expect(rc.locator('[data-run-now-result="req-A"]')).toHaveAttribute('data-run-now-state', 'closed')
    await expect(ac.locator('[data-admit-now-status-error]')).toHaveCount(0)
    await expect(rc.locator('[data-run-now-status-error]')).toHaveCount(0)
    await expect(ac.getByRole('button', { name: 'New request' })).toBeEnabled()
    await expect(rc.locator('[data-run-now-new]')).toBeEnabled()
    expect([adm.n, run.n]).toEqual([2, 2])
    expect([adm.starts, run.starts]).toEqual([1, 1])
  })
}

// QA-1 17:09 item 2: a Universities row closed after the first status read failed, then opened again, finds the same request and starts no other
test('Universities row: Close and reopen after a failed first status read recovers the same request, one start only (Run now and Admit now)', async ({ page }) => {
  await base(page); const run = await runNowServer(page); const adm = await admitNowServer(page, { uni: ROW_UNI })
  await page.goto('/#layer-2-discovery?tab=universities')
  const row = page.locator('[data-adapter-row]').first()
  const pid = await row.getAttribute('data-adapter-row')
  await row.locator(`[data-admit-now-row="${pid}"]`).click()
  const ap = page.locator(`[data-admit-now-row-panel="${pid}"]`)
  await ap.locator('[data-admit-now-btn]').click()
  await expect(ap.locator('[data-admit-now-status-error]')).toContainText('adm-A')
  await row.locator(`[data-admit-now-row="${pid}"]`).click()   // Close
  await expect(ap).toHaveCount(0)
  await row.locator(`[data-admit-now-row="${pid}"]`).click()   // open again: the kept request is read again and settles
  await expect(ap.locator('[data-admit-now-result="adm-A"]')).toHaveAttribute('data-admit-now-state', 'done')
  expect(adm.starts).toHaveLength(1)
  await row.locator(`[data-run-now-row="${pid}"]`).click()
  const rp = page.locator(`[data-run-now-row-panel="${pid}"]`)
  await expect(rp.locator('[data-run-now-run-btn]')).toBeEnabled()
  await rp.locator('[data-run-now-run-btn]').click()
  await expect(rp.locator('[data-run-now-status-error]')).toContainText('req-A')
  await row.locator(`[data-run-now-row="${pid}"]`).click()
  await expect(rp).toHaveCount(0)
  await row.locator(`[data-run-now-row="${pid}"]`).click()
  await expect(rp.locator('[data-run-now-result="req-A"]')).toHaveAttribute('data-run-now-state', 'closed')
  await expect(rp.locator('[data-run-now-run-btn]')).toBeDisabled()
  expect(run.starts).toHaveLength(1)
})
