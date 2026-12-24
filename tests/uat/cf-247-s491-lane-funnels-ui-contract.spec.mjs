// Guards: CF-247 OPS/UI mandate (Platform Admin 8 Nov 2026 14:06): Firecrawl allowance, live remaining, floor and daily shares show in credits on the existing Services screen, and unknown shows "unknown", never 0 (the lane funnels tests were retired with the panel, UI-Untether-Cleanup, 25 Dec 2026)
// Desktop project (chromium-desktop). Mocked admin (tests/uat/support/admin-mock.mjs plus lane-funnel-mock.mjs); nothing reaches a real backend.
import { test, expect } from '@playwright/test'
import { openServiceDetails } from './support/cards.mjs'
import { mockAdmin } from './support/admin-mock.mjs'
import { mockLaneFunnels } from './support/lane-funnel-mock.mjs'

test.describe('Firecrawl allowance and spend on Services', () => {
  test('allowance, live remaining (flagged when above plan), last sync, floor, daily shares and usage show in credits, never money', async ({ page }) => {
    await mockAdmin(page); await mockLaneFunnels(page)
    await page.goto('/#models-services?tab=firecrawl')
    await openServiceDetails(page) // v2.16.12: service details sit in a fold below the summary
    const card = page.locator('[data-fc-acceptance]')
    await expect(card).toBeVisible()
    await card.getByRole('button', { name: /Firecrawl allowance and spend/ }).click()
    await expect(card.locator('[data-fc-tile="allowance"]')).toContainText('100,000 credits')
    await expect(card.locator('[data-fc-tile="remaining"]')).toContainText('100,228 credits')
    await expect(card.locator('[data-fc-tile="remaining"]')).toContainText('more credits left than the plan allowance')
    await expect(card.locator('[data-fc-tile="sync"]')).toContainText('firecrawl-credit')
    await expect(card.locator('[data-fc-floor]')).toContainText('20,000')
    await expect(card.locator('[data-fc-group="course_search"]')).toContainText('1,776')
    await expect(card.locator('[data-fc-group="reads"]')).toContainText('1,047')
    await expect(card.locator('[data-fc-usage-group="scholarships"]')).toContainText('unknown')
    await expect(card.locator('[data-fc-purposes]')).toContainText('scrape')
    await expect(card).not.toContainText(/\$|AUD|USD/)
  })
})
