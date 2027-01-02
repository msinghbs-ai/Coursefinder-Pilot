// Guards: AdmitNow-Field-Deadline, the button side (COORD-S1 UI-23 §2, 21 Dec 2026; Platform Admin approval by name 20 Dec 2026 22:55; S3-Build
// QA-1 21 Dec 01:08; S1-Build s2092): Admit now offers the application deadline beside the three basic fields and never ticks it by default; a request
// without fields still means the three basic fields; any choice with the deadline names its fields (deadline alone, and all four exactly, never an
// omission); the deadline's counts show as their own result row; ranks below Pipeline Operator see no Admit now.
import { test, expect } from '@playwright/test'
import { asRole } from './support/role-fixtures.mjs'
import { bridgeUniversityOnDemand, toggleOnDemand } from './support/university-ondemand-mock.mjs'

const RPC = 'https://example.supabase.co/rest/v1/rpc/'
const UNI = { id: 'p-a', name: 'Test University', country: 'AU' }
const ROW_UNI = { id: 'u1', name: 'Example University' } // the first Universities row of the admin fixture (admin-fixtures.mjs adaptersList)
const FIELDS = ['links', 'fees', 'intakes', 'deadline']
// each field's fixture writes; the university's receipts are the filled plus replaced rows of the fields asked for (release 81: one receipt per write)
const COUNTS = {
  links: { filled: 1, replaced: 0, unchanged: 3, failed: 0, held: {} },
  fees: { read: 4, filled: 1, replaced: 1, unchanged: 2, failed: 0, held: {} },
  intakes: { read: 4, filled: 0, replaced: 1, unchanged: 3, failed: 0, held: {} },
  deadline: { read: 4, filled: 1, replaced: 1, unchanged: 1, failed: 0, held: { PROOF_NOT_FROM_CONTAINER: 1 } },
}

const receiptsFor = (fields) => fields.reduce((n, f) => n + COUNTS[f].filled + COUNTS[f].replaced, 0)
async function admitServer(page, rank = 4, uni = UNI) {
  await asRole(page, rank)
  // s2399: the row's Admit step offers the fields the server names, those that are switched on ticked
  await bridgeUniversityOnDemand(page, ROW_UNI, { admit_fields: FIELDS.map((field) => ({ field, ready: field === 'links' ? null : true })) })
  await page.route(`${RPC}admin_provider_pick_v1`, (route) => {
    const b = route.request().postDataJSON() || {}
    // QA-1 02:18: each id is named as its own university, never as the card's
    return route.fulfill({ json: b.p_ids ? { named: b.p_ids.map((id) => ({ [UNI.id]: UNI, [ROW_UNI.id]: { ...ROW_UNI, country: 'AU' } })[id]).filter(Boolean) } : { found: [UNI] } })
  })
  const starts = []
  await page.route(`${RPC}admin_basic_admit_now_v1`, (r) => {
    starts.push((r.request().postDataJSON() || {}).p_request)
    return r.fulfill({ json: { request_id: `adm-${starts.length}`, state: 'running', refused: [] } })
  })
  // the status answers with the fields the request asked for (the three basic fields when it named none), as public.admit_now_status_v1 does
  await page.route(`${RPC}admit_now_status_v1`, (r) => {
    const id = (r.request().postDataJSON() || {}).p_request
    const asked = starts[Number(String(id).split('-')[1]) - 1]?.fields || ['links', 'fees', 'intakes']
    return r.fulfill({ json: { found: true, request_id: id, state: 'done', fields: asked,
      universities: [{ provider_id: uni.id, name: uni.name, courses: 4, state: 'done', receipts: receiptsFor(asked), ...Object.fromEntries(asked.map((f) => [f, COUNTS[f]])) }] } })
  })
  return starts
}
const ticked = async (panel, want) => {
  for (const f of FIELDS) {
    const box = panel.locator(`[data-admit-now-field-option="${f}"] input`)
    if (want.includes(f)) await expect(box).toBeChecked(); else await expect(box).not.toBeChecked()
  }
}
async function card(page) {
  await page.goto('/#data-delivery')
  const ac = page.locator('[data-admit-now-card]')
  await ac.locator('[data-provider-picker] input[type="search"]').fill('Test')
  await ac.getByRole('option', { name: /Test University/ }).click()
  return ac
}
const done = (panel, n) => expect(panel.locator(`[data-admit-now-result="adm-${n}"]`)).toHaveAttribute('data-admit-now-state', 'done')
// QA-1 02:18: the receipt total shown is the explicit total of the fixture's writes for the fields asked for
const receiptsShown = (panel, n) => expect(panel.locator('[data-admit-now-university-line]')).toContainText(`${n} ${n === 1 ? 'receipt' : 'receipts'} for the university`)

