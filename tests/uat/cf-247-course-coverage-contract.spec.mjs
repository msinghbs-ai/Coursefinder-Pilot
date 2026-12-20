// Guards: CF-247 course coverage: coverage model, schedule and governed read
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

// CF-247 complete coverage: every active Australian course has one state per attribute, rebuilt hourly and kept daily.
test('coverage model, schedule and governed read', () => {
  const m = fs.readFileSync('supabase/migrations-archive/20260929100000_cf247_course_coverage_statistics.sql', 'utf8')
  for (const s of ["'admitted'", "'in_review'", "'awaiting_l3'", "'not_on_page'", "'blocked'", "'page_found'", "'site_known'", "'no_website'", "'missing_l1'"]) expect(m).toContain(s)
  for (const a of ["'official_url'", "'provider_tuition'", "'english'", "'intakes'", "'registered_tuition'", "'duration'", "'campus'"]) expect(m).toContain(a)
  expect(m).toContain("cron.schedule('course-coverage-build','47 * * * *'")
  expect(m).toContain("security.current_role_rank()<1 then raise exception 'assigned CourseFinder role required'")
  expect(m).toContain("if p_operation in ('course_coverage','course_coverage_courses') then return security.admin_course_coverage_read(p_operation,p_args); end if;")
})

