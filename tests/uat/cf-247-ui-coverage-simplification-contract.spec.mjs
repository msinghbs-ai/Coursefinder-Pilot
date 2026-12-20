// Guards: UI-CoverageCompletenessSimplification (Platform Admin direction 20 Dec 2026; COORD-S1 release 71; spec Amendment 5): Coverage & completeness is
// Course coverage only. The Attributes tab, the tab selector, Every registered field (Coverage now), Pipeline and field ETA, the completeness score
// and daily trend, Admission diagnostics and Link refresh are removed with their frontend code, not hidden or moved; opening the page sends none of
// their reads; old addresses open Course coverage; the retained dashboard keeps its reads.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { PAGES, resolveTarget } from '../../src/nav-map.js'
import { mockAdmin } from './support/admin-mock.mjs'

const read = (p) => fs.readFileSync(p, 'utf8')
const RETIRED_FILES = ['src/ui-v1/CoverageTelemetryView.jsx', 'src/ui-v1/PipelineEtaView.jsx', 'src/ui-v1/LinkRefreshView.jsx', 'src/ui-v1/AdmissionDiagnosticsView.jsx',
  'src/ui-v1/admissionDiagnostics.js', 'src/ui-v1/CourseCoverageView.jsx', 'src/data-quality-entry.jsx', 'src/data-quality.css']
// the reads only the removed sections made (the dashboard's own read is admin_course_delivery_v1 with sections coverage, readers and activity)
const RETIRED_RPCS = ['admin_coverage_telemetry_v1', 'admin_completeness_report', 'admin_link_refresh_read', 'admin_link_refresh_edit', 'admin_field_coverage', 'admin_aer']
const RETIRED_READS = ['course_coverage', 'course_coverage_courses', 'course_coverage_providers', 'data_quality_overview', 'data_quality_exceptions']

test('source: one page with no tabs; the removed sections and their files are gone; the page reads only the coverage dashboard', () => {
  expect(PAGES.coverage.tabs).toBeUndefined()
  expect(PAGES.coverage.min).toBe(1)
  expect(PAGES.coverage.slug).toBe('coverage')
  const main = read('src/mature-main.jsx')
  expect(main).toContain("case'coverage':return <StudySearchCoverage rank={rank} onError={err}/>")
  for (const gone of ['CoverageAttributes', '<CoverageView', '<AerCoverage', 'DomainReadiness', "import('./ui-v1/CourseCoverageView')"]) expect(main).not.toContain(gone)
  const page = read('src/ui-v1/StudySearchCoverage/index.jsx')
  for (const gone of ['CoverageTelemetry', 'PipelineEta', 'CompletenessTrend', 'AdmissionDiagnostics', 'LinkRefresh', 'data-coverage-section', 'lazy(']) expect(page).not.toContain(gone)
  for (const f of RETIRED_FILES) expect(fs.existsSync(f), f).toBe(false)
  // nothing in the app imports a removed file
  const src = fs.readdirSync('src', { recursive: true }).filter((f) => /\.(jsx?|mjs)$/.test(f)).map((f) => read(`src/${f}`)).join('\n')
  const imports = src.match(/(?:import\s*\(?|from\s*)['"][^'"]+['"]/g) || []
  for (const f of RETIRED_FILES) {
    const base = f.split('/').pop().replace(/\.(jsx|js)$/, '')
    expect(imports.filter((i) => i.includes(`/${base}'`) || i.includes(`/${base}"`) || i.includes(`/${base}.`)), f).toEqual([])
  }
})

test('old addresses: Courses, Attributes, Readiness by area and the pim section open Course coverage', () => {
  for (const tab of ['courses', 'attributes', 'domains']) expect(resolveTarget('coverage', new URLSearchParams({ tab }))).toMatchObject({ page: 'coverage', tab: '' })
  expect(read('src/nav-map.js')).toContain("'pim': { page: 'coverage' }")
})

test('browser: the page opens on Course coverage with no tab selector and sends none of the removed reads', async ({ page }) => {
  const calls = []
  page.on('request', (r) => {
    const m = r.url().match(/\/rest\/v1\/rpc\/([a-z_0-9]+)/)
    if (m) calls.push({ fn: m[1], body: r.postDataJSON?.() || null })
  })
  await mockAdmin(page, { rank: 6 })
  await page.goto('/#coverage?tab=attributes')
  await expect(page.locator('[data-coverage-courses]')).toBeVisible()
  await expect(page.getByRole('tab', { name: 'Attributes' })).toHaveCount(0)
  await expect(page.getByRole('tab', { name: 'Courses' })).toHaveCount(0)
  await expect(page.locator('[data-coverage-section]')).toHaveCount(0)
  await expect.poll(() => calls.some((c) => c.fn === 'admin_course_delivery_v1')).toBe(true)
  await page.waitForTimeout(500)
  expect(calls.filter((c) => RETIRED_RPCS.includes(c.fn)).map((c) => c.fn)).toEqual([])
  expect(calls.filter((c) => c.fn === 'admin_read' && RETIRED_READS.includes(c.body?.p_operation)).map((c) => c.body.p_operation)).toEqual([])
  expect(calls.filter((c) => c.fn === 'admin_course_delivery_v1').map((c) => c.body?.p_section).sort()).toEqual(['activity', 'coverage', 'readers'])
})
