// Guards: CF-247 v2.15.301 (Platform Admin, 20 Oct 2026 19:23 "Ask me nav menu wise and its tab wise questions ...
// CF-247 v2.15.301 (Platform Admin, 20 Oct 2026 19:23 "Ask me nav menu wise and its tab wise questions ... keep, move or retire";
// answers 19:2x; 19:31 "Go"): the menu decisions. Moves keep their role gates; every old address opens the new place.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { PAGES, SECTIONS, resolveTarget, canOpen, allowedTabs } from '../../src/nav-map.js'
import { mockAdmin } from './support/admin-mock.mjs'

const read = p => fs.readFileSync(p, 'utf8')
const to = (t, q = {}) => { const r = resolveTarget(t, new URLSearchParams(q)); return [r.page, r.tab, Object.fromEntries(r.params)] }

test('menu: 20 pages (was 23; v2.15.363 added Catalogue › Entry requirements); Sources, API usage, Data model and Storage & retention left the menu', () => {
  const inMenu = SECTIONS.flatMap(s => s.pages)
  expect(inMenu.length).toBe(23) /* UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): layer2 replaced by readers and delivery */ /* v2.16.62 (s804, Platform Admin 20 Nov 2026 05:52): Data & Governance › Human Edits & Periodic Audit, two tabs (was 21 pages, 56 tabs) */  // v2.16.19 (RM0F, decision G-2, Platform Admin 17 Nov 2026): Destination data added after Rankings & statistics (was 20). v2.15.363: Entry requirements (AER operations workspace, Platform Admin 29 Oct 2026 08:06)
  expect(SECTIONS.find(s => s.label === 'Catalogue').pages).toEqual(['courses', 'providers', 'contacts', 'scholarships', 'entry', 'rankings', 'destination', 'reference'])
  for (const gone of ['sources', 'apiUsage', 'dataModel', 'retention']) { expect(PAGES[gone]).toBeUndefined(); expect(inMenu).not.toContain(gone) }
  // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): Data pipeline became Sources, Readers and Admission
  expect(SECTIONS.find(s => s.label === 'Sources').pages).toEqual(['layer1', 'evidence'])
  expect(SECTIONS.find(s => s.label === 'Readers').pages).toEqual(['readers'])
  expect(SECTIONS.find(s => s.label === 'Admission').pages).toEqual(['layer4', 'delivery', 'coverage', 'governance'])
  expect(PAGES.scholarships.tabs.map(t => t.key)).toEqual(['list', 'coverage', 'reading']) // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): Finding & reading
  expect(PAGES.coverage.tabs).toBeUndefined() // UI-CoverageCompletenessSimplification (20 Dec 2026): Course coverage only; before: ['courses', 'attributes']
  expect(PAGES.layer2).toBeUndefined() // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42)
  expect(PAGES.readers.tabs.map(t => t.key)).toEqual(['workbench', 'universities', 'maintenance'])
  expect(PAGES.health.tabs.map(t => [t.key, t.min])).toEqual([['checks', 3], ['queues', 3], ['integration', 5], ['storage', 6], ['completeness', 3]]) /* v2.16.24 Wave 2: Country & category completeness, Curator and above */  // CF-247 2 Nov 2026: Integration queue
  expect(PAGES.environment.tabs.map(t => [t.key, t.min])).toEqual([['settings', 6], ['engine', 6], ['integrations', 6], ['api', 4], ['backup', 6], ['portal', 6]]) // s1888: Engine control; v2.15.310: Backup & restore; v2.16.12: Integrations; s1529: Portal UI & Branding
  expect(PAGES.rankings.tabs.map(t => t.key)).toEqual(['overview', 'compare', 'datasets']) // SS-020 step 5: QILT and PRISMS are Datasets › View data
  expect(PAGES.reference.tabs).toBeUndefined()
  expect(PAGES.layer1.tabs).toBeUndefined()
})

