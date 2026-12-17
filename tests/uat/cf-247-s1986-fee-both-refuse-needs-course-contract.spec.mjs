// Guards: CF-247 s1986 (s1982 approval, Platform Admin 17 Dec 2026 12:32, COORD-S1 #3410 "same course"; SS-Programme-Control HOLD on Pilot #2288; Platform Admin P0 18:01 item 2): two fee refusals compare equal only for the same named course; null/null refusals stay unequal
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175300_cf247_s1986_fee_both_refuse_needs_course.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1986: both-refuse rule and label need a named course on both sides; guarded edit; nothing else changed', () => {
  expect(MIG).toContain("<> '8976718bb3df5a7f46ed89206b631e63' then")
  expect(CODE).toContain('and a.course_id is not null and a.course_id = b.course_id),  -- s1986: a named course on both sides')
  expect(CODE).toContain("and a.course_id is not null and a.course_id = b.course_id then 'both_refuse' end")
  expect(CODE).toContain('execute replace(replace(d, a_old, a_new), b_old, b_new);')
  expect(CODE).not.toMatch(/insert into|update pipeline|update catalogue|delete from|drop table|drop function|cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1986/fee-both-refuse-needs-course-sql-test.sql', 'utf8')
  for (let n = 1; n <= 6; n++) expect(fx).toContain(`'PASS ${n} `)
})
