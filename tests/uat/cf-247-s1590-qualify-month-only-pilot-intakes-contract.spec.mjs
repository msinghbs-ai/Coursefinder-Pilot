// Guards: CF-247 s1590 (consolidated handover B2, B7, 3 Dec 2026): a page whose pilot intakes are month labels with no year is qualified by start month
// against the reader's rows for the target year; pages whose pilot intakes carry a year are compared by period and year as before.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213056000_cf247_s1590_qualify_month_only_pilot_intakes.sql', 'utf8')

test('month comparison only for month-only pilot pages; the year comparison is kept', () => {
  expect(M).toContain("'4002161ed4ad40e28a6594230c905b50'")
  expect(M).toContain("not exists (select 1 from jsonb_array_elements(f0.pv->'intakes') z0 where nullif(z0->>'year', '') is not null)) pm")
  expect(M).toContain("extract(month from nullif(z->>'date', '')::date)::int")
  expect(M).toContain("coalesce(case when z->>'kind' = 'month' then array_position(")
  expect(M.match(/where nullif\(z->>'year', ''\)::int = v_year and not/g)?.length).toBe(2)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
