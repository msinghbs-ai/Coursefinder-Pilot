// Guards: UI-RunNowReceiptLinks (Platform Admin approval by name 20 Dec 2026 22:55; COORD-S1 UI-25 §2 option A and UI-26 §3; S3-Build QA 21 Dec
// 2026 04:12 release 92 §2 draft): Run now renders each receipt and its trace as links to the addresses the server gives (receipt_href, trace_href) and
// never builds one; a receipt without an address keeps its full id readable; such an address opens the course detail with "Field processing status and
// diagnosis" open for that field and the receipt marked; Newly covered shows beside the filled figure in Run now and Admit now only once the server
// sends it, zero shown as zero and a missing count as not known.
import { test, expect } from '@playwright/test'
import { bridgeUniversityOnDemand, openRowRun } from './support/university-ondemand-mock.mjs'
import { asRole } from './support/role-fixtures.mjs'
import { mockAdmin } from './support/admin-mock.mjs'
import { courseRow } from './support/admin-fixtures.mjs'

const RPC = 'https://example.supabase.co/rest/v1/rpc/'
const UNI = { id: 'p-a', name: 'Test University', country: 'AU' }
// the addresses as the server gives them (fixture values: S1-Build adds receipt_href and trace_href to admin_ondemand_requests_v1)
const COURSE = courseRow.id
const RECEIPT_HREF = `#courses?id=${COURSE}&fold=field-status&field=fees&receipt=rcpt-fees-0001`
const TRACE_HREF = `#courses?id=${COURSE}&fold=field-status&field=fees&receipt=rcpt-fees-0001&view=trace`

async function runNow(page, fields) {
  await asRole(page, 4)
  await page.route(`${RPC}admin_provider_pick_v1`, (r) => { const b = r.request().postDataJSON() || {}; return r.fulfill({ json: b.p_ids ? { named: [UNI] } : { found: [UNI] } }) })
  await page.route(`${RPC}admin_ondemand_run_v1`, (r) => {
    const b = r.request().postDataJSON() || {}
    if (b.p_mode !== 'run') return r.fulfill({ json: { available_steps: ['read', 'admit'], can_run: true, universities: [{ provider_id: UNI.id, action: 'starts a run' }] } })
    return r.fulfill({ json: { request: 'req-L', state: 'running', refused: [] } })
  })
  await page.route(`${RPC}admin_ondemand_requests_v1`, (r) => r.fulfill({ json: { requests: [{ request: 'req-L', state: 'closed', runs: [], refused: [], result: { fields } }] } }))
  await page.goto('/#data-delivery')
  const card = page.locator('[data-run-now-card]')
  await card.locator('[data-provider-picker] input[type="search"]').fill('Test')
  await card.getByRole('option', { name: /Test University/ }).click()
  await card.locator('[data-run-now-preview-btn]').click()
  await card.locator('[data-run-now-run-btn]').click()
  await expect(card.locator('[data-run-now-result="req-L"]')).toHaveAttribute('data-run-now-state', 'closed')
  return card
}

test('Run now: a receipt and its trace open the server\'s addresses; without an address the full id stays readable; no address is built', async ({ page }) => {
  const card = await runNow(page, {
    fees: { admitted: 2, unchanged: 1, failed: 0, held: 0, receipts: [
      { receipt_id: 'rcpt-fees-0001', receipt_href: RECEIPT_HREF, trace_href: TRACE_HREF },
      { receipt_id: 'rcpt-fees-0002' },
      { receipt_id: 'rcpt-fees-0003', receipt_href: 'javascript:alert(1)', trace_href: 'rcpt-fees-0003' }] },
  })
  const link = card.locator('[data-run-now-receipt="rcpt-fees-0001"]')
  await expect(link).toHaveAttribute('href', RECEIPT_HREF)
  await expect(link).toHaveText('rcpt-fees-0001')
  await expect(card.locator('[data-run-now-trace="rcpt-fees-0001"]')).toHaveAttribute('href', TRACE_HREF)
  // no address: the full id as text, no link and no trace link
  for (const id of ['rcpt-fees-0002', 'rcpt-fees-0003']) {
    await expect(card.locator(`code[data-run-now-receipt="${id}"]`)).toHaveText(id)
    await expect(card.locator(`a[data-run-now-receipt="${id}"]`)).toHaveCount(0)
    await expect(card.locator(`[data-run-now-trace="${id}"]`)).toHaveCount(0)
  }
  // Newly covered is not shown while the server does not send it
  await expect(card.locator('[data-run-now-newly-head]')).toHaveCount(0)
})

