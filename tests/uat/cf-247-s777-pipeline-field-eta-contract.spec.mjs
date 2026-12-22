// Guards: Platform Admin 19 Nov 2026 15:36 AEDT (chat S1-Build, s777): Coverage & completeness › Courses › Pipeline & field ETA shows, for all courses, a country or one university, each API v3 field as Admitted, Trying, Needs a source, Not possible and Wave 2 with the daily velocity, primary bottleneck and expected 100% achievable date; it reads one row of the readiness snapshot through the existing admin_field_coverage (action pipeline_eta, under 500 ms); no table and no consumer API function is added.
// The live rolled-back dry run (label live-dry-run) runs the migration's post-checks against production (ETA read 34 ms, a part 19 s on 19 Nov 2026).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { migrationPath } from './support/migration-files.mjs'

const m = fs.readFileSync(migrationPath('20261119174000_cf247_s777_pipeline_field_eta.sql'), 'utf8')
const c = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('only internal functions, one setting pair, one rollup target; nothing dropped, no table, no consumer API', () => {
  expect(m).toMatch(/^-- Replaces: nothing/m); expect(m).toMatch(/^-- Retires: nothing/m)
  expect(c).not.toMatch(/\b(create\s+(temp\w*\s+|unlogged\s+)?table|drop\s+(table|function|index)|truncate|delete\s+from|alter\s+table)\b/i)
  const created = [...c.matchAll(/create or replace function ([a-z_]+\.[a-z0-9_]+)\(/g)].map((x) => x[1])
  expect(created.filter((f) => !f.startsWith('pg_temp.'))).toEqual(['security.course_field_readiness_summary_v1', 'security.course_field_eta_v1', 'security.course_field_readiness_build_v1', 'security.course_field_readiness_tabs_v1'])
  expect(c).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(c).toContain("select pg_temp.cf_edit_def('public.admin_field_coverage(text,jsonb)'::regprocedure, 'bc8b60cb359741753cecabe2449aa30e',")
  expect(c).toContain("return security.course_field_eta_v1(coalesce(p_args->>'scope', 'all'), v_cc, v_pid, p_args->>'q');")
  expect(c).toContain("values ('course-field-readiness', null, 'select security.course_field_readiness_build_v1()', md5('select security.course_field_readiness_build_v1()'), '*/4 * * * *', 'A', 90, true, 'live', 20000,")
  for (const k of ["'readiness.snapshot_parts'", "'readiness.days_kept'"]) expect(c).toContain(k)
})

test('the snapshot lives in the job state table, one part a run; the read is one row; velocity is a 7-day window of daily marks', () => {
  expect(c).not.toContain('pipeline.admin_read_snapshots')
  expect(c).toContain("'course-field-readiness:p' || v_part")
  expect(c).toContain("where s.job_key = 'course-field-readiness:summary');")
  expect(c).toContain("filter (where d::date <= v_now::date - 7), min(d) filter (where d < v_now)) into v_base")
  expect(c).toContain("raise exception 'post-check: the ETA read took % ms and % ms'")
})

