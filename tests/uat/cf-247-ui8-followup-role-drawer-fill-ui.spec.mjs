// Guards: UI-27 and Amendment 3 of the V743 UI spec (COORD-S1 UI-8 follow-up, Pilot #2437; S3-Build QA 21 Dec 2026 06:27): the shell names the same
// role and rank the page notice names (Pipeline Operator, rank 4); at phone width the menu drawer opens to its first and last entries and, once
// closed, no longer covers the page title at ranks 4 and 6; Stalled fields › Fill now shows its outcome in the status line above the rows; Release
// holds and fill stays disabled until a reason is written; the stalled list read as populated, empty and unreadable (unknown, never zero).
// Mocked admin (support/role-fixtures.mjs, admin-mock.mjs, data-delivery-mock.mjs); nothing reaches a real backend.
import { test, expect } from '@playwright/test'
import { asRole, ROLE } from './support/role-fixtures.mjs'
import { mockDataDelivery } from './support/data-delivery-mock.mjs'

const RPC = 'https://example.supabase.co/rest/v1/rpc/'
const OVERVIEW = { register: [{ field: 'duration', label: 'Duration', level: 'course', group: 'Course', reader: 'register', fills: 'CRICOS', target_pct: 80 }],
  courses_by_country: [{ field: 'duration', country: 'NZ', total: 10, filled: 4 }], providers_by_country: [], crosscheck: [], can_manage: true, can_decide: true }
const STALLED = { days: 7, min_points: 1, gap_points: 30, can_fill: true, can_release: true, items: [
  { country: 'NZ', field: 'duration', label: 'Duration', reason: 'flat', cause: 'not_stated', causes: { not_stated: 6 }, pct: 40, target: 80, pct_ago: 40, moved: 0,
    action: 'Add a reader rule for the duration line, then release holds and fill.', top_providers: [], can_fill: true }] }

/** admin_field_coverage: the overview, and the stalled list in the state asked for; Fill now and Release answer as the server does. */
async function coverage(page, state = 'populated') {
  const calls = []
  await page.route(`${RPC}admin_field_coverage`, (r) => {
    const b = r.request().postDataJSON?.() || {}; calls.push(b)
    if (b.p_action === 'overview') return r.fulfill({ json: OVERVIEW })
    if (b.p_action === 'stalled') {
      if (state === 'unreadable') return r.fulfill({ status: 500, json: { message: 'statement timeout' } })
      return r.fulfill({ json: state === 'empty' ? { ...STALLED, items: [] } : STALLED })
    }
    if (b.p_action === 'fill_now') return r.fulfill({ json: { items: 12 } })
    if (b.p_action === 'release_and_fill') return r.fulfill({ json: { items: 12, released: 3 } })
    return r.fulfill({ json: { items: [] } })
  })
  return calls
}

test('rank 4: the shell and the page notice name the same role and rank (Pipeline Operator, rank 4)', async ({ page }) => {
  await asRole(page, 4)
  await page.goto('/#reader-workbench?tab=workbench')
  const notice = page.locator('[data-tab-handoff]')
  await expect(notice).toContainText(`You are signed in as ${ROLE[4][1]} (rank 4)`)
  await expect(page.locator('[data-topbar-role]')).toHaveAttribute('data-topbar-role', ROLE[4][1])
  await expect(page.locator('.m-role-pill')).toHaveText(ROLE[4][1])
  await expect(page.locator('[data-topbar-role]')).not.toContainText('Viewer')
})