test('Data delivery › Admit now: Deadline is offered and not ticked; the default sends no fields (the three basic fields) and shows three rows', async ({ page }) => {
  const starts = await admitServer(page)
  const ac = await card(page)
  await expect(ac.locator('[data-admit-now-field-option]')).toHaveCount(4)
  await expect(ac.locator('[data-admit-now-field-option="deadline"]')).toContainText('Application deadline')
  await ticked(ac, ['links', 'fees', 'intakes'])
  await expect(ac.locator('[data-admit-now-deadline-help]')).toContainText('never used as a start date')
  await ac.locator('[data-admit-now-btn]').click()
  await done(ac, 1)
  expect(starts).toEqual([{ universities: [UNI.id] }])
  expect(Object.keys(starts[0])).not.toContain('fields')
  await receiptsShown(ac, 4)  // links 1, fees 2, intakes 1
  await expect(ac.locator('[data-admit-now-field]')).toHaveCount(3)
  await expect(ac.locator('[data-admit-now-field="deadline"]')).toHaveCount(0)
})

test('Data delivery › Admit now: Deadline alone sends fields ["deadline"] and shows its own counts with the held reason', async ({ page }) => {
  const starts = await admitServer(page)
  const ac = await card(page)
  for (const f of ['links', 'fees', 'intakes']) await ac.locator(`[data-admit-now-field-option="${f}"] input`).uncheck()
  await ac.locator('[data-admit-now-field-option="deadline"] input').check()
  await ticked(ac, ['deadline'])
  // QA 21 Dec 03:27: the card says what this request writes (only the deadline); its subtitle promises no fixed field set
  await expect(ac.locator('[data-admit-now-writes]')).toHaveText('This request writes the application deadline for every course of the chosen universities; no other field is written.')
  await expect(page.locator('[data-admit-now-card]')).not.toContainText('Write the official link, fees and intakes now')
  await ac.locator('[data-admit-now-btn]').click()
  await done(ac, 1)
  expect(starts).toEqual([{ universities: [UNI.id], fields: ['deadline'] }])
  await receiptsShown(ac, 2)  // deadline: filled 1, replaced 1
  const row = ac.locator('[data-admit-now-field="deadline"]')
  await expect(ac.locator('[data-admit-now-field]')).toHaveCount(1)
  const cells = row.locator('td')
  await expect(cells.nth(1)).toHaveText('Application deadline')
  await expect(cells.nth(2)).toHaveText('4') // read
  await expect(cells.nth(3)).toHaveText('1') // filled
  await expect(cells.nth(4)).toHaveText('1') // replaced
  await expect(row.locator('[data-admit-now-held="1"]')).toContainText('Proof not from container: 1')
  await expect(cells.nth(6)).toHaveText('1') // unchanged
  await expect(cells.nth(7)).toHaveText('0') // failed
})

