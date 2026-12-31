// Guards: CF-247 OPS/UI mandate (Platform Admin 8 Nov 2026 14:06): the Firecrawl allowance card works at phone width (G4 @responsive on the phone project only; the lane funnels tests were retired with the panel, UI-Untether-Cleanup, 25 Dec 2026)
// These tests run on the phone project only (chromium-mobile, Pixel 7, 412 px; `@responsive`). Each first asserts it really is at phone width.
// Mocked admin (tests/uat/support/admin-mock.mjs plus lane-funnel-mock.mjs); nothing reaches a real backend.
import { test, expect } from '@playwright/test'
import { openServiceDetails } from './support/cards.mjs'
import { mockAdmin } from './support/admin-mock.mjs'
import { mockLaneFunnels } from './support/lane-funnel-mock.mjs'

const PHONE_MAX = 480
async function atPhoneWidth(page) {
  const w = page.viewportSize()?.width || 9999
  expect(w, 'this test must run at phone width (chromium-mobile)').toBeLessThanOrEqual(PHONE_MAX)
  return w
}
const pageOverflow = (page) => page.evaluate(() => document.documentElement.scrollWidth - innerWidth)

test.describe('Firecrawl allowance and spend on a phone @responsive', () => {
  test('Firecrawl allowance and spend: the tiles and tables fit the phone, credits only', async ({ page }) => {
    await mockAdmin(page); await mockLaneFunnels(page)
    const w = await atPhoneWidth(page)
    await page.goto('/#models-services?tab=firecrawl')
    await openServiceDetails(page) // v2.16.12: service details sit in a fold below the summary
    const card = page.locator('[data-fc-acceptance]')
    await expect(card).toBeVisible()
    await card.getByRole('button', { name: /Firecrawl allowance and spend/ }).click()
    const rem = card.locator('[data-fc-tile="remaining"]')
    await expect(rem).toContainText('100,228 credits')
    const b = await rem.boundingBox()
    expect(b.x).toBeGreaterThanOrEqual(-1)
    expect(b.x + b.width).toBeLessThanOrEqual(w + 1)
    await expect(card.locator('[data-fc-group="reads"]')).toBeVisible()
    await expect(card).not.toContainText(/\$|AUD|USD/)
    expect(await pageOverflow(page)).toBeLessThanOrEqual(1)
  })
})
