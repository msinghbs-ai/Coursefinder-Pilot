// Guards: Decision 269 (SS-020 step 4, Platform Admin 3 Nov 2026 22:05): Layer 2/3 consolidation; Progress, Build adapter and the Attributes run controls move to named homes, old addresses land there, roles unchanged
// CF-247 SS-020 step 4. Admin docs/platform/ui-audit/2026-11-03-admin-menu-build-prompt.md step 4 and review C21, C22, C24, C26, C29, C30, C31,
// C32, C9, C33: Progress → Operations (overview, journeys, every hour) and Services & limits (Firecrawl and AI today); Build adapter → a Build
// row action on Universities and step 0 of the Adapter builder; Attributes run controls → Enrich fields (Attributes read only, linking there);
// scholarship Settings and jobs → Layer 2/3 › Scholarships; review readiness → a header line on the Inbox (review pause recorded in the report).
// Controls-audit items 4, 7, 8, 9 and 10 were delivered by migration 20261103120000 (v2.15.419 to v2.15.421) and are not repeated here.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { mockAdmin } from './support/admin-mock.mjs'
import { openServiceDetails } from './support/cards.mjs'
import { PAGES, resolveTarget } from '../../src/nav-map.js'

const go = (addr) => { const [a, q] = addr.split('?'); const r = resolveTarget(a, new URLSearchParams(q || '')); return `${r.page}/${r.tab}${r.params.toString() ? '?' + r.params : ''}` }
const read = (p) => fs.readFileSync(p, 'utf8')

test('menu: Layer 2/3 in the approved order with its roles; Coverage keeps Courses and Attributes', () => {
  // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): the Layer 2/3 tabs keep their floors at their new homes
  expect(PAGES.layer2).toBeUndefined()
  expect(PAGES.readers.tabs.map((t) => `${t.key}:${t.min}`)).toEqual(['workbench:5', 'universities:3', 'maintenance:4'])
  expect([PAGES.delivery.min, PAGES.evidence.tabs.find((t) => t.key === 'pages').min, PAGES.layer4.tabs.find((t) => t.key === 'holds').min, PAGES.scholarships.tabs.find((t) => t.key === 'reading').min]).toEqual([3, 3, 3, 4])  // CF-247 s2003 (v7.4.3 UI-ReaderGateMaintenance, admin #3498)
  expect(PAGES.coverage.tabs).toBeUndefined() // UI-CoverageCompletenessSimplification (20 Dec 2026): Course coverage only; before: ['courses:1', 'attributes:1']
})

test('LEGACY: Progress and Build adapter addresses open their new homes, with their filters', () => {
  expect(go('coverage?tab=progress')).toBe('delivery/') // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): Operations is Data delivery
  expect(go('coverage?tab=progress&view=journeys&stage=admit')).toBe('delivery/?view=journeys&stage=admit')
  expect(go('coverage?tab=progress&view=running')).toBe('jobs/tasks')
  expect(go('layer-2-discovery?tab=build')).toBe('readers/universities') // UI-V743-Navigation
  expect(go('layer-2-discovery?tab=build&provider=p9')).toBe('readers/universities?build=p9')
  expect(go('scheduled-jobs?tab=priority')).toBe('readers/universities') // UI-V743-Navigation
})

test('source: no control drawn twice; same reads; the Inbox change is one header line', () => {
  const fc = read('src/ui-v1/FieldCoverageView.jsx')
  // v2.16.42 (Platform Admin 18 Nov 2026 12:19): the Stalled fields counters left Attributes; Enrich fields keeps the controls
  expect(fc).not.toContain('<StalledFields scope={scope} readOnly')
  expect(fc).toContain('<StalledFields scope={scope} focus={field} onChanged={load} onError={onError}/>')
  expect(fc).toContain("if(part==='pdesc')return <ProviderDescriptions")
  const main = read('src/mature-main.jsx')
  expect(main).toContain('<FieldCoverage part="run" rank={rank}')
  expect(main).toContain('<Progress part="services" onError={err}/>')
  expect(main).toContain('<ScholarshipSettings rank={rank} onError={err}/>')
  expect(read('src/ScholarshipCoverage.jsx')).toContain('data-scholarship-controls-moved')
  expect(read('src/ui-v1/AerCoverageView.jsx')).toContain('export function ReviewReadinessLine()')
  expect(read('src/Layer4Inbox.jsx').match(/SS-020/g)).toHaveLength(1)
})

test('browser: Data delivery › Fill the gaps has the controls at rank 3 (Attributes is retired, 20 Dec 2026)', async ({ page }) => {
  await mockAdmin(page, { rank: 3 }) // COORD-S1 release 53 (decision a): the controls of the retired Enrich fields screen are lazy folds on Admission › Data delivery at the same floor: the operator floor keeps the controls
  // UI-CoverageCompletenessSimplification (20 Dec 2026): the old Attributes address opens Course coverage, with no field cards
  await page.goto('/#coverage?tab=attributes')
  await expect(page.locator('[data-coverage-courses]')).toBeVisible()
  await expect(page.locator('[data-field-coverage]')).toHaveCount(0)
  // closed folds draw nothing
  await page.goto('/#data-delivery')
  await expect(page.locator('[data-fold="delivery-fill-gaps"]')).toBeVisible()
  await expect(page.locator('[data-field-coverage="run"]')).toHaveCount(0)
  await page.goto('/#data-delivery?fold=fill-gaps')
  await expect(page.locator('[data-field-coverage="run"]')).toBeVisible()
  await expect(page.locator('[data-card="coverage.gap-queue"]')).toBeVisible()
  await expect(page.locator('[data-card="coverage.provider-descriptions"]')).toHaveCount(0) // its own fold
  await page.locator('[data-fold="delivery-provider-descriptions"] > summary').click()
  await expect(page.locator('[data-card="coverage.provider-descriptions"]')).toBeVisible()
})

test('browser: Operations shows Progress; Universities offers Build per row; the Adapter builder has no step 0 (v7.2 PR-D D4)', async ({ page }) => {
  await mockAdmin(page)
  await page.goto('/#coverage?tab=progress')
  await expect(page).toHaveURL(/#data-delivery/) // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42)
  await expect(page.locator('[data-operations-progress] [data-progress-overview]')).toBeVisible()
  await page.goto('/#layer-2-discovery?tab=universities&build=p-rmit')
  await expect(page.locator('[data-uni-build-open="p-rmit"] [data-build-adapter]')).toBeVisible()
  await page.goto('/#layer-2-discovery?tab=builder')
  await expect(page.locator('[data-fold="builder-step0"]')).toHaveCount(0)  // v7.2 PR-D D4 (9 Dec 2026): step 0 (one-click Build) left the Adapter builder
  await page.goto('/#models-services')
  await openServiceDetails(page) // v2.16.12: service details sit in a fold below the summary
  await expect(page.locator('[data-progress-today] [data-progress-budget]')).toBeVisible()
})