test('old addresses open the new places', () => {
  expect(to('scholarships', { tab: 'extraction' })).toEqual(['services', 'ai', { card: 'services.ai.services', at: 'services.ai.services', service: 'scholarship_extraction' }]) // v2.16.0: under the Scholarship pages service
  expect(to('reference-data', { tab: 'imports', system: 'qs' })).toEqual(['rankings', 'datasets', { system: 'qs' }])
  expect(to('reference-data', { tab: 'dates' })).toEqual(['reference', '', { type: 'dates' }])
  expect(to('reference-data', { tab: 'links' })).toEqual(['reference', '', { type: 'links' }])
  expect(to('important-dates')).toEqual(['dashboard', '', {}])  // v7.2 PR-D D4 (9 Dec 2026): retired, opens the Dashboard
  expect(to('coverage', { tab: 'flags' })).toEqual(['layer4', 'holds', {}]) /* UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): Flags is Layer 4 Review › Flags */
  expect(to('coverage', { tab: 'progress', view: 'running' })).toEqual(['jobs', 'tasks', {}])
  expect(to('coverage', { tab: 'progress', view: 'levers' })).toEqual(['environment', 'settings', {}])
  expect(to('coverage', { tab: 'progress', view: 'journeys' })).toEqual(['delivery', '', { view: 'journeys' }]) // SS-020 step 4; UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): Operations is Data delivery
  expect(to('layer-1-register', { tab: 'scholarships' })).toEqual(['scholarships', 'reading', {}]) // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42)
  expect(to('layer-1-register', { tab: 'operations' })).toEqual(['layer1', '', {}])
  expect(to('pipeline-sources')).toEqual(['dashboard', '', {}])  // v7.2 PR-D D4 (9 Dec 2026): retired, opens the Dashboard
  expect(to('sources')).toEqual(['dashboard', '', {}])  // v7.2 PR-D D4 (9 Dec 2026): retired, opens the Dashboard
  expect(to('platform-health', { tab: 'readiness' })).toEqual(['migration', '', {}])
  expect(to('api-usage')).toEqual(['dashboard', '', {}])  // v7.2 PR-D D4 (9 Dec 2026): retired, opens the Dashboard
  expect(to('storage-retention')).toEqual(['dashboard', '', {}])  // v7.2 PR-D D4 (9 Dec 2026): retired, opens the Dashboard
  expect(to('data-model')).toEqual(['dashboard', '', {}])  // v7.2 PR-D D4 (9 Dec 2026): retired, opens the Dashboard
})

test('role gates are kept: Operators see API usage only on Settings; Curators see Reference data, Flags and Scholarship extraction', () => {
  expect(allowedTabs(PAGES.environment, 4).map(t => t.key)).toEqual(['api'])
  expect(canOpen('environment', 3)).toBe(false)
  expect(allowedTabs(PAGES.health, 5).map(t => t.key)).toEqual(['checks', 'queues', 'integration', 'completeness'])  // CF-247 2 Nov 2026: Integration queue, PIM Admin and above
  expect(allowedTabs(PAGES.health, 4).map(t => t.key)).toEqual(['checks', 'queues', 'completeness'])
  expect(allowedTabs(PAGES.services, 3).map(t => t.key)).toEqual(['ai']) // read-only for a Curator (Platform Admin 13 Nov 2026 22:10)
  expect(canOpen('reference', 3)).toBe(true)
  expect(canOpen('layer1', 3)).toBe(true); expect(canOpen('layer1', 2)).toBe(false) // v2.16.26 (Platform Admin 17 Nov 2026 20:45): Curator and above open Layer 1
  expect(allowedTabs(PAGES.layer4, 3).map(t => t.key)).toContain('holds') /* UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): same floor */
  const main = read('src/mature-main.jsx')
  expect(main).toContain("tab==='ai'?<AiModelsServices onError={err}")
  expect(main).toContain('{rank>=4&&<section data-ranking-imports>')
  expect(main).not.toContain("case'dataModel'")
  expect(main).not.toContain('function Attributes(')
})

test('the register migration retires the moved screens and changes nothing else', () => {
  const m = read('supabase/migrations-archive/20261020110000_cf247_menu_decisions.sql')
  expect(m).toMatch(/^-- Replaces: /m)
  expect(m).toMatch(/^-- Retires: /m)
  for (const s of ['Scholarships › Extraction', 'Coverage & completeness › Flags', 'Layer 1 Register › Scholarships', 'Platform health › Capacity', 'Data model', 'Storage & retention', 'API usage']) expect(m).toContain(`('${s}', `)
  expect(m).not.toMatch(/^\s*(drop|truncate|delete)\b/im)
  expect(m).not.toMatch(/create (or replace )?function/i)
})

