import { PAGES } from '../../../src/nav-map.js' // UI-V743-Navigation: labels and addresses come from the menu map
// v2.15.200: every card starts collapsed. Opens the collapsed cards on the page (top level first, then any that appear).
export async function openCards(page, scope = 'body') {
  await page.locator(`${scope} .cf-card-toggle`).first().waitFor()
  for (let i = 0; i < 6; i++) {
    const closed = page.locator(`${scope} .cf-card-toggle[aria-expanded="false"]`)
    const n = await closed.count()
    if (!n) return
    for (let k = n - 1; k >= 0; k--) await closed.nth(k).click()
    await page.waitForTimeout(150)
  }
}
// v2.16.12: Services & limits shows one summary row per service; each service card keeps its switch, limits and settings in a fold. Opens them.
export async function openServiceDetails(page, scope = 'body') {
  await page.locator(`${scope} details[data-fold^="service-details:"]`).first().waitFor()
  const closed = page.locator(`${scope} details[data-fold^="service-details:"]:not([open]) > summary`)
  for (let n = await closed.count(); n > 0; n = await closed.count()) { await closed.first().click(); await page.waitForTimeout(50) }
}
export async function openCard(page, id) {
  const t = page.locator(`[data-card="${id}"] .cf-card-toggle`)
  if ((await t.getAttribute('aria-expanded')) !== 'true') await t.click()
}

// v2.15.200: Layer 2 › Adapters. Opens one university's row and then the named blocks (switch, build, schedule, central, fees, hosted, firecrawl, history, courses).
export async function openAdapter(page, id, blocks = []) {
  await page.goto(`/#${PAGES.readers.slug}?tab=universities`) // UI-V743-Navigation: Reader workbench › Universities
  await page.locator('[data-adapters-list] select[aria-label="Provider kind"]').selectOption('any')
  const row = page.locator(`[data-adapter-row="${id}"]`)
  await row.locator('.adp-row-head .adp-row-name').click()
  for (const b of blocks) await row.locator(`[data-ad-block="${b}"] > .adp-row-name`).click()
  return row
}

// SS-020 step 2 (Decision 269, 3 Nov 2026): Scheduled jobs › Automations areas start closed. Opens every area on the page.
// v2.16.39 (Platform Admin 18 Nov 2026 12:50): retired legacy jobs are hidden until "Show retired legacy jobs" is ticked; { retired: true } ticks it first.
export async function openAutomationAreas(page, { retired = false } = {}) {
  if (retired) await page.locator('[data-au-show-retired]').check()
  await page.locator('[data-area-toggle]').first().waitFor()
  const closed = page.locator('[data-area-toggle][aria-expanded="false"]')
  for (let n = await closed.count(); n > 0; n = await closed.count()) await closed.first().click()
}
