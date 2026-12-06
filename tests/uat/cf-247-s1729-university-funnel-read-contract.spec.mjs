// Guards: CF-247 s1729 (gap closure plan v1.0 U-2, COORD-20261207-310; s930): the signed per-university funnel read lists every priority university (pipeline.d74_intake_priority) plus every university with a D74 result or a refused run, never cut by a limit, with its D74 rows by field for the configured reporting year, live runs by state and refused runs (live and requalification sandbox) by template, stage and reason; a priority university with no results stays distinct from zero
// CF-247 s1729. supabase/migrations/20261213160500_cf247_s1729_university_funnel_read.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213160500_cf247_s1729_university_funnel_read.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const screens = fs.readFileSync('admin/src/lib/screens.js', 'utf8')

test('signed Platform Admin only; signed-in users may execute, anon may not; read only', () => {
  expect(body).toContain("if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then")
  expect(body).toContain("raise exception 'Signed Platform Admin required' using errcode = '42501';")
  expect(body).toContain('revoke all on function public.admin_university_funnel_v1() from public, anon;')
  expect(body).toContain('grant execute on function public.admin_university_funnel_v1() to authenticated;')
  expect(body).not.toMatch(/\b(insert into|update|delete from) pipeline\.(d74_|university_runs)/)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
})

test('the reporting year is the same setting-driven year as the overview, never typed', () => {
  expect(body).toContain("extract(year from (now() at time zone 'Australia/Melbourne'))::integer")
  expect(body).toContain("security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::integer")
  expect(body).toContain('v_funnel := security.d74_funnel_v1(v_year);')
  expect(body).not.toMatch(/\b20[2-9][0-9]\b/)
})

test('members are the priority cohort, D74 results and refused runs; none cut by a limit (s930)', () => {
  expect(body).toContain('select provider_id from pipeline.d74_intake_priority')
  expect(body).toContain('union select provider_id from funnel')
  expect(body).toContain('union select provider_id from refused')
  expect(body).not.toMatch(/\blimit\b/i)
  expect(body).toContain("'in_cohort', i.provider_id is not null, 'priority_rank', i.priority_rank")
  expect(body).toContain("'has_results', exists (select 1 from funnel f where f.provider_id = m.provider_id)")
  expect(body).toContain('order by (i.provider_id is null), i.priority_rank, p.display_name, m.provider_id')
})

test('refused runs by template, sandbox flag, recorded stage and reason; requalification (sandbox) refusals are counted, not hidden', () => {
  expect(body).toContain("coalesce(r.report->'held'->>'stage', 'unrecorded') as stage")
  expect(body).toContain("coalesce(r.report->'held'->>'reason', 'unrecorded') as reason")
  expect(body).toContain("where r.state = 'refused' and r.provider_id is not null")
  expect(body).not.toContain("where r.state = 'refused' and not r.sandbox")
  expect(body).toContain("'live', coalesce((select sum(x.runs) from refused x where x.provider_id = m.provider_id and not x.sandbox), 0)")
  expect(body).toContain("'sandbox', coalesce((select sum(x.runs) from refused x where x.provider_id = m.provider_id and x.sandbox), 0)")
  expect(body).toContain("jsonb_build_object('template', x.template_key, 'sandbox', x.sandbox, 'stage', x.stage,")
})

test('University funnel reads this function', () => {
  expect(screens).toContain("'university-funnel', 'University funnel', '/university-funnel', PLATFORM_ADMIN_RANK, 'built', ['admin_university_funnel_v1']")
})