test('Run now: Newly covered beside Admitted once the server sends it; zero is zero and a missing count is not known', async ({ page }) => {
  const card = await runNow(page, {
    fees: { admitted: 2, newly_covered: 0, unchanged: 0, failed: 0, held: 0, receipts: [] },
    intakes: { admitted: 1, newly_covered: 1, unchanged: 0, failed: 0, held: 0, receipts: [] },
    links: { admitted: 1, newly_covered: null, unchanged: 0, failed: 0, held: 0, receipts: [] },
  })
  await expect(card.locator('[data-run-now-newly-head]')).toHaveText('Newly covered')
  const head = await card.locator('[data-run-now-fields] thead th').allTextContents()
  expect(head.indexOf('Newly covered')).toBe(head.indexOf('Admitted') + 1)
  await expect(card.locator('[data-run-now-field="fees"] [data-run-now-newly]')).toHaveText('0')
  await expect(card.locator('[data-run-now-field="intakes"] [data-run-now-newly]')).toHaveText('1')
  await expect(card.locator('[data-run-now-field="links"] [data-run-now-newly]')).toHaveText('not known')
})

test('Admit now: Newly covered beside Filled only once the server sends it; zero is zero, a missing count is not known', async ({ page }) => {
  await asRole(page, 4)
  await page.route(`${RPC}admin_provider_pick_v1`, (r) => { const b = r.request().postDataJSON() || {}; return r.fulfill({ json: b.p_ids ? { named: [UNI] } : { found: [UNI] } }) })
  let send = false
  await page.route(`${RPC}admin_basic_admit_now_v1`, (r) => r.fulfill({ json: { request_id: send ? 'adm-2' : 'adm-1', state: 'running', refused: [] } }))
  await page.route(`${RPC}admit_now_status_v1`, (r) => {
    const id = (r.request().postDataJSON() || {}).p_request
    const f = (o) => ({ read: 4, filled: 1, replaced: 1, unchanged: 2, failed: 0, held: {}, ...o })
    const u = id === 'adm-2' ? { links: f({ newly_covered: 0 }), fees: f({ newly_covered: 1 }), intakes: f({ newly_covered: null }) } : { links: f(), fees: f(), intakes: f() }
    return r.fulfill({ json: { found: true, request_id: id, state: 'done', universities: [{ provider_id: UNI.id, name: UNI.name, courses: 4, state: 'done', receipts: 6, ...u }] } })
  })
  await page.goto('/#data-delivery')
  const ac = page.locator('[data-admit-now-card]')
  await ac.locator('[data-provider-picker] input[type="search"]').fill('Test')
  await ac.getByRole('option', { name: /Test University/ }).click()
  await ac.locator('[data-admit-now-btn]').click()
  await expect(ac.locator('[data-admit-now-result="adm-1"]')).toHaveAttribute('data-admit-now-state', 'done')
  await expect(ac.locator('[data-admit-now-newly-head]')).toHaveCount(0)
  send = true
  await ac.getByRole('button', { name: 'New request' }).click()
  await ac.locator('[data-admit-now-btn]').click()
  await expect(ac.locator('[data-admit-now-result="adm-2"]')).toHaveAttribute('data-admit-now-state', 'done')
  const head = await ac.locator('[data-admit-now-fields] thead th').allTextContents()
  expect(head.indexOf('Newly covered')).toBe(head.indexOf('Filled') + 1)
  await expect(ac.locator('[data-admit-now-field="links"] [data-admit-now-newly]')).toHaveText('0')
  await expect(ac.locator('[data-admit-now-field="fees"] [data-admit-now-newly]')).toHaveText('1')
  await expect(ac.locator('[data-admit-now-field="intakes"] [data-admit-now-newly]')).toHaveText('not known')
})

// the course detail a receipt address opens: the field status fold open for that field, the receipt marked
async function courseAt(page, hash) {
  await mockAdmin(page, { rank: 4 })
  const reads = []
  await page.route(`${RPC}admin_pim_record_trace_v1`, (r) => {
    reads.push(r.request().postDataJSON() || {})
    const f = (field, label, cls) => ({ field, label, diagnosis: { class: cls, detail: `${label} detail` }, state: { completeness: cls === 'verified' ? 'verified' : 'none' }, attempts: [], layer4: [], history: {} })
    return r.fulfill({ json: { course_id: COURSE, checked_at: '2026-12-21T00:00:00Z', consumer: null, fields: [f('links', 'Official link', 'verified'), f('fees', 'Fees', 'verified'), f('intakes', 'Intakes', 'awaiting_first_read')] } })
  })
  await page.goto(hash)
  return reads
}

