// Guards: CF-247 s1506 (E13 incomplete-read gate, Layer 4 1eb9a6f2 refused 1 Dec 2026): native module native-l3-course-page submits only a complete
// one-row read from a course page that is no other programme's bound page; any other read is held with its reason.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210091000_cf247_s1506_native_course_submit_rules.sql', 'utf8')

test('s1506: shared pages are not targets and not submitted; only one-row reads are submitted', () => {
  expect(SQL).toContain("then 'the course page is also the bound page of another programme (E13: rows cannot be told apart by programme)'")
  expect(SQL).toContain("if jsonb_array_length(r.rows) <> 1 then")
  expect(SQL).toContain("submit_note = 'held: the course page is also another programme''s bound page (E13)'")
  expect(SQL).toContain("security.native_intake_submit_v1('native-l3-course-page'")
  expect(SQL).toContain("revoke all on function security.native_l3_course_page_v1() from public, anon, authenticated, service_role;")
  expect(SQL).toMatch(/-- Replaces: .+\n-- Retires: nothing/)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
