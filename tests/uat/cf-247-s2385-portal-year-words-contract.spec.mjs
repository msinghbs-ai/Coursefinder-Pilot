// Guards: CF-247 s2385 MainGreen-PortalYearWords (COORD-S1 release 677): an amount typed with "/year" is searched as "per year", and the deployed Portal test expects the period each fee is printed for
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { cardFeeNote, primaryFeeNote } from '../../portal/src/lib/courseDetailFormat.js'

const sql = readFileSync('supabase/migrations/20261217231097_cf247_s2385_portal_year_words.sql', 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const deployed = readFileSync('tests/uat/cf-247-s1479-portal-feedback-retest-deployed.spec.mjs', 'utf8')

test('one exact replacement on the live definition, for a slash after an amount only', () => {
  expect(code).toContain("is distinct from 'c50e50ba16131247424ca5ba7f93df2e'")
  expect(code).toContain("regexp_replace(lower(v_q_raw), '([0-9k])\\s*/\\s*(year|yr|annum)\\M', '\\1 per year', 'g')")
  expect(code).not.toMatch(/\b(drop|truncate|delete from|insert into|cron\.)\b/i)
  const asSql = (t) => t.toLowerCase().replace(/([0-9k])\s*\/\s*(year|yr|annum)(?![a-z0-9_])/g, '$1 per year')
  expect(asSql('Melbourne under $40,000/year')).toBe('melbourne under $40,000 per year')
  expect(asSql('40k / yr')).toBe('40k per year')
  for (const same of ['arts/law', 'foundation/year 12', '$40,000/yearly', '2027/2028']) expect(asSql(same)).toBe(same)
})

test('the period shown is the one the fee is printed for; a yearly fee still says per year', () => {
  expect(cardFeeNote({ basis: 'annual', year: 2027 })).toBe('per year · provider')
  expect(cardFeeNote({ basis: 'first_year', year: 2027 })).toBe('for the first year · provider')
  expect(primaryFeeNote({ printed_period: 'semester', year: 2027 })).toBe('per semester · 2027 fee · provider')
})

test('the deployed test holds each fee to its own data, and a yearly one to "per year"', () => {
  expect(deployed).toContain('cardFeeNote(i.fee)')
  expect(deployed).toContain('primaryFeeNote(held)')
  expect(deployed.match(/toMatch\(\/per year\/\)/g) || []).toHaveLength(2)
})