test('a receipt address opens the course with Field processing status and diagnosis open for that field and the receipt marked', async ({ page }) => {
  const reads = await courseAt(page, RECEIPT_HREF)
  const fold = page.locator('[data-rt-fold="course"]')
  await expect(fold).toHaveAttribute('open', '')
  const marked = fold.locator('[data-rt-focus="field"]')
  await expect(marked).toHaveCount(1)
  await expect(marked.locator('[data-rt-field="fees"]')).toBeVisible()
  await expect(marked).toHaveAttribute('aria-current', 'true')
  await expect(marked.locator('[data-rt-receipt]')).toHaveText('Opened from receipt rcpt-fees-0001')
  // every field is listed (a verified field is the one marked), read once for the course, not filtered to the field
  await expect(fold.locator('[data-rt-field]')).toHaveCount(3)
  expect(reads[0]).toMatchObject({ p_course: COURSE, p_field: null })
})

test('a receipt address for a field the trace does not hold says so; an address without the fold, or naming another course, leaves the fold closed', async ({ page }) => {
  await courseAt(page, `#courses?id=${COURSE}&fold=field-status&field=deadline&receipt=rcpt-d-1`)
  const fold = page.locator('[data-rt-fold="course"]')
  await expect(fold).toHaveAttribute('open', '')
  await expect(fold.locator('[data-rt-focus="none"]')).toContainText('(deadline) is not in this course\'s field status')
  await expect(fold.locator('[data-rt-focus="field"]')).toHaveCount(0)
  for (const hash of [`#courses?id=${COURSE}`, `#courses?id=00000000-0000-4000-8000-00000000000f&fold=field-status&field=fees&receipt=rcpt-x`]) {
    await page.goto('/' + hash)
    await page.reload()
    const closed = page.locator('[data-rt-fold="course"]')
    await expect(closed).toBeAttached()
    await expect(closed).not.toHaveAttribute('open', '')
    await expect(page.locator('[data-rt-receipt]')).toHaveCount(0)
  }
})

test('a receipt address whose field status cannot be read keeps the receipt id on screen with the error', async ({ page }) => {
  await mockAdmin(page, { rank: 4 })
  await page.route(`${RPC}admin_pim_record_trace_v1`, (r) => r.fulfill({ status: 500, json: { message: 'trace read failed', code: 'XX000' } }))
  await page.goto(RECEIPT_HREF)
  const fold = page.locator('[data-rt-fold="course"]')
  await expect(fold).toHaveAttribute('open', '')
  await expect(fold.locator('[data-rt-error]')).toContainText('trace read failed')
  await expect(fold.locator('[data-rt-receipt-unread="rcpt-fees-0001"]')).toContainText('Opened from receipt rcpt-fees-0001 (fees)')
})

// Guards: UI-RunNowReceiptLinks and QA-10 (COORD-S1 UI-29 §3, S3-Build QA 21 Dec 2026 07:12): one named university, course and receipt followed from
// both entry points (Data delivery card, Universities row) to the course's field-status fold; every result row names its university; at phone width
// each Run now row is a stacked block, so the receipt and trace links are on screen with no sideways scroll. Fixture values: receipt_href, trace_href
// and newly_covered are the server fields S1-Build adds (release 92 §2), mocked here, not read from the deployed server.
const CHAIN = { id: 'p1', name: 'RMIT University', country: 'AU' }  // the provider of the course fixture (admin-fixtures.mjs courseDetail)
const ROW = { id: 'u1', name: 'Example University', country: 'AU' }  // the first Universities row of the admin fixture
const chainFields = { fees: { admitted: 2, newly_covered: 1, unchanged: 1, failed: 0, held: 0, receipts: [{ receipt_id: 'rcpt-fees-0001', receipt_href: RECEIPT_HREF, trace_href: TRACE_HREF }, { receipt_id: 'rcpt-fees-0002' }] },
  intakes: { admitted: 1, newly_covered: 0, unchanged: 2, failed: 0, held_by_reason: { PROOF_NOT_FROM_CONTAINER: 1 }, receipts: [] } }
