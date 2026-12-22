// Guards: S3-Build QA-1 20 Dec 2026 16:08 ("lost request IDs on first status failure") and 15:09 items 3 and 4, on COORD-S1 releases 62 and 69 §7
// (Run now) and UI-11 to UI-18 (Admit now): the request the server starts is kept at once, so a failed first status read never loses it or lets a second
// press start another; the scope stays locked while it is unsettled; the status read alone is retried; a reply for another request is dropped; a
// count the server does not give is shown as not known, never zero; a course-only Admit now says the fresh read and its fee admission cover the university.
// QA-1 17:09 and 18:07 (COORD-S1 UI-20 item 2): a late reply never reopens a settled request; a Universities row keeps its unsettled request through
// Close; an absent or null held map is not known; the receipt figures follow release 81 (filled plus replaced) with the row's own university.
// QA-1 22:11 and 23:05: only a request's own settled answer settles it (B polls on until B settles); a start is reserved before it is sent, so a row
// closed and opened again before the first answer joins that start (one start); a row asks for the fields chosen; a finished result is cleared when the
// scope changes; the chosen-course wording names, for the ticked fields only, the chosen-course limits (links, the deadline and intake replacement) and the
// university-wide effects (fees, empty intake fills) (UI-18 §2; release 89 §2, s2096); one course and one receipt are singular, and the
// receipt figure is never the examined count; a Run now result with receipts shows them, distinct from the no-receipt control.
// QA-1 21 Dec 2026 00:09 (COORD-S1 UI-22 §1): a panel that joins a reserved request (before its start answers, or after its first status read failed)
// shows the scope that was submitted (fields or steps, and universities), never the defaults; a change of fields clears a finished result; a new Run
// now after it needs a fresh preview.
import { test, expect } from '@playwright/test'
import { asRole } from './support/role-fixtures.mjs'

const RPC = 'https://example.supabase.co/rest/v1/rpc/'
const UNI = { id: 'p-a', name: 'Test University', country: 'AU' }
// the first Universities row of the admin fixture (admin-fixtures.mjs adaptersList). QA-1 02:18: the name lookup resolves each id to its own university,
// so a row's panel can never show the card's university under the row's id
const ROW_UNI = { id: 'u1', name: 'Example University', country: 'AU' }
const KNOWN = { [UNI.id]: UNI, [ROW_UNI.id]: ROW_UNI }
const fail = route => route.fulfill({ status: 500, json: { message: 'status read failed', code: 'XX000' } })