for (const rank of [4, 6]) test(`phone, rank ${rank}: the drawer shows its first and last entries, then closes clear of the page title @responsive`, async ({ page }) => {
  expect(page.viewportSize().width, 'phone width').toBeLessThanOrEqual(480)
  await asRole(page, rank); await mockDataDelivery(page); await coverage(page)
  await page.goto('/#data-delivery?fold=fill-gaps&country=NZ&field=duration')
  const title = page.getByRole('heading', { level: 1 }).first()
  await expect(title).toBeVisible()
  const toggle = page.getByRole('button', { name: 'Open menu' })
  await toggle.click()
  const nav = page.locator('[data-ui-admin-nav]'), entries = nav.locator('[data-nav-page]')
  // S3-Build QA 21 Dec 07:31: on the screen, not only rendered: the first entry in the viewport when the drawer opens, the last after scrolling to it
  await expect(entries.first()).toBeVisible()
  await expect(entries.first()).toBeInViewport()
  await entries.last().scrollIntoViewIfNeeded()
  await expect(entries.last()).toBeVisible()
  await expect(entries.last()).toBeInViewport()
  await toggle.click()
  await expect(toggle).toHaveAttribute('aria-expanded', 'false')
  // closed means off the screen or hidden: nothing of the drawer overlaps the title once its transition ends
  await expect.poll(async () => {
    const [n, t] = [await nav.boundingBox(), await title.boundingBox()]
    return !n || !(await nav.isVisible()) || n.x + n.width <= t.x || n.y + n.height <= t.y
  }, { timeout: 5000 }).toBe(true)
  const t = await title.boundingBox()
  expect(t.x, 'the title starts on the screen').toBeGreaterThanOrEqual(0)
  // S3-Build QA 21 Dec 07:31: an element must be found there (null never passes), and its closest h1 must be the tested title itself
  const want = (await title.innerText()).trim()
  expect(want.length).toBeGreaterThan(0)
  const atLeft = await page.evaluate(({ x, y }) => {
    const el = document.elementFromPoint(x, y)
    if (!el) return { found: false, h1: null }
    const h = el.closest('h1')
    return { found: true, h1: h ? h.innerText.trim() : null }
  }, { x: t.x + 2, y: t.y + t.height / 2 })
  expect(atLeft, 'the title, not the drawer, is at its own left edge').toEqual({ found: true, h1: want })
})

test('Stalled fields: Fill now shows its outcome above the rows; Release holds and fill waits for a reason', async ({ page }) => {
  await asRole(page, 6); await mockDataDelivery(page); const calls = await coverage(page)
  await page.goto('/#data-delivery?fold=fill-gaps&country=NZ&field=duration')
  const card = page.locator('[data-stalled-fields]')
  const row = card.locator('[data-stalled="flat"]')
  await expect(row).toContainText('Duration')
  const release = row.getByRole('button', { name: 'Release holds and fill' })
  await expect(release).toBeDisabled()
  await row.getByRole('button', { name: 'Fill now' }).click()
  const status = card.locator('p[role="status"]').filter({ hasText: 'task started' })
  await expect(status).toContainText('Duration (New Zealand): task started with 12 item(s). Progress is in Task manager.')
  // the status sits above the table, so a crop of the row and its status shows both
  const [s, t] = [await status.boundingBox(), await card.locator('[data-stalled-table]').boundingBox()]
  expect(s.y + s.height).toBeLessThanOrEqual(t.y)
  expect(calls.find((c) => c.p_action === 'fill_now').p_args).toEqual({ country: 'NZ', field: 'duration', reason: '' })
  // Release stays disabled with a short reason and opens with one long enough
  await card.getByLabel('Reason for releasing holds').fill('abc')
  await expect(release).toBeDisabled()
  await card.getByLabel('Reason for releasing holds').fill('new reader rule for duration')
  await expect(release).toBeEnabled()
})

for (const [state, want, chip] of [['empty', 'No field is stalled.', '0 not moving · 0 in all'], ['unreadable', 'could not be read just now, so they are unknown, not zero', 'unknown']])
  test(`Stalled fields read ${state}: ${chip}`, async ({ page }) => {
    await asRole(page, 6); await mockDataDelivery(page); await coverage(page, state)
    await page.goto('/#data-delivery?fold=fill-gaps&country=NZ&field=duration')
    const card = page.locator('[data-stalled-fields]')
    await expect(card).toContainText(want)
    await expect(card).toContainText(chip)
    await expect(card.getByRole('button', { name: 'Fill now' })).toHaveCount(0)
  })
