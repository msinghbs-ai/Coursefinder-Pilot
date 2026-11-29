// Guards: Detailed Design Workstream DW-20 (PageSearch), DW-31 (Guides and UI catalogue) remaining acceptance A7 role restrictions and A8 measured 412 px phone acceptance (Platform Admin 29 Nov 2026 17:39 AEDT, "use the existing authenticated deployed Playwright/CI runner"; docs/platform/UI-CATALOGUE.md Page search and Guides): on the live production Admin, signed in as the existing UAT accounts (rank 6 Platform Admin, rank 4 Pipeline Operator, rank 2 Counsellor), no menu item, tab, page-search result or guide screen is offered above the signed-in role, a page or tab above the role names who opens it, and at the phone project's measured 412 px width the menu, page search and guide read and work with no sideways scroll. Read-only: nothing is saved or changed. No credentials, roles or mock substitutes are added.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'
import { PAGES, SECTIONS, SEARCH_PAGES, canOpen, allowedTabs, hrefFor } from '../../src/nav-map.js'
import { attachRuntimeEvidence, assertNoServerErrors, loginAsUatUser, milestoneScreenshot, observeRuntime, writeRunEnvironment } from './support/runtime-evidence.mjs'

// the existing authorised accounts (support/runtime-evidence.mjs UAT_ACCOUNTS); ranks 1, 3 and 5 have no account and are reported as not testable
const RANKS = [6, 4, 2]
const WHO = { 6: 'platform-admin', 4: 'pipeline-operator', 2: 'counsellor' }
const ROLE = { 6: /Platform Admin/i, 4: /Pipeline Operator/i, 2: /Counsellor/i }
const MENU_PAGES = SECTIONS.flatMap((s) => s.pages)

const measured = (page) => page.evaluate(() => ({ innerWidth: window.innerWidth, innerHeight: window.innerHeight, clientWidth: document.documentElement.clientWidth, scrollWidth: document.documentElement.scrollWidth, devicePixelRatio: window.devicePixelRatio, userAgent: navigator.userAgent.slice(0, 90) }))

const evidence = (testInfo, who, rows) => {
  const dir = path.resolve('uat-artifacts')
  fs.mkdirSync(dir, { recursive: true })
  const file = path.join(dir, `dw20-31-${testInfo.project.name}-${who}.md`)
  fs.writeFileSync(file, rows.join('\n') + '\n')
  testInfo.attach(`evidence ${who}`, { path: file, contentType: 'text/markdown' })
  for (const r of rows) console.log(`dw20-31 evidence ${testInfo.project.name} ${who} ${r}`)
}

const navItems = (page) => page.locator('a[data-nav-page]').evaluateAll((els) => els.map((e) => e.getAttribute('data-nav-page')))

async function signedIn(page, rank) {
  try {
    await loginAsUatUser(page, rank)
    await expect(page.locator('.m-role-pill'), `rank ${rank} role pill`).toContainText(ROLE[rank], { timeout: 45_000 })
  } catch (e) {
    // say what the screen showed, so a failed sign-in is diagnosed from the run log (no credentials are printed)
    const text = await page.locator('body').innerText().catch(() => '(no body)')
    console.log(`dw20-31 evidence sign-in rank ${rank} failed at ${page.url()}: ${text.replace(/\s+/g, ' ').slice(0, 700)}`)
    throw e
  }
}

