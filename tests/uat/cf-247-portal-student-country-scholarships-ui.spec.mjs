// Guards: Portal-StudentCountryScholarships (Platform Admin approval by name, 27 Dec 2026 10:17 AEDT; brief COORD-S1 10:18): "Scholarships at this university" in Course details is read for the student's country of education. The country listed comes first, then no recorded limit, then "Check the country rule"; scholarships for other countries are counted and can be opened; every line says its minimum score (or that none is recorded) and its closing date; the passport note is said once; with no country chosen the list is as before.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { scholarshipsForCountry, minimumScore, countryRule, PASSPORT_NOTE } from '../../portal/src/lib/courseScholarshipsFormat.js'
import { withPortal } from './support/portal-mock.mjs'

const strip = f => fs.readFileSync(f, 'utf8').replace(/^\s*\/\/.*$/gm, '')
const C = (code, name) => ({ code, name })
const base = { status: 'open_now', award_value_type: 'percentage', award_percentage: 20, study_start_label: 'Semester 1 2027', application_close_date: '2027-02-28', source_url: 'https://example.test/s' }
const ITEMS = [
  { ...base, id: 's-open', name: 'Merit Scholarship (synthetic)', country_fit: 'open', countries: [], regions: [], minimums: [{ measure: 'ATAR', score: 65, text: 'an ATAR of 65 or equivalent' }, { measure: 'GPA', score: 5, text: 'a GPA of 5.0' }] },
  { ...base, id: 's-check', name: 'Regional Award (synthetic)', country_fit: 'check', countries: [C('VN', 'Vietnam')], regions: [C('R-SASIA', 'South Asia')], minimums: [{ measure: 'WAM', score: 90, text: 'at least 90%' }] },
  { ...base, id: 's-other', name: 'Diversity Scholarship (synthetic)', country_fit: 'other', countries: [C('VN', 'Vietnam'), C('KE', 'Kenya')], regions: [], minimums: [], application_close_date: null },
  { ...base, id: 's-named', name: 'Subcontinent Grant (synthetic)', country_fit: 'named', countries: [C('IN', 'India'), C('NP', 'Nepal')], regions: [], minimums: [], application_close_date: null },
]
const reply = b => b.p_country
  ? { provider_name: 'Example University (synthetic)', provider_total: 9, total: 4, shown: 4, country: b.p_country, country_counts: { named: 1, open: 1, check: 1, other: 1 }, items: ITEMS }
  : { provider_name: 'Example University (synthetic)', provider_total: 9, total: 4, shown: 4, country: null, items: ITEMS.map(({ country_fit, countries, regions, minimums, ...x }) => x) }

test('the order is listed, no recorded limit, check; other countries are kept apart and counted; an unknown fit is a check, never hidden', () => {
  const r = scholarshipsForCountry(reply({ p_country: 'IN' }))
  expect(r.list.map(x => x.id)).toEqual(['s-named', 's-open', 's-check'])
  expect(r.other.map(x => x.id)).toEqual(['s-other'])
  expect(r.otherTotal).toBe(1)
  expect(scholarshipsForCountry({ items: [{ id: 'a' }, { id: 'b', country_fit: 'new_word' }, { id: 'c', country_fit: 'constructor' }] }).list.map(x => x.fit)).toEqual(['check', 'check', 'check'])
  expect(scholarshipsForCountry({ items: [], country_counts: { other: 30 } }).otherTotal).toBe(30)
  expect(scholarshipsForCountry(null)).toEqual({ list: [], other: [], otherTotal: 0 })
})

test('the minimum score: every stored one with its measure; a missing one is "not recorded", never "none"', () => {
  expect(minimumScore(ITEMS[0])).toEqual({ text: 'Minimum score: ATAR 65 · GPA 5', words: ['an ATAR of 65 or equivalent', 'a GPA of 5.0'] })
  expect(minimumScore({ minimums: [{ measure: null, score: '70.50' }] }).text).toBe('Minimum score: 70.5')
  for (const x of [{}, { minimums: [] }, { minimums: null }, { minimums: [{ measure: 'GPA', score: null }] }]) expect(minimumScore(x)).toEqual({ text: 'Minimum score not recorded', words: [] })
})

test('the country rule never promises eligibility: no stored limit says "No country limit recorded", a region says check', () => {
  expect(countryRule({ fit: 'open' }, 'India').word).toBe('No country limit recorded')
  expect(countryRule({ fit: 'named' }, 'India').word).toBe('India is listed')
  const c = countryRule({ fit: 'check', regions: [C('R-SASIA', 'South Asia')] }, 'India')
  expect(c.word).toBe('Check the country rule')
  expect(c.line).toBe('The university lists: South Asia. Check whether that includes India.')
  expect(countryRule({ fit: 'check' }, 'India').line).toContain("Check on the university's page")
  expect(countryRule({ fit: 'other', countries: Array.from({ length: 15 }, (_, n) => C(`C${n}`, `Country ${n}`)) }, 'India').line).toMatch(/Country 11 and 3 more\.$/)
})