test.describe('mocked browser', () => {
  test('Reference data: one list with a type filter', async ({ page }) => {
    await mockAdmin(page)
    page.on('dialog', d => d.accept())
    await page.goto('/#reference-data')
    await expect(page.locator('[data-reference-list="all"]')).toBeVisible()
    await expect(page.locator('[data-key-dates]')).toBeVisible()
    await expect(page.locator('[data-reference-sources]')).toBeVisible()
    await page.locator('[data-reference-type="links"]').click()
    await expect(page).toHaveURL(/#reference-data\?type=links$/)
    await expect(page.locator('[data-key-dates]')).toHaveCount(0)
    await expect(page.locator('[data-reference-sources]')).toBeVisible()
    await page.goto('/#reference-data?tab=dates')
    await expect(page.locator('[data-reference-list="dates"]')).toBeVisible()
    await expect(page.locator('[data-reference-sources]')).toHaveCount(0)
  })

  test('Layer 1: one Sources page, registers first; All layers lists every source', async ({ page }) => {
    await mockAdmin(page)
    await page.goto('/#layer-1-register')
    await expect(page.getByRole('tab')).toHaveCount(0)
    await expect(page.locator('[data-sources-page="registers"] [data-l1-sources]')).toBeVisible()
    await page.locator('[data-sources-layer="all"]').click()
    await expect(page).toHaveURL(/#layer-1-register\?layer=all$/)
    await expect(page.locator('[data-sources-page="all"]')).toBeVisible()
    await expect(page.locator('[data-l1-sources]')).toHaveCount(0)
  })

  test('Layer 2/3 › Scholarships shows finding (was Layer 1) and reading', async ({ page }) => {
    await mockAdmin(page)
    await page.goto('/#layer-2-discovery?tab=scholarships')
    const m = page.locator('[data-scholarships-merged]')
    await expect(m.locator('[data-scholarship-layer="1"]')).toBeVisible()
    await expect(m.locator('[data-scholarship-layer="2"]')).toBeVisible()
    await expect(m.locator('[data-sl-countries]')).toBeVisible()
  })

  // v2.16.0 (Platform Admin written review 13 Nov 2026 22:10): "Scholarship Extraction configuration belongs in Models & Services" and "Do not
  // silently remove role-3 read-only access": a Curator opens it under the Scholarship pages service and can change nothing there
  test('a Curator sees the Scholarship extraction configuration on Models & services › AI, read only', async ({ page }) => {
    await mockAdmin(page, { rank: 3 })
    await page.goto('/#scholarships?tab=extraction')
    await expect(page).toHaveURL(/#models-services\?tab=ai&card=services\.ai\.services&at=services\.ai\.services&service=scholarship_extraction$/)
    await expect(page.locator('[data-ai-scholarship-config] [data-scholarship-extraction="config"]')).toBeVisible()
    await expect(page.locator('[data-ai-page] [data-ai-edit], [data-ai-page] [data-ai-key-controls]')).toHaveCount(0)
    await expect(page.locator('[data-services-limits]')).toHaveCount(0)
  })

  test('Platform health › Work queues shows the 15-minute stats, gaps and the queues', async ({ page }) => {
    await mockAdmin(page)
    await page.goto('/#platform-health?tab=queues')
    await expect(page.locator('[data-stats-15m]')).toBeVisible()
    await expect(page.locator('[data-stats-15m]')).toContainText('Worker read: 1 of 30 calls failed')
    await expect(page.locator('[data-stats-15m]')).toContainText('NZ · 6,474 courses')
    await expect(page.locator('[data-queue="course_page_search"]')).toBeVisible()
    // v2.15.325: why values are missing, with what the platform does and what needs a change
    await expect(page.locator('[data-gap-causes]')).toContainText('not tried yet')
    await expect(page.locator('[data-gap-causes]')).toContainText('1,049')
    await expect(page.locator('[data-gap-manual]')).toContainText('Fee: page proof (title read by the reader) not admitted for this field') /* UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): server key shown in words */
    await page.screenshot({ path: 'test-results/work-queues.png', fullPage: true })
  })

  test('Layer 2/3 › Course sources shows what the platform found, why, and the controls', async ({ page }) => {
    await mockAdmin(page)
    await page.goto('/#layer-2-discovery?tab=sources')
    const t = page.locator('[data-course-sources]')
    await expect(t).toBeVisible()
    await expect(page.locator('[data-cs-row="p-rmit"]')).toContainText('Firecrawl map')
    await expect(page.locator('[data-cs-row="p-udem"]')).toContainText('courses hidden until approved')
    await expect(page.locator('[data-cs-row="p-x"]')).toContainText('Nothing found')
    await page.locator('[data-cs-row="p-udem"]').getByRole('button', { name: 'What was tried' }).click()
    await expect(t).toContainText('study sites: admission.umontreal.ca')
    await expect(page.locator('[data-cs-reason]')).toBeVisible()
    await page.screenshot({ path: 'test-results/course-sources.png', fullPage: true })
  })

  test('Storage & retention is a Platform health tab; Capacity is on the Go-live checklist', async ({ page }) => {
    await mockAdmin(page)
    await page.goto('/#platform-health')
    await expect(page.getByRole('tab')).toHaveText(['Health checks', 'Queues & yield', 'Integration queue', 'Storage & retention', 'Country & category completeness'])
    await page.goto('/#platform-health?tab=readiness')
    await expect(page).toHaveURL(/#environment-migration$/)
    await expect(page.locator('[data-golive-capacity]')).toBeVisible()
  })
})
