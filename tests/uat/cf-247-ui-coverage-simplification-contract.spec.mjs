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

// Guards: COORD-S1 UI-19 (20 Dec 2026): the Attributes tab's three controls are kept, moved unchanged to Settings › Pipeline settings as one fold
test('source: the fold "Field targets and checks" on Pipeline settings renders the same three controls with the same component and rank', () => {
  const ps = read('src/PipelineSettings.jsx')
  expect(ps).toContain("const FieldCoverage=lazy(()=>import('./ui-v1/FieldCoverageView.jsx'))")
  expect(ps).toContain('<strong>Field targets and checks</strong>')
  expect(ps).toContain('<FieldCoverage rank={rank} onError={onError}/>')
  expect(read('src/mature-main.jsx')).toContain('<PipelineSettings rank={rank} onError={err}/>')
  const fc = read('src/ui-v1/FieldCoverageView.jsx')
  for (const kept of ['<FieldMatrix data={data} rank={rank}', '<CrossCheck data={data} scope={scope} rank={rank}', '<DeliveryWording onError={onError}/>',
    "call('target_set'", "call('finding_decide'", "save('wording_set'", "save('wording_off'"]) expect(fc).toContain(kept)
})

test('browser: Platform Admin opens Settings › Pipeline settings › Field targets and checks; the controls load only when the fold opens', async ({ page }) => {
  const calls = []
  await mockAdmin(page, { rank: 6 })
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_field_coverage', (r) => {
    const b = r.request().postDataJSON?.() || {}; calls.push(b.p_action)
    if (b.p_action === 'overview') return r.fulfill({ json: { register: [{ field: 'duration', label: 'Duration', level: 'course', group: 'Course', reader: 'register', fills: 'CRICOS', target_pct: 80 }],
      courses_by_country: [{ field: 'duration', country: 'AU', total: 10, filled: 6 }], providers_by_country: [], crosscheck: [{ field: 'duration', state: 'open', n: 0 }], can_manage: true, can_decide: true } })
    if (b.p_action === 'findings') return r.fulfill({ json: { items: [] } })
    if (b.p_action === 'wording_list') return r.fulfill({ json: { items: [], can_edit: true } })
    return r.fallback()
  })
  await page.goto('/#environment')
  const fold = page.locator('[data-field-targets-checks]')
  await expect(fold.locator('summary')).toContainText('Field targets and checks')
  await page.waitForTimeout(300)
  expect(calls).toEqual([])
  await fold.locator('summary').click()
  // the three cards keep their own fold buttons, as on the Attributes tab
  for (const card of ['coverage.fields', 'coverage.crosscheck', 'coverage.delivery-wording']) await fold.locator(`[data-card="${card}"] .cf-card-toggle`).click()
  await expect(fold.locator('[data-field-matrix="course"]')).toBeVisible()
  await expect(fold.getByRole('button', { name: 'Change the target for Duration' })).toBeVisible()
  await expect(fold.locator('[data-crosscheck]')).toBeVisible()
  await expect(fold.locator('[data-delivery-wording]')).toBeVisible()
  await expect(fold.locator('[data-wording-form]')).toBeVisible()
  expect(calls).toEqual(expect.arrayContaining(['overview', 'findings', 'wording_list']))
})

// Guards: COORD-S1 release 324 lane answer (f) (28 Dec 2026 00:24): Field sources keeps a screen while Course description and Entry requirements still read it
const SOURCES = { can_manage: true, countries: ['AU', 'NZ'], fields: [{ field: 'duration', label: 'Duration', allowed: ['adapter', 'ai_stored'] }, { field: 'description', label: 'Course description', allowed: ['ai_stored', 'scraper'] }],
  rules: [{ country: 'ALL', field: 'description', sources: ['ai_stored'] }, { country: 'ALL', field: 'duration', sources: ['adapter'] }, { country: 'AU', field: 'entry_requirements', sources: ['ai_stored'] }, { country: 'NZ', field: 'entry_requirements', sources: ['ai_stored'] }] }
async function openSources(page, meta = SOURCES) {
  const calls = []
  await mockAdmin(page, { rank: 6 })
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_field_coverage', (r) => r.fulfill({ json: { register: [], courses_by_country: [], providers_by_country: [], crosscheck: [], items: [], can_manage: true } }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_enrich_fields', (r) => { const b = r.request().postDataJSON(); calls.push(b); return r.fulfill({ json: meta }) })
  await page.goto('/#environment')
  await page.locator('[data-field-targets-checks] > summary').click()
  const c = page.locator('[data-card="coverage.field-sources"]')
  await c.locator('.cf-card-toggle').click()
  await expect(c.locator('[data-source-rule]').first()).toBeVisible()
  return { c, calls }
}

test('browser: Field sources shows the two fields still read, changes only Course description, and needs a reason', async ({ page }) => {
  const { c, calls } = await openSources(page)
  expect(await c.locator('[data-source-rule]').evaluateAll((e) => e.map((x) => x.dataset.sourceRule))).toEqual(['description|ALL', 'entry_requirements|AU', 'entry_requirements|NZ'])
  await expect(c.locator('[data-source-rule="entry_requirements|AU"]')).toContainText('Shown only')
  await expect(c.getByRole('button', { name: 'Change' })).toHaveCount(1)
  await c.getByRole('button', { name: 'Change' }).click()
  await c.getByRole('checkbox', { name: 'New read (scraper)' }).check()
  await c.getByRole('button', { name: 'Use New read (scraper) first' }).click()
  await expect(c.getByRole('button', { name: 'Save' })).toBeDisabled() // no reason yet
  await c.getByRole('textbox', { name: 'Reason' }).fill('Read the page again first')
  await c.getByRole('button', { name: 'Save' }).click()
  await expect.poll(() => calls.find((x) => x.p_action === 'rule_set')?.p_args).toEqual({ country: 'ALL', field: 'description', sources: ['scraper', 'ai_stored'], reason: 'Read the page again first' })
  await expect(c.locator('[data-source-edit]')).toHaveCount(0)
})

test('browser: Field sources is view only below Platform Admin (the server decides)', async ({ page }) => {
  const { c } = await openSources(page, { ...SOURCES, can_manage: false })
  await expect(c).toContainText('Only a Platform Admin can change it')
  await expect(c.getByRole('button', { name: 'Change' })).toHaveCount(0)
})

test('@responsive Field sources fits a phone without a sideways scroll', async ({ page }) => {
  const { c } = await openSources(page)
  expect(await page.evaluate(() => innerWidth)).toBeLessThanOrEqual(480)
  expect(await c.locator('.cf-table-wrap').evaluate((w) => w.scrollWidth - w.clientWidth)).toBeLessThanOrEqual(1)
  await c.getByRole('button', { name: 'Change' }).click()
  await expect(c.locator('[data-source-edit]')).toBeVisible()
  expect(await c.evaluate((e) => e.scrollWidth - e.clientWidth)).toBeLessThanOrEqual(1)
})
