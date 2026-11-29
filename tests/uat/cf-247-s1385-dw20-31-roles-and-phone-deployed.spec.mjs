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

// A Counsellor (rank 2) is given a separate shell by construction (src/ui-v1/CounsellorApp.jsx, s990, IR-021): five screens and no operator menu,
// role pill or page search, so the shared sign-in helper (which waits for the operator menu) is not used for it
const COUNSELLOR_LINKS = ['Courses', 'Universities & Providers', 'Scholarships', 'My reports', 'Guide']
async function counsellorSignIn(page) {
  const email = process.env.UAT_R2_EMAIL?.trim(), password = process.env.UAT_R2_PASSWORD
  if (!email || !password) throw new Error('Missing UAT_R2_EMAIL/UAT_R2_PASSWORD. Configure repository Actions secrets SS_UATR2_Email and SS_UATR2_PWD.')
  await page.goto('/')
  const emailInput = page.locator('input[type="email"]').first()
  await expect(emailInput).toBeVisible({ timeout: 45_000 })
  await emailInput.fill(email)
  await page.locator('input[type="password"]').first().fill(password)
  await page.getByRole('button', { name: /^sign in$/i }).click()
  await expect(page.locator('[data-ui-brand]')).toContainText(/Counsellor/i, { timeout: 60_000 })
}
const counsellorNav = (page) => page.locator('nav[aria-label="Main"] a').allInnerTexts()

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
      if (rank === 2) {
        // the bearer the signed-in session sends to the REST API, for the direct refusal check below
        let seen = null
        page.on('request', (r) => {
          if (seen || !r.url().includes('/rest/v1/')) return
          const h = r.headers()
          if (h.apikey && /^Bearer /i.test(h.authorization || '') && h.authorization !== `Bearer ${h.apikey}`) seen = { origin: new URL(r.url()).origin, authorization: h.authorization, apikey: h.apikey }
        })
        await counsellorSignIn(page)
        const vp2 = await measured(page)
        rows.push(`- role: ${(await page.locator('[data-ui-brand]').innerText()).replace(/\s+/g, ' ')}; rank under test 2; url ${page.url()}; viewport ${JSON.stringify(vp2)}`)
        const links = await counsellorNav(page)
        rows.push(`- A7.1 the Counsellor shell offers exactly ${links.length} screens: ${links.join(', ')}; operator menu items: ${await page.locator('[data-ui-admin-nav], a[data-nav-page]').count()}; role pill / page search: ${await page.locator('.m-role-pill, [data-page-search]').count()}`)
        expect(links, 'the Counsellor menu is the five Counsellor screens').toEqual(COUNSELLOR_LINKS)
        await expect(page.locator('[data-ui-admin-nav], a[data-nav-page]'), 'no operator menu for a Counsellor').toHaveCount(0)
        await milestoneScreenshot(page, testInfo, 'a7-menu-rank2')
        // an operator address still gives the Counsellor shell, never an operator page
        const addresses = ['#platform-health', '#layer-4-review', '#layer-2-discovery?tab=operations', '#environment', '#scheduled-jobs', '#users']
        for (const h of addresses) {
          await page.goto('/' + h)
          await page.waitForTimeout(1500)
          await expect(page.locator('[data-ui-brand]'), `${h}: still the Counsellor shell`).toContainText(/Counsellor/i)
          await expect(page.locator('[data-ui-admin-nav], a[data-nav-page], [data-dd-pim], [data-page-search]'), `${h}: no operator screen drawn`).toHaveCount(0)
          expect(await counsellorNav(page), `${h}: the Counsellor menu is unchanged`).toEqual(COUNSELLOR_LINKS)
        }
        rows.push(`- A7.2 operator addresses (${addresses.join(', ')}) each leave the Counsellor shell in place: no operator menu, Data Delivery or page search drawn`)
        await milestoneScreenshot(page, testInfo, 'a7-operator-address-rank2')
        // guide: the Counsellor guide screen opens
        await page.goto('/#ui-v1/guide')
        await expect(page.locator('nav[aria-label="Main"] a[aria-current="page"]')).toHaveText('Guide', { timeout: 30_000 })
        rows.push('- A7.3 the Guide screen opens for a Counsellor (menu item current)')
        await milestoneScreenshot(page, testInfo, 'a7-guide-rank2')
        // direct API: an operator read is refused for this signed-in Counsellor (the server holds the rule, not the menu)
        await expect.poll(() => seen, { timeout: 30_000 }).not.toBeNull()
        const refused = await page.evaluate(async ({ origin, headers }) => {
          const r = await fetch(`${origin}/rest/v1/rpc/admin_adapter_measures`, { method: 'POST', headers: { ...headers, 'content-type': 'application/json' }, body: JSON.stringify({ p_provider_ids: [] }) })
          return { status: r.status, code: (await r.json().catch(() => ({}))).code }
        }, { origin: seen.origin, headers: { apikey: seen.apikey, authorization: seen.authorization } })
        expect(refused.status, JSON.stringify(refused)).toBe(403)
        expect(refused.code, JSON.stringify(refused)).toBe('42501')
        rows.push(`- A7.4 direct API: admin_adapter_measures (Platform Admin or Operator) answers the signed-in Counsellor with HTTP ${refused.status}, code ${refused.code}`)
        rows.push('- result: PASS (rank 2); ranks 1, 3 and 5 have no existing UAT account and are not tested')
        evidence(testInfo, WHO[rank], rows)
        await attachRuntimeEvidence(testInfo, runtime)
        assertNoServerErrors(runtime)
        return
      }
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
      if (rank === 2) {
        await counsellorSignIn(page)
        let v = await measured(page)
        rows.push(`- role: ${(await page.locator('[data-ui-brand]').innerText()).replace(/\s+/g, ' ')}; rank 2; url ${page.url()}; measured viewport ${JSON.stringify(v)}`)
        expect(v.innerWidth, 'the phone project is measured at 412 px').toBe(412)
        expect(v.scrollWidth, 'no sideways scroll after sign-in').toBeLessThanOrEqual(v.clientWidth + 1)
        const links = page.locator('nav[aria-label="Main"] a')
        expect(await counsellorNav(page)).toEqual(COUNSELLOR_LINKS)
        rows.push(`- A8.1 the Counsellor menu (${COUNSELLOR_LINKS.length} screens) is drawn at 412 px; scrollWidth ${v.scrollWidth} <= clientWidth ${v.clientWidth}`)
        await milestoneScreenshot(page, testInfo, 'a8-menu-rank2', { fullPage: false })
        for (const [label, hash] of [['Courses', '#ui-v1/courses'], ['Universities & Providers', '#ui-v1/providers'], ['Scholarships', '#ui-v1/scholarships'], ['My reports', '#ui-v1/reports'], ['Guide', '#ui-v1/guide']]) {
          await links.filter({ hasText: label }).first().click()
          await expect(page.locator('nav[aria-label="Main"] a[aria-current="page"]'), `${label} opens`).toHaveText(label, { timeout: 30_000 })
          await page.waitForTimeout(1200)
          v = await measured(page)
          expect(v.scrollWidth, `no sideways scroll on ${label}`).toBeLessThanOrEqual(v.clientWidth + 1)
          rows.push(`- A8.2 ${label} at 412 px (${hash}): opens; scrollWidth ${v.scrollWidth} <= clientWidth ${v.clientWidth}`)
          await milestoneScreenshot(page, testInfo, `a8-${hash.split('/')[1]}-rank2`)
        }
        rows.push('- A8.3 page search and Data Delivery are operator screens: not offered to a Counsellor (A7), so not applicable at 412 px')
        rows.push(`- result: PASS (rank 2, measured ${v.innerWidth} px)`)
        evidence(testInfo, WHO[rank], rows)
        await attachRuntimeEvidence(testInfo, runtime)
        assertNoServerErrors(runtime)
        return
      }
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
