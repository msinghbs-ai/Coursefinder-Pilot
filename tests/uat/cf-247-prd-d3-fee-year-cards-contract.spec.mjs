// Guards: v7.2 PR-D D3 (Platform Admin 9 Dec 2026 17:45, PR-D approved by name; Portal feedback decision 8 Dec 2026: the fee year is the year the university prints next to the amount): every Portal search result names the fee's year beside the amount ("A$34,272 · 2027") on cards, list rows, the instant results and the Saved comparison, and a fee with no year says "year not stated"; the instant-search index carries the year of the fee it shows
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { feeYearText, cardFeeYear, cardFeeNote, primaryFeeNote, FEE_YEAR_NOT_STATED } from '../../portal/src/lib/courseDetailFormat.js'
import { buildIndex, searchIndex } from '../../portal/src/lib/searchCore.js'
import { withPortal } from './support/portal-mock.mjs'

const read = (p) => fs.readFileSync(p, 'utf8')
const M = read('supabase/migrations/20261214040100_cf247_prd_d3_search_index_fee_year.sql')

test('the words: the year beside the amount, "year not stated" when none is held', () => {
  expect(feeYearText({ year: 2027 })).toBe('2027')
  expect(feeYearText({ year: null })).toBe(FEE_YEAR_NOT_STATED)
  expect(FEE_YEAR_NOT_STATED).toBe('year not stated')
  expect(cardFeeYear({ year: 2027 })).toBe('· 2027')
  expect(cardFeeNote({ basis: 'annual' })).toBe('per year · provider')
  expect(primaryFeeNote({ year: 2027 })).toBe('per year · 2027 fee · provider')
  expect(primaryFeeNote({})).toBe('per year · year not stated · provider')
  const courses = read('portal/src/screens/Courses.jsx')
  expect(courses).toContain('{cardFeeYear(c.fee)}')
  expect(courses).toContain('fee={f.fee ? `${f.fee} · ${feeYearText(c.fee)}')
  expect(courses).toContain("c.fee_year !== undefined ? ` · ${c.fee_year || FEE_YEAR_NOT_STATED}` : ''")
  expect(read('portal/src/screens/Saved.jsx')).toContain('`per year · ${FEE_YEAR_NOT_STATED}`')
})

test('the instant-search index: fee_year is the last field, read by name; an index built before it shows no year words', () => {
  expect(M).toContain("<> 'a23d2bad51f3fe059706b0d3b21e4890' then")
  expect(M).toContain("'delivery', 'fee', 'currency', 'intake', 'code', 'fee_year'),")
  expect(M).toContain("and (o->>'amount')::numeric = d.provider_annual_tuition_amount)))")
  expect(M).toMatch(/^-- Retires: nothing/m)
  const fields = ['course_id', 'title', 'provider', 'country', 'level', 'field', 'states', 'delivery', 'fee', 'currency', 'intake', 'code']
  const row = ['c1', 'Bachelor of Nursing', 0, 'AU', 'bachelor', 'Nursing', [], [], 34272, 'AUD', null, '000001A']
  const withYear = buildIndex({ fields: [...fields, 'fee_year'], providers: [['p1', 'Example University']], rows: [[...row, 2027], ['c2', 'Bachelor of Nursing Science', 0, 'AU', 'bachelor', 'Nursing', [], [], 30000, 'AUD', null, '000002B', null]] })
  const hits = searchIndex(withYear, { q: 'nursing' }).items
  expect(hits.find((x) => x.course_id === 'c1').fee_year).toBe(2027)
  expect(hits.find((x) => x.course_id === 'c2').fee_year).toBeNull()
  const before = buildIndex({ fields, providers: [['p1', 'Example University']], rows: [row] })
  expect(before.rows[0].fee_year).toBeUndefined()
})

test('mocked browser: a search card shows "A$34,272 · 2027"; a fee with no year says "year not stated"', async ({ page }) => {
  test.setTimeout(120_000)
  const card = (id, title, fee) => ({ course_id: id, title, provider_name: 'Example University (synthetic)', level: 'Bachelor', city: 'MELBOURNE', state_code: 'VIC',
    duration_value: 3, duration_unit: 'years', fee, regulator: { scheme: 'cricos', label: 'CRICOS', code: '000000A' }, intakes: [], course_url: 'https://example.test/c' })
  await withPortal(page, {
    portal_course_search_v2: { understood: [], unresolved: [], exact: [card('c1', 'Bachelor of Nursing', { amount: 34272, per_year: 34272, currency: 'AUD', basis: 'annual', year: 2027 }),
      card('c2', 'Bachelor of Midwifery', { amount: 30100, per_year: 30100, currency: 'AUD', basis: 'annual', year: null })],
      exact_total: 2, alternatives: [], alternatives_total: 0, alternative_groups: [], statement: '2 courses.', sort: 'best', sorts: ['best'], removed_kinds: [], total: 2 },
  }, async (base) => {
    await page.goto(`${base}/#/courses?q=nursing`)
    const lines = page.locator('article.card.course .fee-line')
    await expect(lines).toHaveCount(2, { timeout: 30_000 })
    await expect(lines.nth(0)).toContainText('A$34,272')
    await expect(lines.nth(0).locator('[data-fee-year]')).toHaveText('· 2027')
    await expect(lines.nth(0)).toContainText('per year · provider')
    await expect(lines.nth(1).locator('[data-fee-year="none"]')).toHaveText('· year not stated')
  })
})