test('Data delivery › Admit now: all four round-trip exactly (never an omission); Fees and Deadline send just those two, in order', async ({ page }) => {
  const starts = await admitServer(page)
  const ac = await card(page)
  await ac.locator('[data-admit-now-field-option="deadline"] input').check()
  await ticked(ac, FIELDS)
  await ac.locator('[data-admit-now-btn]').click()
  await done(ac, 1)
  expect(starts[0]).toEqual({ universities: [UNI.id], fields: ['links', 'fees', 'intakes', 'deadline'] })
  await receiptsShown(ac, 6)  // links 1, fees 2, intakes 1, deadline 2
  await expect(ac.locator('[data-admit-now-field]')).toHaveCount(4)
  await expect(ac.locator('[data-admit-now-fields] tbody tr').last()).toHaveAttribute('data-admit-now-field', 'deadline')
  // a field change clears the finished result; then Fees and Deadline only
  await ac.locator('[data-admit-now-field-option="links"] input').uncheck()
  await expect(ac.locator('[data-admit-now-result]')).toHaveCount(0)
  await ac.locator('[data-admit-now-field-option="intakes"] input').uncheck()
  await ticked(ac, ['fees', 'deadline'])
  await ac.locator('[data-admit-now-btn]').click()
  await done(ac, 2)
  expect(starts[1]).toEqual({ universities: [UNI.id], fields: ['fees', 'deadline'] })
  await receiptsShown(ac, 4)  // fees 2, deadline 2
  // unticking Deadline from the basic three plus Deadline returns to no fields at all
  await ac.getByRole('button', { name: 'New request' }).click()
  for (const f of ['links', 'intakes']) await ac.locator(`[data-admit-now-field-option="${f}"] input`).check()
  await ac.locator('[data-admit-now-field-option="deadline"] input').uncheck()
  await ticked(ac, ['links', 'fees', 'intakes'])
  await ac.locator('[data-admit-now-btn]').click()
  await done(ac, 3)
  expect(starts[2]).toEqual({ universities: [UNI.id] })
  await receiptsShown(ac, 4)
})

test('Admit now, all universities and chosen courses: the Deadline choice is named for every scope', async ({ page }) => {
  const starts = await admitServer(page)
  const ac = await card(page)
  await ac.locator('[data-admit-now-all]').check()
  await ac.locator('[data-admit-now-field-option="deadline"] input').check()
  await ac.locator('[data-admit-now-btn]').click()
  await done(ac, 1)
  expect(starts[0]).toEqual({ universities: 'all', fields: ['links', 'fees', 'intakes', 'deadline'] })
  await ac.getByRole('button', { name: 'New request' }).click()
  await ac.locator('[data-admit-now-courses]').check()
  await ac.locator('[data-admit-now-codes]').fill('C-1, C-2')
  for (const f of ['links', 'fees', 'intakes']) await ac.locator(`[data-admit-now-field-option="${f}"] input`).uncheck()
  await ac.locator('[data-admit-now-btn]').click()
  await expect.poll(() => starts.length).toBe(2)
  expect(starts[1]).toEqual({ courses: ['C-1', 'C-2'], fields: ['deadline'] })
})

