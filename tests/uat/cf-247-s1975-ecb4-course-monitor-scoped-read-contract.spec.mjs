// Guards: CF-247 s1975 Engine-ContainerExecutionBoundary ECB-4 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 16:03 item 5): the course-page monitor's receipt reads one link's scope, made from the whole-set scope's own text, with every outcome unchanged
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217172300_cf247_s1975_ecb4_course_monitor_scoped_read.sql', 'utf8')
const FIX = fs.readFileSync('tests/fixtures/s1975/course-monitor-scope-sql-test.sql', 'utf8')

test('the receipt reads one link: derived from the reviewed scope text, guarded, read back against the whole set', () => {
  expect(MIG).toContain("if md5(v_def) <> 'f1d5e8df1960d635a3e94fc098bcbb14' then raise exception")
  expect(MIG).toContain("if md5(v_rec) <> 'ce8892ad849dcd82d967ead75f4e047c' then raise exception")
  expect(MIG).toContain("replace(v_def, 'security.d74_course_monitor_scopes_v1()', 'security.d74_course_monitor_scope_v1(p_link uuid)')")
  expect(MIG).toContain("and l.id = p_link  -- s1975: one link")
  expect(MIG).toContain("execute replace(v_rec, 'from security.d74_course_monitor_scopes_v1() s', 'from security.d74_course_monitor_scope_v1(p_link) s  /* s1975: one link */');")
  expect(MIG).toContain("raise exception 's1975 read-back: the one-link scope differs for link %', l;")
  // no catalogue value is written into the migration: the scope's conditions come from the live function text
  expect(MIG).not.toMatch(/iso_alpha2\s*=\s*'/)
  expect(MIG).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})

test('the fixture proves held, baseline, scope changed and an unknown link', () => {
  for (const s of ["'held', 'TEST'", "r->>'status' is distinct from 'baseline'", "r->>'reason' is distinct from 'LINK_SCOPE_CHANGED'", "an unknown link has a scope"]) expect(FIX).toContain(s)
})
