// Guards: UI-27 and Amendment 3 of the V743 UI spec (COORD-S1 UI-8 follow-up, Pilot #2437; S3-Build QA 21 Dec 2026 06:27): the shell names the same
// role and rank the page notice names (Pipeline Operator, rank 4); at phone width the menu drawer opens to its first and last entries and, once
// closed, no longer covers the page title at ranks 4 and 6.
// UI-Untether-Cleanup (25 Dec 2026): the Stalled fields tests went with the fold they guarded.
// Mocked admin (support/role-fixtures.mjs, admin-mock.mjs, data-delivery-mock.mjs); nothing reaches a real backend.
import { test, expect } from '@playwright/test'
import { asRole, ROLE } from './support/role-fixtures.mjs'
import { mockDataDelivery } from './support/data-delivery-mock.mjs'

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
  await asRole(page, rank); await mockDataDelivery(page)
  await page.goto('/#data-delivery')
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
