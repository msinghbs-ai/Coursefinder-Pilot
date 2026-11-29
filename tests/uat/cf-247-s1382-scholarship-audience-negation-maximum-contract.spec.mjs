// Guards: PC-20261129-1359-DELIVERY (S2-Build: Kangan negation-aware audience and value maximum, AI criterion propagation qualification) and the scholarship quote rule (v0.20.2: the quote must itself say who it is for): a quote that names international students only to exclude them never proves international or both; a value quote prints a ceiling only when the ceiling words stand before a currency amount or a percentage
// s1382: sch-audience.ts scholarshipIntlNegated / scholarshipValueIsMaximum, wired into index.ts checkScholarshipAnswer (audience, value_is_maximum) and judgeScholarshipRecheck.
// Cases are the stored Kangan Mick Young quotes (admit extraction 18 Nov 2026 03:32 AEDT) and value texts of published scholarships read 29 Nov 2026 14:40 AEDT.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { scholarshipIntlNegated, scholarshipValueIsMaximum } from '../../supabase/functions/coverage-sweep/sch-audience.ts'

const KANGAN_AUDIENCE = 'Applicants must be prospective a prospective domestic student with temporary Australian Visas, or non-Australian residents. Not valid for International students'
const KANGAN_VALUE = 'This scholarship can benefit domestic students with a reduction of their course fees, up to the value of $500.'

test('Kangan Mick Young: the exclusion does not prove international; the value is a ceiling', () => {
  expect(scholarshipIntlNegated(KANGAN_AUDIENCE)).toBe(true)
  expect(scholarshipValueIsMaximum(KANGAN_VALUE)).toBe(true)
})

test('audience: exclusions are negated; a quote that opens the award to international students is not', () => {
  for (const q of ['International students are not eligible for this scholarship', 'Open to domestic students only', 'This award is not available to international students.',
                   'Excludes international students', 'Only open to domestic applicants'])
    expect(scholarshipIntlNegated(q)).toBe(true)
  for (const q of ['This scholarship is open to domestic and international students.', 'Available to international students commencing in 2027',
                   'Open to both domestic and international students; not available to international students studying online', 'For international students from India'])
    expect(scholarshipIntlNegated(q)).toBe(false)
})

test('value ceiling: published value texts that print a ceiling before an amount or a percentage', () => {
  for (const q of ['Up to A$15,000', 'Total scholarship value: Up to $12 000', 'up to 100% of tuition fees', '100% fee remission and up to $138,000', 'offers up to 30 % off tuition fees',
                   'Maximum Amount: $1,000', 'Value: $20,000 maximum', 'The bursary will have a maximum value of $2000 to be paid in one instalment.', 'scholarship of UP TO AU$20,000*',
                   'Recipients may receive up to CAN $15,000.', 'valued at up to AUD $15,000 per year', 'Up to NZD$15,000 towards tuition fees', 'up to $18,000 CAD per year off of their tuition',
                   'up to a $1000 maximum for each student', 'These scholarships offer up to a NZ$4000 reduction in tuition fees', 'This Scholarship covers a maximum of 15% off the tuition fee'])
    expect(scholarshipValueIsMaximum(q)).toBe(true)
})

test('value ceiling: a duration, a count or a fixed amount is not a ceiling', () => {
  for (const q of ['China Scholarship Council (CSC) PhD scholarships are for a period of up to four years of study.', '$5,000 or $10,000 per year contribution towards tuition fees (up to 240 credit points or three years maximum)',
                   '100% of English Language Program tuition fees for up to 10 weeks', '$10,000 paid per annum for up to a maximum of 3 years.', 'Number available: Up to 40 awards',
                   'Value $7,000 per annum. up to 4 on offer Number of scholarships awarded', 'Up to two scholarships valued at $500 per student per semester.',
                   'A maximum of five, $2,000 scholarships will be awarded', "You'll receive a stipend scholarship of $32,500 per annum for a maximum duration of 3.5 years",
                   '$40,109 p.a. (up to 3.5 years)', 'Value $5,000 per year for up to four years', '50% tuition fee waiver for up to 5 years.', 'The scholarship provides $10,000 a year.'])
    expect(scholarshipValueIsMaximum(q)).toBe(false)
})

test('wired: checkScholarshipAnswer and judgeScholarshipRecheck refuse a negated international quote; value_is_maximum only for a proven amount or percentage', () => {
  const src = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  expect(src).toContain('import { scholarshipIntlNegated, scholarshipValueIsMaximum } from "./sch-audience.ts"')
  expect(src).toContain('(INTL_WORDS.test(String(a?.audience_quote || "")) || foreignNamed(a?.audience_quote, home)) && !scholarshipIntlNegated(a?.audience_quote)')
  expect(src).toContain('INTL_WORDS.test(aq) && !scholarshipIntlNegated(aq)')
  expect(src).toContain('value_is_maximum: (v.kind === "fixed_amount" || v.kind === "percentage") && valueOk && scholarshipValueIsMaximum(v.quote)')
})