async function runFor(page, uni, entry) {
  await asRole(page, 4)
  await page.route(`${RPC}admin_provider_pick_v1`, (r) => { const b = r.request().postDataJSON() || {}; return r.fulfill({ json: b.p_ids ? { named: b.p_ids.map((id) => ({ [CHAIN.id]: CHAIN, [ROW.id]: ROW })[id]).filter(Boolean) } : { found: [uni] } }) })
  const runs = []
  await page.route(`${RPC}admin_ondemand_run_v1`, (r) => {
    const b = r.request().postDataJSON() || {}
    if (b.p_mode !== 'run') return r.fulfill({ json: { available_steps: ['read', 'admit'], can_run: true, universities: [{ provider_id: uni.id, action: 'starts a run' }] } })
    runs.push(b); return r.fulfill({ json: { request: 'req-L', state: 'running', refused: [] } })
  })
  await page.route(`${RPC}admin_ondemand_requests_v1`, (r) => r.fulfill({ json: { requests: [{ request: 'req-L', state: 'closed', runs: [], refused: [],
    result: { universities: [{ provider_id: uni.id, name: uni.name, fields: chainFields }] } }] } }))
  let scope
  if (entry === 'card') {
    await page.goto('/#data-delivery')
    scope = page.locator('[data-run-now-card]')
    await scope.locator('[data-provider-picker] input[type="search"]').fill(uni.name.split(' ')[0])
    await scope.getByRole('option', { name: new RegExp(uni.name) }).click()
  } else {
    await page.goto('/#layer-2-discovery?tab=universities')
    const row = page.locator('[data-adapter-row]').first()
    expect(await row.getAttribute('data-adapter-row')).toBe(uni.id)
    await bridgeUniversityOnDemand(page, uni)
    scope = await openRowRun(page, uni.id)
  }
  await scope.locator('[data-run-now-preview-btn]').click()
  await scope.locator('[data-run-now-run-btn]').click()
  await expect(scope.locator('[data-run-now-result="req-L"]')).toHaveAttribute('data-run-now-state', 'closed')
  expect(runs.length).toBe(1)
  for (const f of ['fees', 'intakes']) await expect(scope.locator(`[data-run-now-field="${f}"] td`).first()).toHaveText(uni.name)
  await expect(scope.locator('[data-run-now-receipt="rcpt-fees-0001"]')).toHaveAttribute('href', RECEIPT_HREF)
  await expect(scope.locator('[data-run-now-trace="rcpt-fees-0001"]')).toHaveAttribute('href', TRACE_HREF)
  await expect(scope.locator('[data-run-now-field="fees"] [data-run-now-newly]')).toHaveText('1')
  return scope
}
test('Run now from both entry points names the university on every row; the receipt opens the named course\'s field-status fold', async ({ page }) => {
  const row = await runFor(page, ROW, 'row')
  await expect(row.locator('[data-run-now-fields]')).not.toContainText(CHAIN.name)
  await page.unrouteAll({ behavior: 'ignoreErrors' })
  const card = await runFor(page, CHAIN, 'card')
  await expect(card.locator('[data-run-now-fields]')).not.toContainText(ROW.name)
  await mockAdmin(page, { rank: 4 })
  await page.route(`${RPC}admin_pim_record_trace_v1`, (r) => r.fulfill({ json: { course_id: COURSE, checked_at: '2026-12-21T00:00:00Z', consumer: null,
    fields: [{ field: 'fees', label: 'Fees', diagnosis: { class: 'verified', detail: 'Fees detail' }, state: { completeness: 'verified' }, attempts: [], layer4: [], history: {} }] } }))
  await card.locator('[data-run-now-receipt="rcpt-fees-0001"]').click()
  await expect(page).toHaveURL(new RegExp(RECEIPT_HREF.replace(/[?&.]/g, '\\$&') + '$'))
  await expect(page.getByText('Associate Degree in Business').first()).toBeVisible()
  await expect(page.locator('[data-rt-fold="course"] [data-rt-receipt]')).toHaveText('Opened from receipt rcpt-fees-0001')
})
test('phone width: each Run now row is stacked and labelled; the receipt and trace links are on screen with no sideways scroll @responsive', async ({ page }) => {
  expect(page.viewportSize().width).toBeLessThan(500)
  const card = await runFor(page, CHAIN, 'card')
  const fees = card.locator('[data-run-now-field="fees"]')
  for (const td of await fees.locator('td').all()) expect(await td.getAttribute('data-label')).toBeTruthy()
  for (const sel of ['[data-run-now-receipt="rcpt-fees-0001"]', '[data-run-now-trace="rcpt-fees-0001"]']) {
    const el = card.locator(sel)
    await el.scrollIntoViewIfNeeded()
    await expect(el).toBeInViewport()
    const box = await el.boundingBox()
    expect(box.x + box.width, sel).toBeLessThanOrEqual(page.viewportSize().width)
  }
  const over = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
  expect(over).toBeLessThanOrEqual(1)
  const wrap = card.locator('[data-run-now-fields]')
  expect(await wrap.evaluate((t) => t.parentElement.scrollWidth - t.parentElement.clientWidth)).toBeLessThanOrEqual(1)
})