test('source: one read with the course id and the country only; no country or region list is written in the Portal', () => {
  const lib = strip('portal/src/lib/courseScholarships.js') + strip('portal/src/lib/courseScholarshipsFormat.js')
  expect(lib).toContain("rpc('portal_course_scholarships_v2', { p_course_id: courseId, p_country: country || null })")
  expect(lib).not.toMatch(/portal_course_scholarships_v1|R-[A-Z]{3,}|'(IN|NP)'/)
})

const card = { course_id: '44444444-4444-4444-8444-444444444444', title: 'Bachelor of Nursing', provider_name: 'Example University (synthetic)', level: 'Bachelor', city: 'MELBOURNE', state_code: 'VIC', duration_value: 36, duration_unit: 'months', fee: null, regulator: { scheme: 'cricos', label: 'CRICOS', code: '000000A' }, intakes: [], course_url: 'https://example.test/c' }
const REPLIES = {
  portal_course_search_v2: { understood: [], unresolved: [], exact: [card], exact_total: 1, alternatives: [], alternatives_total: 0, alternative_groups: [], statement: '1 course.', sort: 'best', sorts: ['best'], removed_kinds: [], total: 1 },
  portal_course_detail_v1: { course_id: card.course_id, title: card.title, provider: { id: 'p1', name: card.provider_name, country_code: 'AU' }, level: { code: 'bachelor', name: 'Bachelor' }, duration_value: 36, duration_unit: 'months', primary_fee: null, fees: [], campuses: [], intakes: [], entry_requirements: [], english_requirements: [], career_outcomes: [], entry_matrix: [], field_outcomes: [] },
  portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 3 }], markets: [{ code: 'IN', name: 'India' }, { code: 'NP', name: 'Nepal' }] },
  portal_entry_matrix_v1: { rows: [], country_rows: 0, provider_has_matrix: true },
  portal_course_scholarships_v2: reply,
}

async function journey(page, base, calls) {
  await page.goto(`${base}/#/courses?q=nursing`)
  await page.getByRole('button', { name: 'Course details' }).first().click({ timeout: 30_000 })
  const sec = page.locator('.d-sec').filter({ hasText: 'Scholarships at this university' })
  // no country chosen: as before, all four, with no country wording and no minimum score
  await expect(sec.locator('.schol-list > li')).toHaveCount(4, { timeout: 20_000 })
  await expect(sec).not.toContainText('Minimum score')
  await expect(sec).not.toContainText('passport')
  expect(calls.filter(c => c.name === 'portal_course_scholarships_v2').at(-1).body).toEqual({ p_course_id: card.course_id, p_country: null })
  // India chosen under Academic entry requirements
  await page.locator('.details').getByRole('combobox', { name: 'Student’s country of education' }).selectOption('IN')
  await expect(sec.locator('[data-schol-country="IN"]')).toContainText('For students from India.')
  expect(calls.filter(c => c.name === 'portal_course_scholarships_v2').at(-1).body).toEqual({ p_course_id: card.course_id, p_country: 'IN' })
  const rows = sec.locator('.schol-list > li')
  await expect(rows).toHaveCount(3)
  await expect(rows.nth(0)).toContainText('Subcontinent Grant'); await expect(rows.nth(0)).toContainText('India is listed')
  await expect(rows.nth(0)).toContainText('Minimum score not recorded'); await expect(rows.nth(0)).toContainText('Applications close: Not published')
  await expect(rows.nth(1)).toContainText('No country limit recorded'); await expect(rows.nth(1)).toContainText('Minimum score: ATAR 65 · GPA 5')
  await expect(rows.nth(2)).toContainText('Check the country rule'); await expect(rows.nth(2)).toContainText('South Asia')
  await expect(sec.getByText(PASSPORT_NOTE)).toHaveCount(1)
  // the one for other countries is counted and can be opened
  const other = sec.locator('[data-schol-other="1"]')
  await expect(other).toContainText('1 scholarship is left out because it is limited to other countries.')
  await other.getByRole('button', { name: 'Show it' }).click()
  await expect(rows).toHaveCount(4)
  await expect(other).toContainText('Diversity Scholarship'); await expect(other).toContainText('For students from: Vietnam, Kenya.')
  return sec
}

test('mocked browser: the list follows the chosen country, and is as before with none chosen', async ({ page }) => {
  test.setTimeout(120_000)
  await withPortal(page, REPLIES, async (base, calls) => { await journey(page, base, calls) })
})

test('@responsive the same on a phone, with nothing cut off', async ({ page }) => {
  test.setTimeout(120_000)
  await withPortal(page, REPLIES, async (base, calls) => {
    const sec = await journey(page, base, calls)
    expect(await page.evaluate(() => innerWidth)).toBeLessThanOrEqual(480)
    expect(await sec.evaluate(e => e.scrollWidth - e.clientWidth)).toBeLessThanOrEqual(1)
  })
})
