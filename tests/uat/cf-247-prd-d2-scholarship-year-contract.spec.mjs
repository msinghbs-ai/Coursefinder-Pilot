// Guards: v7.2 PR-D D2 (Platform Admin 9 Dec 2026 17:45, PR-D approved by name; Portal feedback decision 9 Dec 2026: scholarships labelled 2026 are shown with their year when no 2027 edition is published): the Portal's scholarship reads send each scholarship's year and whether it is before the reporting year, and the Scholarships screen and Course details label an earlier year's scholarship with its year, so it never looks current
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { scholarshipYear } from '../../portal/src/lib/courseScholarshipsFormat.js'
import { withPortal } from './support/portal-mock.mjs'

const read = (p) => fs.readFileSync(p, 'utf8')
const M = read('supabase/migrations/20261214040000_cf247_prd_d2_scholarship_year.sql')

test('the reads: both live bodies md5-checked, the year worked out as Course details already does, the reporting year from the setting', () => {
  expect(M).toContain("<> '187caaa7c750558947b523e9b6abeea6' then")
  expect(M).toContain("<> '20b9daf4e49c4b4c71599f7b940229c7' then")
  expect(M).toContain("y.yr as year, (y.yr < extract(year from v_today)::integer + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::integer) as earlier_year")
  expect(M).toContain("coalesce(extract(year from s.study_start_date)::integer,")
  expect(M).toContain("'earlier_year', g.yr < v_this_year + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::integer")
  expect(M).toMatch(/^-- Replaces: public\.portal_scholarships_v1/m)
  expect(M).toMatch(/^-- Retires: nothing/m)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).not.toMatch(/'202[6-9]'|\b202[6-9]\b(?=\s*(then|::|\)))/)  // no year written into the rule
})

test('the label: an earlier year is amber with a plain note; a current year names its year; no year shows nothing', () => {
  expect(scholarshipYear({ year: 2026, earlier_year: true })).toMatchObject({ tone: 'amber', text: '2026 scholarship', earlier: true })
  expect(scholarshipYear({ year: 2026, earlier_year: true }).title).toContain('A later edition is not published yet')
  expect(scholarshipYear({ year: 2027, earlier_year: false })).toMatchObject({ text: '2027 scholarship', earlier: false })
  expect(scholarshipYear({ year: null })).toBeNull()
  expect(scholarshipYear({})).toBeNull()  // a read from before the migration shows nothing extra
  expect(read('portal/src/screens/Scholarships.jsx')).toContain('const yr = scholarshipYear(s)')
  expect(read('portal/src/components/CourseDetails.jsx')).toContain('const yr = scholarshipYear(x)')
})

test('mocked browser: the Scholarships screen labels the 2026 scholarship with its year and leaves a scholarship with no year as it was', async ({ page }) => {
  test.setTimeout(120_000)
  const item = (id, name, year, earlier) => ({ id, name, provider_id: 'p1', provider_name: 'Example University (synthetic)', country_code: 'AU', status: 'open_now',
    award_value_type: 'fixed_amount', award_amount: 5000, award_currency_code: 'AUD', study_start_label: year ? `Semester 1 ${year}` : null, source_url: 'https://example.test/s', year, earlier_year: earlier })
  await withPortal(page, {
    portal_scholarships_v1: { page: 1, page_size: 20, total: 3, items: [item('s1', 'Global Merit 2026', 2026, true), item('s2', 'Global Merit 2027', 2027, false), item('s3', 'Undated Award', null, null)], facets: { statuses: [{ code: 'open_now', count: 3 }], intakes: [] } },
  }, async (base) => {
    await page.goto(`${base}/#/scholarships`)
    const cards = page.locator('article.card.schol')
    await expect(cards).toHaveCount(3, { timeout: 30_000 })
    await expect(cards.nth(0).locator('[data-schol-year="earlier"]')).toHaveText('2026 scholarship')
    await expect(cards.nth(0).locator('[data-schol-year-note]')).toContainText('A later edition is not published yet')
    await expect(cards.nth(1).locator('[data-schol-year="current"]')).toHaveText('2027 scholarship')
    await expect(cards.nth(1).locator('[data-schol-year-note]')).toHaveCount(0)
    await expect(cards.nth(2).locator('[data-schol-year]')).toHaveCount(0)
  })
})