// Guards: UI-18 §2, UI-23 §2 and release 89 §2 (s2096; S3-Build QA 21 Dec 06:27): with chosen courses, the scope note, the "this request writes"
// line and the posted fields come from one field choice: links, the deadline and intake replacement are the chosen courses' only; fees and empty
// intake fills reach every course of their universities; the fresh read is stated on its own. Changing the choice in the card never leaves a stale line.
test('Admit now, chosen courses C-1 and C-2: note, status line and posted fields agree for Deadline only, fees only, both, and all four', async ({ page }) => {
  const starts = await admitServer(page)
  const ac = await card(page)
  await ac.locator('[data-admit-now-courses]').check()
  await ac.locator('[data-admit-now-codes]').fill('C-1, C-2')
  const note = ac.locator('[data-admit-now-course-scope]'), line = ac.locator('[data-admit-now-writes]')
  const choose = async (want) => { for (const f of FIELDS) { const box = ac.locator(`[data-admit-now-field-option="${f}"] input`); if (want.includes(f)) await box.check(); else await box.uncheck() } }
  const READ = 'The fresh read in the reader container covers each chosen course\'s whole university; it writes nothing by itself.'
  const CASES = [
    [['deadline'], 'This request writes the application deadline for the chosen courses only; no other field is written.', 'the application deadline', null],
    [['fees'], 'This request writes fees for every course of their universities; no other field is written.', null, 'fees'],
    [['fees', 'deadline'], 'This request writes the application deadline for the chosen courses only, and fees for every course of their universities; no other field is written.', 'the application deadline', 'fees'],
    [FIELDS, 'This request writes the official link, the replacement of an intake\'s date and the application deadline for the chosen courses only, and fees and intake dates filled where empty for every course of their universities; no other field is written.',
      'the official link, the replacement of an intake\'s date and the application deadline', 'fees and intake dates filled where empty'],
  ]
  // every choice in turn without leaving the card, then each posted
  for (const [want, status, chosen, uni] of CASES) {
    await choose(want)
    await expect(line, want.join('+')).toHaveText(status)
    await expect(line).toHaveAttribute('data-admit-now-writes', want.join(','))
    await expect(note).toHaveAttribute('data-admit-now-course-scope', want.join(','))
    if (chosen) await expect(note.locator('[data-admit-now-reach-chosen]')).toHaveText(`Limited to the chosen courses: ${chosen}.`)
    else await expect(note.locator('[data-admit-now-reach-chosen]')).toHaveCount(0)
    if (uni) await expect(note.locator('[data-admit-now-reach-university]')).toHaveText(`Admitted for every course of each chosen course's university, not only the chosen ones: ${uni}.`)
    else await expect(note.locator('[data-admit-now-reach-university]')).toHaveCount(0)
    await expect(note.locator('[data-admit-now-reach-read]')).toHaveText(READ)
    // no stale wider-write promise: a fees-free choice never mentions fees; a deadline-free choice never mentions the deadline
    for (const f of ['fees', 'deadline']) if (!want.includes(f)) { await expect(note).not.toContainText(f === 'fees' ? 'fees' : 'deadline'); await expect(line).not.toContainText(f === 'fees' ? 'fees' : 'deadline') }
  }
  for (const [n, [want]] of CASES.entries()) {
    if (n > 0) await ac.getByRole('button', { name: 'New request' }).click()
    await choose(want)
    await ac.locator('[data-admit-now-btn]').click()
    await done(ac, n + 1)
    expect(starts[n]).toEqual({ courses: ['C-1', 'C-2'], fields: want })
  }
  // links alone: chosen courses only, and no fresh read
  await ac.getByRole('button', { name: 'New request' }).click()
  await choose(['links'])
  await expect(line).toHaveText('This request writes the official link for the chosen courses only; no other field is written.')
  await expect(note.locator('[data-admit-now-reach-read]')).toHaveCount(0)
  await choose([])
  await expect(line).toHaveText('Tick at least one field.')
  await expect(note).toHaveText('Tick at least one field to see which courses it reaches.')
})

test('Reader workbench › Universities row: Admit now with Deadline alone asks for that university and that field', async ({ page }) => {
  const starts = await admitServer(page, 4, ROW_UNI)
  await page.goto('/#layer-2-discovery?tab=universities')
  const row = page.locator('[data-adapter-row]').first(); const pid = await row.getAttribute('data-adapter-row')
  expect(pid).toBe(ROW_UNI.id)
  await toggleOnDemand(page, pid)
  const ap = page.locator(`[data-admit-now-row-panel="${pid}"]`)
  await ticked(ap, FIELDS)
  // QA 21 Dec 03:27: the row says what the ticked fields are, never the basic three when only Deadline is ticked
  await expect(ap.locator('[data-admit-now-writes]')).toHaveText('This request writes the official link, fees, intakes and the application deadline for every course of this university; no other field is written.')
  for (const f of FIELDS) await ap.locator(`[data-admit-now-field-option="${f}"] input`).uncheck()
  await expect(ap.locator('[data-admit-now-writes]')).toHaveText('Tick at least one field.')
  await ap.locator('[data-admit-now-field-option="deadline"] input').check()
  await expect(ap.locator('[data-admit-now-writes]')).toHaveText('This request writes the application deadline for every course of this university; no other field is written.')
  await ap.locator('[data-admit-now-btn]').click()
  await done(ap, 1)
  expect(starts).toEqual([{ universities: [ROW_UNI.id], fields: ['deadline'] }])
  await expect(ap.locator('[data-admit-now-field="deadline"]')).toContainText(ROW_UNI.name)
  await expect(ap).toHaveAttribute('aria-label', `Admit now: ${ROW_UNI.name}`)
  await expect(ap.locator('[data-admit-now-result]')).not.toContainText(UNI.name)
  await receiptsShown(ap, 2)
})