async function base(page, rank = 4) {
  await asRole(page, rank)  // QA-1 17:09: the rank's own role (Pipeline Operator at 4), not a viewer with a rank
  await page.route(`${RPC}admin_provider_pick_v1`, route => {
    const b = route.request().postDataJSON() || {}
    return route.fulfill({ json: b.p_ids ? { named: b.p_ids.filter((id) => KNOWN[id]).map((id) => KNOWN[id]) } : { found: [UNI] } })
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
    return route.fulfill({ json: { requests: [{ request: id, state: 'closed', runs: [], refused: [], result: { fields: { fees: { admitted: 1, held_by_reason: { NOT_ACTIVE: null }, receipts: ['rcpt-fees-a001'] } } } }] } })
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
    // QA-1 23:05: examined (9) differs from receipts, so a screen that showed examined as the receipt figure fails
    return route.fulfill({ json: { found: true, request_id: id, state: 'done', universities: [{ provider_id: uni.id, name: uni.name, courses, state: 'done', receipts, examined: 9, fees }] } })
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
  await page.clock.install()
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
  await expect(card.locator('[data-admit-now-university-line]')).not.toContainText('9')
  await expect(card.locator('[data-admit-now-field="fees"]')).toContainText('Test University')
  expect(new Set(lookups)).toEqual(new Set(['adm-A']))
  await card.getByRole('button', { name: 'New request' }).click()
  await card.locator('[data-admit-now-btn]').click()
  await expect(card.locator('[data-admit-now-result="adm-B"]')).toBeVisible()
  await expect(card.locator('[data-admit-now-result="adm-A"]')).toHaveCount(0)
  // QA-1 22:11 item 1: B's first read answered for A (done) and was dropped without settling B; B's next poll settles B
  await expect(card.locator('[data-admit-now-result="adm-B"]')).toHaveAttribute('data-admit-now-state', 'running')
  await page.clock.runFor(11000)
  await expect(card.locator('[data-admit-now-result="adm-B"]')).toHaveAttribute('data-admit-now-state', 'done')
  await expect(card.locator('[data-admit-now-result="adm-A"]')).toHaveCount(0)
  await expect(card.getByRole('button', { name: 'New request' })).toBeEnabled()
  const bReads = lookups.filter(x => x === 'adm-B').length
  expect(bReads).toBe(2)
  await page.clock.runFor(30000)
  expect(lookups.filter(x => x === 'adm-B').length).toBe(bReads)  // settled: no more polls
  expect(starts).toHaveLength(2)
})

test('Admit now, chosen courses: a finished university result is cleared; links and intake replacement are limited to the chosen courses, fees and empty intake fills reach the university (UI-18 §2)', async ({ page }) => {
  await base(page)
  await page.route(`${RPC}admin_basic_admit_now_v1`, r => r.fulfill({ json: { request_id: 'adm-U', state: 'running', refused: [] } }))
  await page.route(`${RPC}admit_now_status_v1`, r => r.fulfill({ json: { found: true, request_id: 'adm-U', state: 'done', universities: [{ provider_id: UNI.id, name: UNI.name, courses: 3, state: 'done', receipts: 0, examined: 3, fees: { read: 3, filled: 0, replaced: 0, unchanged: 3, failed: 0, held: {} } }] } }))
  await page.goto('/#data-delivery')
  const card = page.locator('[data-admit-now-card]')
  await card.locator('[data-provider-picker] input[type="search"]').fill('Test')
  await card.getByRole('option', { name: /Test University/ }).click()
  await card.locator('[data-admit-now-btn]').click()
  await expect(card.locator('[data-admit-now-result="adm-U"]')).toHaveAttribute('data-admit-now-state', 'done')
  // QA-1 22:11 visual: the university request's result does not stay under an empty course selection
  await card.locator('[data-admit-now-courses]').check()
  await expect(card.locator('[data-admit-now-result]')).toHaveCount(0)
  await expect(card.getByRole('button', { name: 'New request' })).toHaveCount(0)
  await expect(card.locator('[data-admit-now-btn]')).toBeDisabled()
  // G4: wording updated for release 89 §2 (S3-Build QA 21 Dec 06:27): the note is derived from the ticked fields (default: links, fees, intakes), and
  // names the deadline among the chosen-course limits when it is ticked (cf-247-admit-now-field-deadline-ui covers each field choice)
  const words = card.locator('[data-admit-now-course-scope]')
  await expect(words.locator('[data-admit-now-reach-chosen]')).toHaveText('Limited to the chosen courses: the official link and the replacement of an intake\'s date.')
  await expect(words.locator('[data-admit-now-reach-university]')).toHaveText('Admitted for every course of each chosen course\'s university, not only the chosen ones: fees and intake dates filled where empty.')
  await expect(words).not.toContainText('Links and intakes are written for the chosen courses only')
})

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
  // QA-1 22:11 visual: the row asks for the fields chosen (fees alone), and the result shows that field only
  for (const f of ['links', 'intakes']) await ap.locator(`[data-admit-now-field-option="${f}"] input`).uncheck()
  await ap.locator('[data-admit-now-btn]').click()
  await expect(ap.locator('[data-admit-now-status-error]')).toContainText('adm-A')
  await expect(ap.locator('[data-admit-now-btn]')).toBeDisabled()
  await ap.locator('[data-admit-now-status-retry]').click()
  await expect(ap.locator('[data-admit-now-result="adm-A"]')).toHaveAttribute('data-admit-now-state', 'done')
  expect(adm.starts).toHaveLength(1)
  expect(new Set(adm.lookups)).toEqual(new Set(['adm-A']))
  // QA-1 17:09: the submitted university, the returned one and the name shown are the row's own
  expect(pid).toBe(ROW_UNI.id)
  expect(adm.starts[0].p_request).toEqual({ universities: [ROW_UNI.id], fields: ['fees'] })
  await expect(ap.locator('[data-admit-now-field="fees"]')).toContainText(ROW_UNI.name)
  await expect(ap.locator('[data-admit-now-field]')).toHaveCount(1)
  // an explicitly empty held map is a known zero
  await expect(ap.locator('[data-admit-now-held="0"]')).toHaveCount(1)
})

