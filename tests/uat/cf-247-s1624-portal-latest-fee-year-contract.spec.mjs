// Guards: CF-247 s1624 (COORD-20261205-011 (6), COORD-20261205-003): the portal's one yearly fee is the latest fee year among the course's annual and indicative-annual options, as the website and Zoho choose it; an earlier year only when no later one is held, named with its year; within a year an exact yearly fee comes before an indicative one
// CF-247 s1624. supabase/migrations/20261213076500_cf247_s1624_portal_latest_fee_year.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213076500_cf247_s1624_portal_latest_fee_year.sql', 'utf8')
const F = fs.readFileSync('portal/src/lib/courseDetailFormat.js', 'utf8')

test('the live definition is checked first and the signature is kept', () => {
  expect(M).toContain("<> 'deaac05fc1beff30cd6b2c5508d8fc65' then")
  expect(M).toContain('create or replace function portal.primary_fee_v1(p_options jsonb, p_amount numeric, p_currency text)')
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('the latest fee year wins, annual and indicative-annual alike; exact before indicative within a year', () => {
  expect(M).toContain("where o->>'basis' in ('annual', 'indicative_annual', 'current indicative annual international tuition') and")
  expect(M).toContain("order by case when o->>'fee_year' ~ '^[0-9]{4}$' then (o->>'fee_year')::int end desc nulls last,")
  expect(M).toContain("case when o->>'basis' = 'annual' then 0 else 1 end,")
  // no preference for the current calendar year any more
  expect(M).not.toContain("extract(year from now()")
})

test('the card names the year it shows', () => {
  // v7.2 PR-D D3 (9 Dec 2026): a fee with no year now says so ("year not stated") instead of leaving the year out
  expect(F).toContain("f.year ? `${f.year} fee` : FEE_YEAR_NOT_STATED")
})

