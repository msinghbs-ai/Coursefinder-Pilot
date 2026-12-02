// Guards: overnight build Track W F8: the fee page enqueue is year-aware; a course with only an older-year provider tuition fee is read again when its page is captured again; holds, Layer 4 pending and the same-page check stay
// CF-247 S1546. supabase/migrations/20261212074000_cf247_s1546_fee_enqueue_year_aware.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212074000_cf247_s1546_fee_enqueue_year_aware.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('only a next-year (or undated) provider tuition fee satisfies the course, from the rolling Melbourne year', () => {
  expect(code).toContain("and (f.fee_year is null or f.fee_year >= extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1))")
  expect(code).not.toMatch(/\b20[2-9][0-9]\b(?![0-9])/)
})

test('an md5-guarded in-place edit that keeps holds and Layer 4; no canonical change, nothing dropped', () => {
  expect(code).toContain("<> 'a55128ad894d440f28645e56ee43161d' then")
  expect(code).toContain("raise exception 's1546: fragment % does not occur exactly once', i;")
  expect(code).toContain("position('fees.respect_holds_on' in d) = 0 or position('provider_current_tuition_validation' in d) = 0")
  expect(code).toContain("raise exception 's1546 post-check: a canonical fee row changed';")
  expect(code).not.toMatch(/(update|insert into|delete from)\s+catalogue\.course_fees/i)
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
