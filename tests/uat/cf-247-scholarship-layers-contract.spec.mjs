// Guards: CF-247 v2.15.173 (Decision 251, Platform Admin 4 Oct 2026 01:24): scholarships shown and controlled at each layer — sources per country and their use (Layer 1), discovery and…
// CF-247 v2.15.173 (Decision 251, Platform Admin 4 Oct 2026 01:24): scholarships shown and controlled at each layer —
// sources per country and their use (Layer 1), discovery and reading with the per-run limits (Layer 2), the AI check
// (Layer 3) and the jobs after publishing (Layer 4).
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { mockAdmin } from './support/admin-mock.mjs'
import { PAGES } from '../../src/nav-map.js'

const read = p => readFileSync(new URL(`../../${p}`, import.meta.url), 'utf8')

// v2.15.243 (Platform Admin, 11 Oct 2026): Layer 3 › Scholarships (AI runs on the retired candidate table) removed
// v2.15.252 (Platform Admin, 12 Oct 2026): Layer 3 retired altogether
test('nav: no Layer 3 page, and no Finding & reading tab', () => {
  expect(PAGES.scholarships.tabs.map(t => t.key)).toEqual(['list', 'coverage']) // UI-Untether-Cleanup (25 Dec 2026, COORD-S1 release 180 §2)
  expect(PAGES.layer1.tabs).toBeUndefined()
  expect(PAGES.layer3).toBeUndefined()
})

test('migration 20261004000300 shaped: settings read by the jobs, roles, reference sites, Platform Admin writes', () => {
  const m = read('supabase/migrations-archive/20261004000300_cf247_scholarship_layer_settings.sql')
  for (const word of ['drop', 'delete from', 'truncate', 'on delete cascade']) expect(m.toLowerCase()).not.toContain(word)
  expect(m).toContain("security.scholarship_setting('discover_limit',6)")
  expect(m).toContain("security.scholarship_setting('read_limit',20)")
  expect(m).toContain("security.scholarship_setting('refill_keep',30)")
  expect(m).toContain("is distinct from 'a1a5a4f3e5849f78300aa3ac3634fc4b'")
  for (const u of ['internationalscholarships.com', 'iefa.org', 'internationalstudent.com', 'edupass.org']) expect(m).toContain(u)
  expect(m).toContain("raise exception 'Platform Admin required'")
  expect(m).toContain("'no reader exists for this source yet; it stays registered'")
  expect(m).not.toMatch(/set\s+publication_status/)
})

// v2.15.253: Layer 4 › Scholarship publishing (which showed the Layer 4 scholarship jobs) retired; its address opens Scholarships › Coverage.
test('browser: Layer 3 has no scholarship AI screen; the old publishing address opens Scholarships › Coverage', async ({ page }) => {
  await mockAdmin(page)
  await page.goto('/#layer-2-discovery?tab=scholarships')  // v7.2 PR-D D4: the old #layer-3-ai address is retired
  await expect(page.locator('[data-sl-ai-state]')).toHaveCount(0)
  await page.goto('/#layer-4-review?tab=publishing')
  await expect(page).toHaveURL(/#scholarships\?tab=coverage$/)
})

test('Firecrawl cap and reserve: settings the worker reads; none left in the code', () => {
  const idx = read('supabase/functions/coverage-sweep/index.ts')
  expect(idx).not.toContain('SCH_FC_CAP')
  expect(idx).not.toMatch(/schLeft > \d/)
  expect(idx).toContain('await rpc("svc_scholarship_fc_budget", {})')
  const m = read('supabase/migrations-archive/20261004000400_cf247_scholarship_firecrawl_cap_setting.sql')
  expect(m).toContain("('firecrawl_cap', 2,")
  expect(m).toContain("('firecrawl_reserve', 2,")
})

// UI-Untether-Cleanup (25 Dec 2026, COORD-S1 release 183 §2; S1-Build's read of 25 Dec 05:27)
const LIMITS = '/#models-services?card=services.toolset.firecrawl,services.scholarship-limits&at=sch-credits'
test('browser: Scholarship limits on Services & limits shows the five settings still read, and none of the retiring ones', async ({ page }) => {
  await mockAdmin(page)
  await page.goto(LIMITS)
  const c = page.locator('[data-card="services.scholarship-limits"]')
  await expect(c).toHaveAttribute('data-card-open', 'true')
  await expect(c.locator('[data-scholarship-limit]')).toHaveCount(5)
  expect(await c.locator('[data-scholarship-limit]').evaluateAll((e) => e.map((x) => x.dataset.scholarshipLimit))).toEqual(['firecrawl_cap', 'firecrawl_reserve', 'discover_limit', 'candidate_read_limit', 'read_limit'])
  await expect(c.locator('[data-scholarship-credits]')).toContainText('2,696 of 3,000 scholarship credits used, 304 left')
  const row = c.locator('[data-scholarship-limit="discover_limit"]')
  await expect(row).toContainText('1 to 6')
  await row.getByRole('textbox').fill('4')
  page.once('dialog', (d) => d.dismiss()) // no reason: nothing is sent
  await row.getByRole('button', { name: 'Save' }).click()
  expect(page.l3calls.filter((x) => x.p_action === 'setting')).toHaveLength(0)
  page.once('dialog', (d) => d.accept('Testing a smaller run'))
  await row.getByRole('button', { name: 'Save' }).click()
  await expect.poll(() => page.l3calls.find((x) => x.p_action === 'setting')?.p_args).toEqual({ key: 'discover_limit', value: '4', reason: 'Testing a smaller run' })
})

test('@responsive Scholarship limits shows each value and last change on a phone without a sideways scroll', async ({ page }) => {
  await mockAdmin(page)
  await page.goto(LIMITS)
  expect(await page.evaluate(() => innerWidth)).toBeLessThanOrEqual(480)
  const c = page.locator('[data-card="services.scholarship-limits"]')
  await expect(c.locator('[data-scholarship-limit]')).toHaveCount(5)
  const m = await c.evaluate((e) => { const w = e.querySelector('.cf-table-wrap'), r = w.getBoundingClientRect(); return { over: w.scrollWidth - w.clientWidth, right: r.right, inputs: [...e.querySelectorAll('[data-scholarship-limit] input')].map((i) => { const b = i.getBoundingClientRect(); return { left: b.left >= r.left, right: b.right <= r.right, tall: b.height >= 44 } }) } })
  expect(m.over).toBeLessThanOrEqual(1)
  expect(m.inputs).toEqual(Array(5).fill({ left: true, right: true, tall: true }))
  await c.locator('[data-scholarship-limit="discover_limit"]').getByRole('textbox').fill('4')
  await expect(c.locator('[data-scholarship-limit="discover_limit"]').getByRole('button', { name: 'Save' })).toBeInViewport({ ratio: 0 })
})

test('the scholarship credit notice opens Scholarship limits, where its cap is changed', () => {
  expect(read('src/Toolsets.jsx')).toContain("go('Scholarship limits',LIMITS.page,LIMITS.tab,'services.toolset.firecrawl,services.scholarship-limits','sch-credits')")
  expect(read('src/Toolsets.jsx')).toContain('<ScholarshipLimits onError={onError}/>')
})