// Guards: UI-24 §3 and Amendment 3 (S3-Build QA 21 Dec 2026 07:31): the Universities row's all-four request names that row's university only.
// Select u1, tick all four on its row: the request carries u1 and the four fields, the status for that request answers u1, every result row names
// Example University, the card's fixture name never appears, and the panel shows the six receipts once. Desktop here; the phone run is the
// @responsive twin below (it first asserts phone width).
async function rowAllFour(page) {
  const starts = await admitServer(page, 4, ROW_UNI)
  await page.goto('/#layer-2-discovery?tab=universities')
  const row = page.locator('[data-adapter-row]').first(); const pid = await row.getAttribute('data-adapter-row')
  expect(pid).toBe(ROW_UNI.id)
  await toggleOnDemand(page, pid)
  const ap = page.locator(`[data-admit-now-row-panel="${pid}"]`)
  await ap.locator('[data-admit-now-field-option="deadline"] input').check()
  await ticked(ap, FIELDS)
  await expect(ap.locator('[data-admit-now-writes]')).toHaveText('This request writes the official link, fees, intakes and the application deadline for every course of this university; no other field is written.')
  await ap.locator('[data-admit-now-btn]').click()
  await done(ap, 1)
  expect(starts).toEqual([{ universities: [ROW_UNI.id], fields: FIELDS }])
  await expect(ap).toHaveAttribute('aria-label', `Admit now: ${ROW_UNI.name}`)
  for (const f of FIELDS) await expect(ap.locator(`[data-admit-now-field="${f}"]`), f).toContainText(ROW_UNI.name)
  await expect(ap.locator('[data-admit-now-result]')).not.toContainText(UNI.name)
  await expect(page.getByText(UNI.name)).toHaveCount(0)
  await receiptsShown(ap, receiptsFor(FIELDS))
  await expect(ap.locator('[data-admit-now-university-line]')).toHaveCount(1)
  await expect(ap.getByText(`${receiptsFor(FIELDS)} receipts for the university`)).toHaveCount(1)
  return ap
}
test('Reader workbench › Universities row: Admit now with all four fields asks for that university only, and every result row names it', async ({ page }) => {
  expect(receiptsFor(FIELDS)).toBe(6)
  await rowAllFour(page)
})
test('phone width: the Universities row all-four result names the row university on every row, six receipts once @responsive', async ({ page }) => {
  expect(page.viewportSize().width).toBeLessThan(500)
  const ap = await rowAllFour(page)
  for (const f of FIELDS) await expect(ap.locator(`[data-admit-now-field="${f}"]`), f).toBeVisible()
})

for (const rank of [1, 2, 3]) {
  test(`rank ${rank}: no Admit now card on Data delivery and no Admit now on a Universities row, so no Deadline choice`, async ({ page }) => {
    const starts = await admitServer(page, rank)
    await page.goto('/#data-delivery')
    await expect(page.locator('h1, [data-page-title]').first()).toBeVisible()
    await expect(page.locator('[data-admit-now-card]')).toHaveCount(0)
    await expect(page.locator('[data-admit-now-field-option="deadline"]')).toHaveCount(0)
    await page.goto('/#layer-2-discovery?tab=universities')
    await expect(page.locator('[data-university-ondemand-row]')).toHaveCount(0)
    expect(starts).toHaveLength(0)
  })
}