test.describe('DW-20 and DW-31 remaining acceptance on the live Admin @deployed', () => {
  test.beforeAll(async () => {
    if (!process.env.UAT_BASE_URL) throw new Error('UAT_BASE_URL is required for deployed acceptance.')
    await writeRunEnvironment({ suite: 'cf-247-s1385-dw20-31-roles-and-phone' })
  })

  for (const rank of RANKS) {
    test(`A7 role restrictions at rank ${rank} (${WHO[rank]}), desktop`, async ({ page }, testInfo) => {
      test.skip(testInfo.project.name !== 'chromium-desktop', 'the role checks run once, at desktop width')
      test.setTimeout(300_000)
      const runtime = observeRuntime(page)
      const rows = []
      await signedIn(page, rank)
      const vp = await measured(page)
      rows.push(`- role: ${(await page.locator('.m-role-pill').innerText()).replace(/\s+/g, ' ')}; rank under test ${rank}; url ${page.url()}; viewport ${JSON.stringify(vp)}`)

      // 1. the menu offers exactly the pages the role may open
      const offered = await navItems(page)
      const expected = MENU_PAGES.filter((k) => canOpen(k, rank))
      const above = offered.filter((k) => !canOpen(k, rank))
      rows.push(`- A7.1 menu offers ${offered.length} pages; expected for the role ${expected.length}; offered above the role: ${above.join(', ') || 'none'}; missing for the role: ${expected.filter((k) => !offered.includes(k)).join(', ') || 'none'}`)
      expect(above, 'no menu item above the signed-in role').toEqual([])
      expect(expected.filter((k) => !offered.includes(k)), 'every page the role may open is in the menu').toEqual([])
      await milestoneScreenshot(page, testInfo, `a7-menu-rank${rank}`)

      // 2. a page above the role names who opens it and shows no page body
      const restrictedPages = Object.keys(PAGES).filter((k) => !canOpen(k, rank))
      for (const k of restrictedPages) {
        await page.goto('/' + hrefFor(k))
        await expect(page.locator('[data-handoff]').first(), `${k} is above rank ${rank}`).toBeVisible({ timeout: 45_000 })
      }
      rows.push(`- A7.2 pages above the role (${restrictedPages.length}) each show the handoff text: ${restrictedPages.join(', ') || 'none'}`)
      if (restrictedPages.length) await milestoneScreenshot(page, testInfo, `a7-page-handoff-rank${rank}`)

      // 3. a tab above the role names who opens it and shows another tab; page search offers no tab above the role
      let tabsAbove = 0, searchChecks = 0
      for (const k of SEARCH_PAGES.filter((p) => canOpen(p, rank))) {
        const p = PAGES[k], allowed = allowedTabs(p, rank), restricted = (p.tabs || []).filter((t) => rank < t.min)
        for (const t of restricted) {
          // the tab is requested by name (a page's first tab is its default and is not written into the address)
          await page.goto(`/#${p.slug}?tab=${t.key}`)
          await expect(page.locator('[data-tab-handoff]').first(), `${k} › ${t.label} is above rank ${rank}`).toBeVisible({ timeout: 45_000 })
          const selected = await page.locator('[role="tab"][aria-selected="true"]').allInnerTexts()
          expect(selected.join('|'), 'the tab above the role is not the shown one').not.toContain(t.label)
          tabsAbove++
        }
        await page.goto('/' + hrefFor(k))
        const input = page.locator('[data-page-search-input]')
        await expect(input, `${p.label} has page search`).toBeVisible({ timeout: 60_000 })
        for (const t of restricted) {
          await input.fill(t.label)
          await page.waitForTimeout(500)
          const tabRows = await page.locator('[data-ps-kind="tab"] strong').allInnerTexts()
          expect(tabRows.map((x) => x.trim().toLowerCase()), `page search on ${p.label} offers no tab above rank ${rank}`).not.toContain(t.label.toLowerCase())
          searchChecks++
        }
        const other = allowed.find((t) => t.key !== (allowed[0] || {}).key)
        if (other) {
          await input.fill(other.label)
          await expect(page.locator('[data-ps-kind="tab"] strong').filter({ hasText: other.label }).first(), `page search on ${p.label} offers ${other.label}`).toBeVisible({ timeout: 20_000 })
          searchChecks++
        }
        await input.fill('')
      }
      rows.push(`- A7.3 tabs above the role show the handoff and are not opened: ${tabsAbove}; page-search checks (no tab above the role offered, a permitted tab offered): ${searchChecks} across ${SEARCH_PAGES.filter((p) => canOpen(p, rank)).join(', ')}`)

      // 4. guide: the signed-in rank is stated, its role guide is its own, and a screen above the role says so
      await page.goto('/' + hrefFor('guide'))
      await expect(page.locator('[data-platform-guide]')).toBeVisible({ timeout: 60_000 })
      await expect(page.getByText(`You are signed in at rank ${rank}`)).toBeVisible()
      const mine = Number(await page.locator('#pg-myrole').getAttribute('data-guide-role'))
      expect(mine, 'the role guide shown is at or below the rank').toBeLessThanOrEqual(rank)
      let screens = 0, flagged = 0
      for (const art of await page.locator('[data-guide-screen]').all()) {
        const k = await art.getAttribute('data-guide-screen')
        const says = (await art.locator('.pg-screen-head em').count()) > 0
        expect(says, `guide screen ${k} says 'needs a higher role' exactly when the role cannot open it`).toBe(!canOpen(k, rank))
        screens++; if (says) flagged++
      }
      rows.push(`- A7.4 guide: 'You are signed in at rank ${rank}' shown; role guide for rank ${mine}; ${screens} screen entries, ${flagged} marked 'needs a higher role' (all and only those above the role)`)
      await milestoneScreenshot(page, testInfo, `a7-guide-rank${rank}`)

      rows.push(`- result: PASS (rank ${rank}); ranks 1, 3 and 5 have no existing UAT account and are not tested`)
      evidence(testInfo, WHO[rank], rows)
      await attachRuntimeEvidence(testInfo, runtime)
      assertNoServerErrors(runtime)
    })
  }

  for (const rank of RANKS) {
    test(`A8 measured 412 px phone at rank ${rank} (${WHO[rank]}) @responsive`, async ({ page }, testInfo) => {
      test.setTimeout(300_000)
      const runtime = observeRuntime(page)
      const rows = []
      await signedIn(page, rank)
      let vp = await measured(page)
      rows.push(`- role: ${(await page.locator('.m-role-pill').innerText()).replace(/\s+/g, ' ')}; rank ${rank}; url ${page.url()}; measured viewport ${JSON.stringify(vp)}`)
      expect(vp.innerWidth, 'the phone project is measured at 412 px').toBe(412)
      expect(vp.scrollWidth, 'no sideways scroll after sign-in').toBeLessThanOrEqual(vp.clientWidth + 1)

      // menu opens and offers the role's pages
      const toggle = page.locator('[data-ui-admin-shell] .ui-nav-toggle')
      await expect(toggle, 'the menu button is shown at phone width').toBeVisible()
      await toggle.click()
      await expect(page.locator('.ui-admin')).toHaveClass(/is-open/)
      const offered = await navItems(page)
      expect(offered.filter((k) => !canOpen(k, rank)), 'no menu item above the role').toEqual([])
      const firstItem = page.locator('a[data-nav-page]').first()
      await expect(firstItem).toBeVisible()
      rows.push(`- A8.1 menu opens at 412 px and offers ${offered.length} pages, none above the role`)
      await milestoneScreenshot(page, testInfo, `a8-menu-rank${rank}`, { fullPage: false })
      await toggle.click()

      // page search: reachable, inside the viewport, finds a permitted tab and opens it
      const k = SEARCH_PAGES.find((p) => canOpen(p, rank) && allowedTabs(PAGES[p], rank).length > 1)
      expect(k, `rank ${rank} opens a page with page search and at least two tabs`).toBeTruthy()
      const p = PAGES[k], allowed = allowedTabs(p, rank), target = allowed[1]
      await page.goto('/' + hrefFor(k))
      const input = page.locator('[data-page-search-input]')
      await expect(input).toBeVisible({ timeout: 60_000 })
      const box = await input.boundingBox()
      expect(box && box.x >= 0 && box.x + box.width <= 412, `the search box fits 412 px: ${JSON.stringify(box)}`).toBe(true)
      await input.fill(target.label)
      const hit = page.locator('[data-ps-kind="tab"]').filter({ hasText: target.label }).first()
      await expect(hit).toBeVisible({ timeout: 20_000 })
      const hb = await hit.boundingBox()
      expect(hb && hb.x >= 0 && hb.x + hb.width <= 412, `the result fits 412 px: ${JSON.stringify(hb)}`).toBe(true)
      await milestoneScreenshot(page, testInfo, `a8-search-rank${rank}`, { fullPage: false })
      await hit.locator('button').click()
      await expect(page.locator('[role="tab"][aria-selected="true"]').filter({ hasText: target.label }).first(), `search opened ${target.label}`).toBeVisible({ timeout: 30_000 })
      vp = await measured(page)
      expect(vp.scrollWidth, 'no sideways scroll after the search opens a tab').toBeLessThanOrEqual(vp.clientWidth + 1)
      rows.push(`- A8.2 page search on ${p.label} at 412 px: box ${JSON.stringify(box)}; result '${target.label}' fits (${JSON.stringify(hb)}); choosing it opened the tab; scrollWidth ${vp.scrollWidth} <= clientWidth ${vp.clientWidth}`)
      await milestoneScreenshot(page, testInfo, `a8-search-opened-rank${rank}`)

      // guide: reads at 412 px, a screen entry opens, no sideways scroll
      await page.goto('/' + hrefFor('guide'))
      await expect(page.locator('[data-platform-guide]')).toBeVisible({ timeout: 60_000 })
      const head = page.locator('.pg-screen-head').first()
      await head.scrollIntoViewIfNeeded()
      await head.click()
      await expect(head).toHaveAttribute('aria-expanded', 'true')
      vp = await measured(page)
      expect(vp.scrollWidth, 'no sideways scroll in the guide').toBeLessThanOrEqual(vp.clientWidth + 1)
      rows.push(`- A8.3 guide at 412 px: opens; a screen entry expands; scrollWidth ${vp.scrollWidth} <= clientWidth ${vp.clientWidth}`)
      await milestoneScreenshot(page, testInfo, `a8-guide-rank${rank}`)

      // Data Delivery (Layer 2/3 Operations) for the roles that open it
      if (canOpen('layer2', rank) && allowedTabs(PAGES.layer2, rank).some((t) => t.key === 'operations')) {
        await page.goto('/#layer-2-discovery?tab=operations')
        await expect(page.locator('[data-dd-pim]').first(), 'Data Delivery draws at 412 px').toBeVisible({ timeout: 90_000 })
        vp = await measured(page)
        expect(vp.scrollWidth, 'no sideways scroll in Data Delivery').toBeLessThanOrEqual(vp.clientWidth + 1)
        rows.push(`- A8.4 Data Delivery at 412 px: PIM view drawn; scrollWidth ${vp.scrollWidth} <= clientWidth ${vp.clientWidth}`)
        await milestoneScreenshot(page, testInfo, `a8-data-delivery-rank${rank}`)
      } else rows.push(`- A8.4 Data Delivery: the role cannot open Layer 2/3 Operations (not applicable)`)

      rows.push(`- result: PASS (rank ${rank}, measured ${vp.innerWidth} px)`)
      evidence(testInfo, WHO[rank], rows)
      await attachRuntimeEvidence(testInfo, runtime)
      assertNoServerErrors(runtime)
    })
  }
})
