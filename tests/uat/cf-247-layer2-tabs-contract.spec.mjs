// Guards: CF-247 layer2 tabs: v2.15.128 Layer 2 split into tabs: Overview, Fetch an area, History, Source profiles.
// v2.15.128 Layer 2 split into tabs: Overview, Fetch an area, History, Source profiles. Duplicate panels removed.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { PAGES, resolveTarget } from '../../src/nav-map.js'
import { mockAdmin } from './support/admin-mock.mjs'

test('tabs and removed duplicates', () => {
  // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42, admin #3876): the Layer 2/3 page is split along the v7.4.3 flow. Its reader tabs are the
  // Reader workbench page; every other tab has its own home (asserted by destination below and in s2072).
  expect(PAGES.layer2).toBeUndefined()
  expect(PAGES.readers.tabs.map(t => t.label)).toEqual(['Reader workbench', 'Universities', 'Reader & gate maintenance'])
  const dest = (q) => { const r = resolveTarget('layer-2-discovery', new URLSearchParams(q)); return `${r.page}/${r.tab}` }
  expect([dest(''), dest('tab=operations'), dest('tab=universities'), dest('tab=enrich'), dest('tab=plan'), dest('tab=builder'), dest('tab=sources'), dest('tab=flags'), dest('tab=scholarships'), dest('tab=maintenance')])
    .toEqual(['delivery/', 'delivery/', 'readers/universities', 'readers/workbench', 'readers/workbench', 'readers/workbench', 'evidence/pages', 'layer4/holds', 'scholarships/reading', 'readers/maintenance'])
  // v2.15.214: the retired Layer 2 screens (layer2-operations-entry.jsx, EnrichmentOperations.jsx) are deleted, not just unrouted.
  for (const f of ['src/layer2-operations-entry.jsx', 'src/EnrichmentOperations.jsx']) expect(fs.existsSync(f)).toBe(false)
})

test.describe('mocked browser', () => {
  test('the old Layer 2/3 root opens Data delivery; its reader tabs open the Reader workbench; the retired tabs open Universities (UI-V743-Navigation)', async ({ page }) => {
    await mockAdmin(page)
    await page.goto('/#layer-2-discovery')
    await expect(page.locator('[data-layer23-operations]')).toBeVisible()
    await expect(page.getByRole('heading', { name: 'Data delivery', level: 1 })).toBeVisible()
    await page.goto('/#reader-workbench')
    await expect(page.getByRole('tab', { name: 'Reader workbench' })).toHaveCount(1) // the builder (v2.15.318 in the tabs) is now the workbench tab
    for (const gone of ['Overview', 'Fetch an area', 'History', 'Source profiles', 'Enrich fields', 'Enrichment plan']) await expect(page.getByRole('tab', { name: gone })).toHaveCount(0)
    await page.goto('/#scholarships?tab=reading')
    await expect(page.getByRole('tab', { name: 'Finding & reading' })).toHaveAttribute('aria-selected', 'true')
    for (const old of ['start', 'history', 'profiles', 'adapters', 'onboarding']) {
      await page.goto(`/#layer-2-discovery?tab=${old}`)
      await expect(page.locator('[data-adapters-workspace]')).toBeVisible()
    }
    await page.goto('/#coverage?tab=universities')
    await expect(page.locator('[data-adapters-workspace]')).toBeVisible()
  })
})