test('release 81 control: a single fill gives one receipt; an absent or null held map is not known, never zero (QA-1 17:09 item 3, 18:07)', async ({ page }) => {
  await base(page)
  await admitNowServer(page, { courses: 1, receipts: 1, fees: { read: 1, filled: 1, replaced: 0, unchanged: 0, failed: 0, held: {} } })
  await page.route(`${RPC}admit_now_status_v1`, async (route) => {
    const id = (route.request().postDataJSON() || {}).p_request
    return route.fulfill({ json: { found: true, request_id: id, state: 'done', universities: [{ provider_id: UNI.id, name: UNI.name, courses: 1, state: 'done', receipts: 1, examined: 3,
      links: { filled: 1, replaced: 0, unchanged: 0, failed: 0, held: {} }, fees: { read: 1, filled: 0, replaced: 0, unchanged: 1, failed: 0 }, intakes: { read: 1, filled: 0, replaced: 0, unchanged: 1, failed: 0, held: null } }] } })
  })
  await page.goto('/#data-delivery')
  const card = page.locator('[data-admit-now-card]')
  await card.locator('[data-provider-picker] input[type="search"]').fill('Test')
  await card.getByRole('option', { name: /Test University/ }).click()
  await card.locator('[data-admit-now-btn]').click()
  // QA-1 23:05: one course and one receipt are singular; the examined count (3) is not the receipt figure
  await expect(card.locator('[data-admit-now-university-line]')).toContainText('1 course, Done')
  await expect(card.locator('[data-admit-now-university-line]')).toContainText('1 receipt for the university')
  await expect(card.locator('[data-admit-now-university-line]')).not.toContainText('receipts')
  await expect(card.locator('[data-admit-now-university-line]')).not.toContainText('3 receipt')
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

// QA-1 22:11 item 2: the start is reserved before it is sent. A row closed and opened again while the first start is still unanswered joins that start:
// a second press sends nothing, and when the answer comes the reopened row follows A through settlement. One start for each action.
test('Universities row: Close and reopen before the start answers joins the pending start, one start only, A followed to the end (Admit now and Run now)', async ({ page }) => {
  await base(page)
  const gates = {}, opened = {}
  const gate = (k) => new Promise((r) => { gates[k] = r })
  const adm = { starts: 0, lookups: [] }, run = { starts: 0, lookups: [] }
  await page.route(`${RPC}admin_basic_admit_now_v1`, async (r) => {
    adm.starts++; const wait = gate('adm'); opened.adm = true; await wait
    return r.fulfill({ json: { request_id: 'adm-A', state: 'running', refused: [] } })
  })
  await page.route(`${RPC}admit_now_status_v1`, (r) => {
    adm.lookups.push((r.request().postDataJSON() || {}).p_request)
    return r.fulfill({ json: { found: true, request_id: 'adm-A', state: 'done', universities: [{ provider_id: ROW_UNI.id, name: ROW_UNI.name, courses: 2, state: 'done', receipts: 1, examined: 2, fees: { read: 2, filled: 1, replaced: 0, unchanged: 1, failed: 0, held: {} } }] } })
  })
  await page.route(`${RPC}admin_ondemand_run_v1`, async (r) => {
    const b = r.request().postDataJSON() || {}
    if (b.p_mode !== 'run') return r.fulfill({ json: { available_steps: ['read', 'admit', 'validate', 'publish'], can_run: true, universities: [{ provider_id: ROW_UNI.id, action: 'starts a run' }] } })
    run.starts++; const wait = gate('run'); opened.run = true; await wait
    return r.fulfill({ json: { request: 'req-A', state: 'running', refused: [] } })
  })
  await page.route(`${RPC}admin_ondemand_requests_v1`, (r) => {
    run.lookups.push((r.request().postDataJSON() || {}).p_request)
    return r.fulfill({ json: { requests: [{ request: 'req-A', state: 'closed', runs: [], refused: [] }] } })
  })
  await page.goto('/#layer-2-discovery?tab=universities')
  const row = page.locator('[data-adapter-row]').first()
  const pid = await row.getAttribute('data-adapter-row')
  expect(pid).toBe(ROW_UNI.id)
  // Admit now
  await row.locator(`[data-admit-now-row="${pid}"]`).click()
  const ap = page.locator(`[data-admit-now-row-panel="${pid}"]`)
  await ap.locator('[data-admit-now-btn]').click()
  await expect.poll(() => opened.adm === true).toBe(true)
  await row.locator(`[data-admit-now-row="${pid}"]`).click()   // Close while the start is unanswered
  await expect(ap).toHaveCount(0)
  await row.locator(`[data-admit-now-row="${pid}"]`).click()   // open again: it joins the pending start
  await expect(ap.locator('[data-admit-now-btn]')).toBeDisabled()
  await ap.locator('[data-admit-now-btn]').click({ force: true })   // a second press sends nothing
  gates.adm()
  await expect(ap.locator('[data-admit-now-result="adm-A"]')).toHaveAttribute('data-admit-now-state', 'done')
  await expect(ap.getByRole('button', { name: 'New request' })).toBeEnabled()
  expect(adm.starts).toBe(1)
  expect(new Set(adm.lookups)).toEqual(new Set(['adm-A']))
  // Run now
  await row.locator(`[data-run-now-row="${pid}"]`).click()
  const rp = page.locator(`[data-run-now-row-panel="${pid}"]`)
  await expect(rp.locator('[data-run-now-run-btn]')).toBeEnabled()
  await rp.locator('[data-run-now-run-btn]').click()
  await expect.poll(() => opened.run === true).toBe(true)
  await row.locator(`[data-run-now-row="${pid}"]`).click()
  await expect(rp).toHaveCount(0)
  await row.locator(`[data-run-now-row="${pid}"]`).click()
  await expect(rp.locator('[data-run-now-run-btn]')).toBeDisabled()
  await rp.locator('[data-run-now-run-btn]').click({ force: true })
  gates.run()
  await expect(rp.locator('[data-run-now-result="req-A"]')).toHaveAttribute('data-run-now-state', 'closed')
  await expect(rp.locator('[data-run-now-new]')).toBeEnabled()
  expect(run.starts).toBe(1)
  expect(new Set(run.lookups)).toEqual(new Set(['req-A']))
})

// QA-1 22:11 visual: a Run now result with receipts shows each receipt id, distinct from the no-receipt control ("None")
test('Data delivery › Run now: a result with receipts lists them; a field with none says None', async ({ page }) => {
  await base(page)
  await page.route(`${RPC}admin_ondemand_run_v1`, (r) => {
    const b = r.request().postDataJSON() || {}
    if (b.p_mode !== 'run') return r.fulfill({ json: { available_steps: ['read', 'admit', 'validate', 'publish'], can_run: true, universities: [{ provider_id: UNI.id, action: 'starts a run' }] } })
    return r.fulfill({ json: { request: 'req-R', state: 'running', refused: [] } })
  })
  await page.route(`${RPC}admin_ondemand_requests_v1`, (r) => r.fulfill({ json: { requests: [{ request: 'req-R', state: 'closed', runs: [], refused: [],
    result: { universities: [{ provider_id: UNI.id, name: UNI.name, fields: {
      fees: { admitted: 2, held_by_reason: {}, unchanged: 1, failed: 0, receipts: ['rcpt-fees-0001', 'rcpt-fees-0002'] },
      intakes: { admitted: 0, held_by_reason: {}, unchanged: 3, failed: 0, receipts: [] } } }] } }] } }))
  await page.goto('/#data-delivery')
  const card = page.locator('[data-run-now-card]')
  await card.locator('[data-provider-picker] input[type="search"]').fill('Test')
  await card.getByRole('option', { name: /Test University/ }).click()
  await card.locator('[data-run-now-preview-btn]').click()
  await card.locator('[data-run-now-run-btn]').click()
  await expect(card.locator('[data-run-now-result="req-R"]')).toHaveAttribute('data-run-now-state', 'closed')
  const fees = card.locator('[data-run-now-field="fees"]'), intakes = card.locator('[data-run-now-field="intakes"]')
  await expect(fees.locator('[data-run-now-receipt]')).toHaveCount(2)
  await expect(fees.locator('[data-run-now-receipt="rcpt-fees-0001"]')).toHaveText('rcpt-fees-0001')
  await expect(fees).not.toContainText('None')
  await expect(intakes.locator('[data-run-now-receipt]')).toHaveCount(0)
  await expect(intakes).toContainText('None')
})

// QA-1 21 Dec 2026 00:09 (COORD-S1 UI-22 §1): the submitted scope comes back with the reservation. Two paths: the start not yet answered (pre-id), and
// the start answered but its first status read failed. Admit now on a Universities row and on the Data delivery card; Run now on the card with one
// stored step. Each: exact payload, one start, the same id, only the submitted choice ticked on reopening, one result row; then a field change clears it.
const away = async (page) => { await page.evaluate(() => { location.hash = '#layer-2-discovery?tab=universities' }); await expect(page.locator('[data-adapter-row]').first()).toBeVisible() }
const back = async (page) => { await page.evaluate(() => { location.hash = '#data-delivery' }) }
function scopedServers(page, { uni, gated, failFirst }) {
  const adm = { starts: [], lookups: [] }, run = { starts: [], previews: [], lookups: [] }, gates = {}, opened = {}
  const hold = (k) => gated ? new Promise((r) => { gates[k] = r; opened[k] = true }) : Promise.resolve()
  return Promise.all([
    page.route(`${RPC}admin_basic_admit_now_v1`, async (r) => {
      adm.starts.push(r.request().postDataJSON() || {}); await hold('adm')
      return r.fulfill({ json: { request_id: 'adm-A', state: 'running', refused: [] } })
    }),
    page.route(`${RPC}admit_now_status_v1`, (r) => {
      const id = (r.request().postDataJSON() || {}).p_request; adm.lookups.push(id)
      if (failFirst && adm.lookups.length === 1) return fail(r)
      return r.fulfill({ json: { found: true, request_id: id, state: 'done', universities: [{ provider_id: uni.id, name: uni.name, courses: 2, state: 'done', receipts: 1, examined: 2, fees: { read: 2, filled: 1, replaced: 0, unchanged: 1, failed: 0, held: {} } }] } })
    }),
    page.route(`${RPC}admin_ondemand_run_v1`, async (r) => {
      const b = r.request().postDataJSON() || {}
      if (b.p_mode !== 'run') { run.previews.push(b); return r.fulfill({ json: { available_steps: ['read', 'admit', 'validate', 'publish'], can_run: true, universities: [{ provider_id: uni.id, action: 'starts a run' }] } }) }
      run.starts.push(b); await hold('run')
      return r.fulfill({ json: { request: 'req-A', state: 'running', refused: [] } })
    }),
    page.route(`${RPC}admin_ondemand_requests_v1`, (r) => {
      const id = (r.request().postDataJSON() || {}).p_request; run.lookups.push(id)
      if (failFirst && run.lookups.length === 1) return fail(r)
      // QA-1 21 Dec 01:08 (COORD-S1 UI-23 §1): a read-only run writes nothing, so its result is a real field (fees) with nothing admitted and no
      // receipts (s2081 counts written rows); the positive write case with receipts is the separate Run now receipts test above
      return r.fulfill({ json: { requests: [{ request: id, state: 'closed', runs: [], refused: [], result: { universities: [{ provider_id: uni.id, name: uni.name, fields: { fees: { admitted: 0, held_by_reason: {}, unchanged: 2, failed: 0, receipts: [] } } }] } }] } })
    }),
  ]).then(() => ({ adm, run, gates, opened }))
}
// the read-only run's one row: the fees field, nothing admitted, two unchanged, nothing failed, no receipts
const expectReadOnlyResult = async (panel) => {
  const row = panel.locator('[data-run-now-field="fees"]')
  await expect(row).toHaveCount(1)
  const cells = row.locator('td')
  await expect(cells.nth(1)).toHaveText('Fees')
  await expect(cells.nth(2)).toHaveText('0')
  await expect(cells.nth(4)).toHaveText('2')
  await expect(cells.nth(5)).toHaveText('0')
  await expect(row.locator('[data-run-now-receipt]')).toHaveCount(0)
  await expect(cells.nth(6)).toHaveText('None')
}
const ticked = async (panel, want) => { for (const f of ['links', 'fees', 'intakes']) { const box = panel.locator(`[data-admit-now-field-option="${f}"] input`); if (want.includes(f)) await expect(box).toBeChecked(); else await expect(box).not.toBeChecked() } }

for (const path of ['pre-id', 'failed first read']) {
  test(`Admit now, Universities row, reopened ${path}: only Fees ticked, the fees-only payload, one start and the same id; a field change clears the result`, async ({ page }) => {
    await base(page); const { adm, gates, opened } = await scopedServers(page, { uni: ROW_UNI, gated: path === 'pre-id', failFirst: path !== 'pre-id' })
    await page.goto('/#layer-2-discovery?tab=universities')
    const row = page.locator('[data-adapter-row]').first(); const pid = await row.getAttribute('data-adapter-row')
    expect(pid).toBe(ROW_UNI.id)
    const toggle = () => row.locator(`[data-admit-now-row="${pid}"]`).click()
    const ap = page.locator(`[data-admit-now-row-panel="${pid}"]`)
    await toggle()
    for (const f of ['links', 'intakes']) await ap.locator(`[data-admit-now-field-option="${f}"] input`).uncheck()
    await ap.locator('[data-admit-now-btn]').click()
    if (path === 'pre-id') await expect.poll(() => opened.adm === true).toBe(true)
    else await expect(ap.locator('[data-admit-now-status-error]')).toContainText('adm-A')
    await toggle(); await expect(ap).toHaveCount(0)
    await toggle()
    await ticked(ap, ['fees'])
    if (path === 'pre-id') { await expect(ap.locator('[data-admit-now-btn]')).toBeDisabled(); await ap.locator('[data-admit-now-btn]').click({ force: true }); gates.adm() }
    await expect(ap.locator('[data-admit-now-result="adm-A"]')).toHaveAttribute('data-admit-now-state', 'done')
    await ticked(ap, ['fees'])
    expect(adm.starts).toHaveLength(1)
    expect(adm.starts[0].p_request).toEqual({ universities: [ROW_UNI.id], fields: ['fees'] })
    expect(new Set(adm.lookups)).toEqual(new Set(['adm-A']))
    await expect(ap.locator('[data-admit-now-field]')).toHaveCount(1)
    await expect(ap.locator('[data-admit-now-field="fees"]')).toContainText(ROW_UNI.name)
    // switching the choice to links: the fees result is not left beside the new choice
    await ap.locator('[data-admit-now-field-option="links"] input').check()
    await expect(ap.locator('[data-admit-now-result]')).toHaveCount(0)
    await expect(ap.getByRole('button', { name: 'New request' })).toHaveCount(0)
    await ap.locator('[data-admit-now-field-option="fees"] input').uncheck()
    await ticked(ap, ['links'])
    await expect(ap.locator('[data-admit-now-result]')).toHaveCount(0)
    expect(adm.starts).toHaveLength(1)
  })

  test(`Data delivery cards, left and opened again ${path}: Admit now keeps the university and Fees alone; Run now keeps the university and its one stored step, then needs a fresh preview`, async ({ page }) => {
    await base(page); const { adm, run, gates, opened } = await scopedServers(page, { uni: UNI, gated: path === 'pre-id', failFirst: path !== 'pre-id' })
    await page.goto('/#data-delivery')
    let ac = page.locator('[data-admit-now-card]'), rc = page.locator('[data-run-now-card]')
    // Admit now
    await ac.locator('[data-provider-picker] input[type="search"]').fill('Test')
    await ac.getByRole('option', { name: /Test University/ }).click()
    for (const f of ['links', 'intakes']) await ac.locator(`[data-admit-now-field-option="${f}"] input`).uncheck()
    await ac.locator('[data-admit-now-btn]').click()
    if (path === 'pre-id') await expect.poll(() => opened.adm === true).toBe(true)
    else await expect(ac.locator('[data-admit-now-status-error]')).toContainText('adm-A')
    await away(page); await back(page)
    ac = page.locator('[data-admit-now-card]')
    await expect(ac.locator(`[data-provider-chip="${UNI.id}"]`)).toContainText('Test University')
    await ticked(ac, ['fees'])
    if (path === 'pre-id') { await expect(ac.locator('[data-admit-now-btn]')).toBeDisabled(); gates.adm() }
    await expect(ac.locator('[data-admit-now-result="adm-A"]')).toHaveAttribute('data-admit-now-state', 'done')
    expect(adm.starts).toHaveLength(1)
    expect(adm.starts[0].p_request).toEqual({ universities: [UNI.id], fields: ['fees'] })
    expect(new Set(adm.lookups)).toEqual(new Set(['adm-A']))
    await expect(ac.locator('[data-admit-now-field]')).toHaveCount(1)
    await ac.locator('[data-admit-now-field-option="links"] input').check()
    await expect(ac.locator('[data-admit-now-result]')).toHaveCount(0)
    // Run now: one stored step (read)
    await rc.locator('[data-provider-picker] input[type="search"]').fill('Test')
    await rc.getByRole('option', { name: /Test University/ }).click()
    await rc.locator('[data-run-now-preview-btn]').click()
    for (const k of ['admit', 'validate', 'publish']) await rc.locator(`[data-run-now-step="${k}"] input`).uncheck()
    await expect(rc.locator('[data-run-now-run-btn]')).toBeEnabled()
    await rc.locator('[data-run-now-run-btn]').click()
    if (path === 'pre-id') await expect.poll(() => opened.run === true).toBe(true)
    else await expect(rc.locator('[data-run-now-status-error]')).toContainText('req-A')
    await away(page); await back(page)
    rc = page.locator('[data-run-now-card]')
    await expect(rc.locator(`[data-provider-chip="${UNI.id}"]`)).toContainText('Test University')
    await expect(rc.locator('[data-run-now-step]')).toHaveCount(1)
    await expect(rc.locator('[data-run-now-step="read"] input')).toBeChecked()
    await expect(rc.locator('[data-run-now-step="read"] input')).toBeDisabled()
    await expect(rc.locator('[data-run-now-run-btn]')).toBeDisabled()
    if (path === 'pre-id') gates.run()
    await expect(rc.locator('[data-run-now-result="req-A"]')).toHaveAttribute('data-run-now-state', 'closed')
    await expect(rc.locator('[data-run-now-field]')).toHaveCount(1)
    await expectReadOnlyResult(rc)
    expect(run.starts).toHaveLength(1)
    expect(run.starts[0]).toMatchObject({ p_scope: { provider_ids: [UNI.id] }, p_steps: ['read'], p_mode: 'run' })
    expect(new Set(run.lookups)).toEqual(new Set(['req-A']))
    // a new run needs a fresh preview of the same choice
    await rc.locator('[data-run-now-new]').click()
    await expect(rc.locator('[data-run-now-run-btn]')).toBeDisabled()
    const before = run.previews.length
    await rc.locator('[data-run-now-preview-btn]').click()
    await expect(rc.locator('[data-run-now-run-btn]')).toBeEnabled()
    expect(run.previews.length).toBe(before + 1)
    expect(run.previews.at(-1)).toMatchObject({ p_scope: { provider_ids: [UNI.id] }, p_steps: ['read'], p_mode: 'preview' })
    expect(run.starts).toHaveLength(1)
  })
}

// QA-1 21 Dec 2026 01:08 (COORD-S1 UI-23 §1): after a one-step run, New request and a fresh Preview, clearing the last step keeps the offered steps on
// screen (the preview and the permission to run are dropped, no preview is asked for and nothing is sent as the whole workflow); choosing a step again
// asks for a fresh preview of exactly that step before Run is allowed. Ranks 4, 5 and 6.
for (const rank of [4, 5, 6]) {
  test(`Run now, rank ${rank}: clearing every step after New request keeps the offered steps; reselecting needs a fresh preview, never a null choice`, async ({ page }) => {
    await base(page, rank); const { run } = await scopedServers(page, { uni: UNI, gated: false, failFirst: false })
    await page.goto('/#data-delivery')
    const rc = page.locator('[data-run-now-card]')
    await rc.locator('[data-provider-picker] input[type="search"]').fill('Test')
    await rc.getByRole('option', { name: /Test University/ }).click()
    await rc.locator('[data-run-now-preview-btn]').click()
    await expect(rc.locator('[data-run-now-step]')).toHaveCount(4)
    // one step, read: below the Platform Admin every stored step starts ticked; the Platform Admin starts from the whole workflow
    if (rank < 6) { for (const k of ['admit', 'validate', 'publish']) await rc.locator(`[data-run-now-step="${k}"] input`).uncheck() }
    else await rc.locator('[data-run-now-step="read"] input').check()
    await expect(rc.locator('[data-run-now-run-btn]')).toBeEnabled()
    await rc.locator('[data-run-now-run-btn]').click()
    await expect(rc.locator('[data-run-now-result="req-A"]')).toHaveAttribute('data-run-now-state', 'closed')
    expect(run.starts[0]).toMatchObject({ p_steps: ['read'], p_mode: 'run' })
    await rc.locator('[data-run-now-new]').click()
    await rc.locator('[data-run-now-preview-btn]').click()
    await expect(rc.locator('[data-run-now-run-btn]')).toBeEnabled()
    expect(run.previews.at(-1)).toMatchObject({ p_steps: ['read'], p_mode: 'preview' })
    const before = run.previews.length, nulls = run.previews.filter(p => p.p_steps === null).length
    // clear the last step: the four offered steps stay, the empty-choice message shows, Preview and Run are off, nothing is asked for
    await rc.locator('[data-run-now-step="read"] input').uncheck()
    await expect(rc.locator('[data-run-now-step]')).toHaveCount(4)
    for (const k of ['read', 'admit', 'validate', 'publish']) { await expect(rc.locator(`[data-run-now-step="${k}"] input`)).not.toBeChecked(); await expect(rc.locator(`[data-run-now-step="${k}"] input`)).toBeEnabled() }
    await expect(rc.locator('[data-run-now-no-step]')).toBeVisible()
    await expect(rc.locator('[data-run-now-preview]')).toHaveCount(0)
    await expect(rc.locator('[data-run-now-run-btn]')).toBeDisabled()
    await expect(rc.locator('[data-run-now-preview-btn]')).toBeDisabled()
    await rc.locator('[data-run-now-preview-btn]').click({ force: true })
    await rc.locator('[data-run-now-run-btn]').click({ force: true })
    expect(run.previews.length).toBe(before)
    expect(run.starts).toHaveLength(1)
    // choose read again: one fresh preview of exactly that step, then Run is allowed and sends it
    await rc.locator('[data-run-now-step="read"] input').check()
    await expect(rc.locator('[data-run-now-run-btn]')).toBeEnabled()
    expect(run.previews.length).toBe(before + 1)
    expect(run.previews.at(-1)).toMatchObject({ p_scope: { provider_ids: [UNI.id] }, p_steps: ['read'], p_mode: 'preview' })
    expect(run.previews.filter(p => p.p_steps === null).length).toBe(nulls)
    await rc.locator('[data-run-now-run-btn]').click()
    await expect.poll(() => run.starts.length).toBe(2)
    expect(run.starts[1]).toMatchObject({ p_scope: { provider_ids: [UNI.id] }, p_steps: ['read'], p_mode: 'run' })
  })
}

// QA-1 21 Dec 2026 02:18: on a Universities row the university is the row's own at every step: the row, the preview, the request sent, the status read
// and the result shown carry the same id and name (Example University, u1), never the card's (Test University). Ranks 4, 5 and 6.
for (const rank of [4, 5, 6]) {
  test(`Universities row, rank ${rank}: Run now keeps the row's own university id and name from selection to preview, submission, status and result`, async ({ page }) => {
    await base(page, rank)
    const previews = [], starts = [], lookups = []
    await page.route(`${RPC}admin_ondemand_run_v1`, (r) => {
      const b = r.request().postDataJSON() || {}
      if (b.p_mode !== 'run') { previews.push(b); return r.fulfill({ json: { available_steps: ['read', 'admit', 'validate', 'publish'], can_run: true, universities: (b.p_scope?.provider_ids || []).map((id) => ({ provider_id: id, action: 'starts a run', courses: 2, courses_with_official_link: 2 })) } }) }
      starts.push(b); return r.fulfill({ json: { request: 'req-U', state: 'running', refused: [] } })
    })
    await page.route(`${RPC}admin_ondemand_requests_v1`, (r) => {
      const id = (r.request().postDataJSON() || {}).p_request; lookups.push(id)
      const pid = starts[0]?.p_scope?.provider_ids?.[0]
      return r.fulfill({ json: { requests: [{ request: id, state: 'closed', runs: [], refused: [], result: { universities: [{ provider_id: pid, name: KNOWN[pid]?.name,
        fields: { fees: { admitted: 1, held_by_reason: {}, unchanged: 1, failed: 0, receipts: ['rcpt-row-0001'] } } }] } }] } })
    })
    await page.goto('/#layer-2-discovery?tab=universities')
    const row = page.locator('[data-adapter-row]').first(); const pid = await row.getAttribute('data-adapter-row')
    expect(pid).toBe(ROW_UNI.id)
    await expect(row).toContainText(ROW_UNI.name)
    await row.locator(`[data-run-now-row="${pid}"]`).click()
    const rp = page.locator(`[data-run-now-row-panel="${pid}"]`)
    await expect(rp).toHaveAttribute('aria-label', `Run now: ${ROW_UNI.name}`)
    const pv = rp.locator(`[data-run-now-university="${ROW_UNI.id}"]`)
    await expect(pv).toContainText(ROW_UNI.name)
    await expect(rp.locator('[data-run-now-preview]')).not.toContainText(UNI.name)
    expect(previews.length).toBeGreaterThan(0)
    for (const p of previews) expect(p.p_scope).toEqual({ provider_ids: [ROW_UNI.id] })
    await rp.locator('[data-run-now-run-btn]').click()
    await expect(rp.locator('[data-run-now-result="req-U"]')).toHaveAttribute('data-run-now-state', 'closed')
    expect(starts).toHaveLength(1)
    expect(starts[0].p_scope).toEqual({ provider_ids: [ROW_UNI.id] })
    expect(new Set(lookups)).toEqual(new Set(['req-U']))
    const fees = rp.locator('[data-run-now-field="fees"]')
    await expect(fees.locator('td').first()).toHaveText(ROW_UNI.name)
    await expect(fees.locator('[data-run-now-receipt="rcpt-row-0001"]')).toHaveCount(1)
    await expect(rp.locator('[data-run-now-result]')).not.toContainText(UNI.name)
  })
}
