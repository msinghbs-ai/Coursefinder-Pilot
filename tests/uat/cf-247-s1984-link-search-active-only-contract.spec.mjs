// Guards: CF-247 s1984 R8 (COORD-S1 decision 17 Dec 2026 17:30 AEDT, admin #3438, under the #2264 Engine-V74-LinkStateReconciliation approval): the course link search picker never sends a retired, inactive or suspended course, at the pick and again at the claim; their queue rows stay untouched
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175100_cf247_s1984_link_search_active_courses_only.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1984: two guarded edits of svc_course_link_search_next; lifecycle checked at the pick and the claim; nothing else changed', () => {
  expect(MIG).toContain("<> 'b4edde8aedba16fff9e01d5b4ce53fd8' then")
  expect(CODE).toContain("and c.lifecycle_status = 'active'  -- s1984 R8: never a retired, inactive or suspended course")
  expect(CODE).toContain("where s.state = 'queued' and s.course_id = any (v_ids) and c.lifecycle_status = 'active'  -- s1984 R8: checked again at the claim")
  expect(CODE).toContain('execute replace(replace(d, a1_old, a1_new), a2_old, a2_new);')
  expect(CODE).not.toMatch(/https?:\/\/[a-z]/i)
  expect(CODE).not.toMatch(/insert into|update pipeline|update catalogue|delete from|drop table|drop function|cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1984/link-search-active-only-sql-test.sql', 'utf8')
  for (const n of [1, 2, 3, 4, 5, 6]) expect(fx).toContain(`'PASS ${n} `)
})
