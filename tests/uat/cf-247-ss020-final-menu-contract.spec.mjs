// Guards: Decision 269 (SS-020, Platform Admin 3 Nov 2026 22:05): the admin menu ends at 47 tabs (48 since v2.16.12: Settings › Integrations, Platform Admin 16 Nov 2026 08:22), every old address of a merged or moved tab opens its new home, and each moved section keeps its minimum role
// CF-247 SS-020 step 5 and the programme's end state. Step 5: Rankings › Outcomes (QILT) and Student flow (PRISMS) are "View data" on
// Rankings › Datasets (C16, C17, C18), the Overview cards link there. The menu is 47 tabs on 20 pages (Decision 269 amended 4 Nov 2026 about
// 05:40). Link refresh and portals stay on Coverage › Courses (same amendment; the move to Settings, C20 and C42, is withdrawn).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { mockAdmin } from './support/admin-mock.mjs'
import { PAGES, resolveTarget } from '../../src/nav-map.js'

const go = (addr) => { const [a, q] = addr.split('?'); const r = resolveTarget(a, new URLSearchParams(q || '')); return `${r.page}/${r.tab}${r.params.toString() ? '?' + r.params : ''}` }

test('the menu: 48 tabs on 20 pages, as the Final board (v2.16.12: Settings › Integrations)', () => {
  // v2.16.19 (RM0F, decision G-2, Platform Admin 17 Nov 2026): Destination data added after Rankings & statistics: 53 tabs on 21 pages (was 48 on 20)
  // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): Layer 2/3 (9 tabs) split into Reader workbench (3), Data delivery (1), Layer 4 › Flags, University pages & captures (2) and Scholarships › Finding & reading: 59 destinations on 23 pages
  expect(Object.values(PAGES).reduce((n, p) => n + (p.tabs ? p.tabs.length : 1), 0)).toBe(58) /* UI-Untether-Cleanup (25 Dec 2026, COORD-S1 release 180 §2): Scholarships › Finding & reading retired */ /* CF-247 s2146 (release 123, Platform Admin 22 Dec 2026 04:14): Courses › Archived courses, 59 destinations */ /* UI-CoverageCompletenessSimplification (20 Dec 2026): Coverage has no tabs */ /* CF-247 s2003: Layer 2/3 › Reader & gate maintenance */ /* s1888 (10 Dec 2026): Settings › Engine control */ /* s1529 (2 Dec 2026): Settings › Portal UI & Branding */ /* v2.16.62 (s804, Platform Admin 20 Nov 2026 05:52): Data & Governance › Human Edits & Periodic Audit, two tabs (was 21 pages, 56 tabs) */ /* v2.16.35: Guides gains Role guides; v2.16.20: Users & roles has two tabs; v2.16.24: Platform health gains Country & category completeness */
  expect(Object.keys(PAGES)).toHaveLength(23) /* UI-V743-Navigation: layer2 replaced by readers and delivery */ /* v2.16.62 (s804, Platform Admin 20 Nov 2026 05:52): Data & Governance › Human Edits & Periodic Audit, two tabs (was 21 pages, 56 tabs) */
  expect(PAGES.rankings.tabs.map((t) => `${t.key}:${t.min}`)).toEqual(['overview:1', 'compare:1', 'datasets:1'])
})

test('every old address of a tab SS-020 merged or moved opens its new home', () => {
  const cases = {
    'statistics-rankings?tab=qilt': 'rankings/datasets?data=qilt', 'statistics-rankings?tab=prisms': 'rankings/datasets?data=prisms',
    'outcomes-qilt': 'dashboard/', 'student-flow-prisms': 'dashboard/',  // v7.2 PR-D D4 (9 Dec 2026): retired, opens the Dashboard
    'coverage?tab=progress': 'delivery/', 'layer-2-discovery?tab=build': 'readers/universities', /* UI-V743-Navigation: Operations is Data delivery; Universities is in the Reader workbench */
    'platform-health?tab=queues': 'health/queues', 'platform-health?tab=integration&view=yield': 'health/queues',
    'models-services?tab=limits': 'services/services', 'models-services?tab=fetchers': 'services/services', 'scrapers-fetchers': 'dashboard/',  // scrapers-fetchers: v7.2 PR-D D4 (9 Dec 2026): retired, opens the Dashboard
  }
  for (const [from, to] of Object.entries(cases)) expect(go(from), from).toBe(to)
})

test('Datasets: the QILT and PRISMS data open for every role; the dataset register and imports stay Pipeline Operator and above', () => {
  const main = fs.readFileSync('src/mature-main.jsx', 'utf8')
  expect(main).toContain('{rank>=4&&<StatisticsDatasets rank={rank} onView={view}/>}{rank>=4&&<section data-ranking-imports>')
  expect(main).toContain("{data==='qilt'&&<section data-dataset-view=\"qilt\"><Qilt onError={onError}/></section>}")
  expect(main).not.toContain("navigate('Outcomes (QILT)')")
})

test('browser: a Viewer opens QILT data from Datasets; the register is not shown to them', async ({ page }) => {
  await mockAdmin(page, { rank: 1 })
  await page.goto('/#statistics-rankings?tab=qilt')
  await expect(page).toHaveURL(/tab=datasets/)
  await expect(page.locator('[data-dataset-view="qilt"]')).toBeVisible()
  await expect(page.locator('[data-ranking-imports]')).toHaveCount(0)
  await page.getByRole('button', { name: 'View data: PRISMS student flow' }).click()
  await expect(page.locator('[data-dataset-view="prisms"]')).toBeVisible()
})
