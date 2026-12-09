// Guards: v7.2 PR-D D1 (Platform Admin 9 Dec 2026 17:45, PR-D approved by name; PR-A item A5; Portal feedback decision 9 Dec 2026: a semester-only fee is shown as printed, "per semester", never converted): the Portal shows a fee with the period the university prints ("A$16,900 per semester · 2027") from the fee row's printed period or basis, never multiplies or divides it, never totals it, and works whether or not PR-A's printed columns exist yet
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { feePeriodText, feeIsPerPeriod, feeAmount, primaryFeeAmount, primaryFeeNote } from '../../portal/src/lib/courseDetailFormat.js'
import { withPortal } from './support/portal-mock.mjs'

const read = (p) => fs.readFileSync(p, 'utf8')
const M = read('supabase/migrations/20261214040200_cf247_prd_d1_d6_course_detail_printed_fee_and_outcomes.sql')

test('the period: the printed words first, then the printed period, then a basis naming a period; a year or no basis is "per year"', () => {
  expect(feePeriodText({ printed_period_phrase: 'per 120 credit points', printed_period: 'credit', basis: 'annual' })).toBe('per 120 credit points')
  expect(feePeriodText({ printed_period: 'semester', basis: 'annual' })).toBe('per semester')
  expect(feePeriodText({ basis: 'session' })).toBe('per session')
  expect(feePeriodText({ basis: 'per_trimester' })).toBe('per trimester')
  for (const b of ['annual', 'indicative_annual', 'current indicative annual international tuition', null]) expect(feePeriodText({ basis: b })).toBe('per year')
  for (const b of ['total', 'total_indicative', 'registered_total_course']) { expect(feePeriodText({ basis: b })).toBe('for the whole course'); expect(feeIsPerPeriod({ basis: b })).toBe(false) }
  expect(feeIsPerPeriod({ basis: 'semester' })).toBe(true)
})

test('the amount is the printed amount, as printed: never converted', () => {
  expect(feeAmount({ amount: 16900, currency: 'AUD', basis: 'semester' })).toBe('A$16,900 per semester')
  expect(feeAmount({ amount: null, printed_amount: 16900, printed_period: 'semester', currency: 'AUD' })).toBe('A$16,900 per semester')  // PR-A option (a): v2 amount null
  expect(feeAmount({ amount: 34272, currency: 'AUD', basis: 'annual' })).toBe('A$34,272')
  expect(primaryFeeAmount({ printed_amount: 16900, printed_period: 'semester', currency: 'AUD', per_year: 33800 })).toBe('A$16,900')
  expect(primaryFeeNote({ printed_period: 'semester', year: 2027 })).toBe('per semester · 2027 fee · provider')
  // the card never works out a total from a fee printed for another period
  expect(read('portal/src/screens/Courses.jsx')).toContain("(c.fee?.basis || 'annual') === 'annual' && !feeIsPerPeriod(c.fee) ? money(")
})

test('the read: Course details sends the printed columns from the fee row as a whole, so it works before and after PR-A adds them', () => {
  expect(M).toContain("<> '5612c0c2e14fe5ef370775b5db742cbd' then")
  expect(M).toContain("'printed_amount', to_jsonb(f)->'printed_amount', 'printed_period', to_jsonb(f)->'printed_period',")
  expect(M).toContain("'printed_period_phrase', to_jsonb(f)->'printed_period_phrase')")
  expect(M).not.toMatch(/\bf\.printed_/)  // never named as a column, so the read does not depend on PR-A's columns existing
  expect(M).toMatch(/^-- Replaces: portal\.course_detail_v1/m)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('mocked browser: Course details shows a semester fee as printed when no yearly fee is held', async ({ page }) => {
  test.setTimeout(120_000)
  const id = '22222222-2222-4222-8222-222222222222'
  const card = { course_id: id, title: 'Master of Engineering', provider_name: 'Example University (synthetic)', level: 'Master', city: 'MELBOURNE', state_code: 'VIC', duration_value: 2, duration_unit: 'years',
    fee: null, regulator: { scheme: 'cricos', label: 'CRICOS', code: '000000A' }, intakes: [], course_url: 'https://example.test/c' }
  await withPortal(page, {
    portal_course_search_v2: { understood: [], unresolved: [], exact: [card], exact_total: 1, alternatives: [], alternatives_total: 0, alternative_groups: [], statement: '1 course.', sort: 'best', sorts: ['best'], removed_kinds: [], total: 1 },
    portal_course_detail_v1: { course_id: id, title: 'Master of Engineering', provider: { id: 'p1', name: 'Example University (synthetic)', country_code: 'AU' }, level: { code: 'masters_coursework', name: 'Master' },
      primary_fee: null, fees: [{ year: 2027, audience: 'international', fee_type: 'provider_current_tuition', amount: null, currency: 'AUD', basis: 'semester', printed_amount: 16900, printed_period: 'semester', printed_period_phrase: null }],
      campuses: [], intakes: [], entry_requirements: [], english_requirements: [], career_outcomes: [], entry_matrix: [], field_outcomes: [] },
    portal_course_scholarships_v1: { provider_total: 0, total: 0, shown: 0, items: [] },
  }, async (base) => {
    await page.goto(`${base}/#/courses?q=engineering`)
    await page.getByRole('button', { name: 'Course details' }).first().click({ timeout: 30_000 })
    const fee = page.locator('[data-fee-printed]')
    await expect(fee).toContainText('A$16,900 per semester', { timeout: 20_000 })
    await expect(fee).toContainText('2027')
    await expect(page.getByText('Annual tuition fee: Not recorded')).toHaveCount(0)
  })
})
