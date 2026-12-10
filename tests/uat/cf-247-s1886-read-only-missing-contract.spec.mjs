// Guards: CF-247 s1886, PR M "Read only what is missing" (APPROVED BY NAME, Platform Admin 10 Dec 2026 19:24 AEDT; COORD-20261210-1925-APPROVED-M): a read of a course page whose route fields are all filled is not queued unless its copy is new or a re-check is due; prove callers (golden canary, mapping qualification, engine pilot, course-monitor re-check, requalification reads) are never filtered; each skip is counted in the answer and in pipeline.read_skip_runs; the fields, labels and window are settings
// CF-247 s1886. supabase/migrations/20261214215000_cf247_pr_m_read_only_missing.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261214215000_cf247_pr_m_read_only_missing.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const body = (s, name) => { const i = s.indexOf(`create or replace function security.${name}(`); expect(i, name).toBeGreaterThan(-1); return s.slice(i, s.indexOf('$function$;', i)) }

test('the check skips only a course page whose route fields are all filled, and keeps a new copy or a due re-check', () => {
  const b = body(sql(), 'read_needed_v1')
  for (const x of ["'already_filled_skip'", "'reread_due'", "'copy_never_read'", "'recheck_due'", "'not_a_course_page'", "'route_not_listed'", "'field_missing'"]) expect(b).toContain(x)
  for (const t of ['catalogue.course_fees', 'catalogue.course_intakes', 'catalogue.course_english_requirements', 'catalogue.course_entry_requirements', 'c.description']) expect(b).toContain(t)
  expect(b).toContain("security.pipeline_num_v1('read.skip_filled_recheck_days', 30)")
  expect(b).toContain("'read.skip_filled_fields'")
  expect(b).not.toMatch(/\b20[2-9][0-9]\b/)   // the reporting year is computed, never written
})

test('the submit drops filled pages, answers and logs the skip, and never filters a prove caller', () => {
  const s = sql()
  expect(s).toContain("security.read_needed_v1(x.id, p_route)")
  expect(s).toContain("'already_filled_skip', coalesce(cardinality(v_skip), 0), 'already_filled_by_field', v_skip_field")
  expect(s).toContain('insert into pipeline.read_skip_runs')
  expect(s).toContain("current_setting('ondemand.skip_filled', true)")
  expect(s).toContain("'read.skip_filled_exempt_tags'")
  expect(s).toContain("perform set_config('ondemand.skip_filled', 'off', true);  -- PR M: a qualification read is never skipped")
  for (const tag of ['module-canary', 'module-qualification', 'engine-pilot-sandbox', 'd74-course-monitor']) expect(s).toContain(`"${tag}"`)
  for (const k of ['read.skip_filled', 'read.skip_filled_fields', 'read.skip_filled_recheck_days', 'read.skip_filled_exempt_tags']) expect(s).toContain(`('pipeline', '${k}',`)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function))\b/i)
})
