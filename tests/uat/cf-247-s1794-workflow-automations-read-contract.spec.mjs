// Guards: CF-247 s1794 (Platform Admin 7 Dec 2026 15:26, COORD-20261207-374; simple flow v1.1 sections 2a and 2b, D82; s930): the signed Workflow & automations read returns the university workflow steps with where each runs, every university's recent runs and last run with its recorded reason, the jobs still on a Supabase schedule, and every retiring job and every never-restored paused job that is still off, with its replacement and retire date; read only, Curator or higher, no list cut by a limit.
// CF-247 s1794. supabase/migrations/20261213233000_cf247_s1794_workflow_automations_read.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213233000_cf247_s1794_workflow_automations_read.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const screens = fs.readFileSync('admin/src/lib/screens.js', 'utf8')

test('signed Curator or higher; signed-in users may execute, anon may not; read only; nothing dropped or deleted', () => {
  expect(body).toContain('if v_actor is null or v_rank < 3 then')
  expect(body).toContain("raise exception 'Signed Curator or higher required' using errcode = '42501';")
  expect(body).toContain('stable security definer')
  expect(body).toContain("set search_path to ''")
  expect(body).toContain('revoke all on function public.admin_workflow_automations_v1() from public, anon;')
  expect(body).toContain('grant execute on function public.admin_workflow_automations_v1() to authenticated;')
  expect(body).not.toMatch(/\b(update|delete from)\b/i)
  expect(body).not.toMatch(/insert into (?!pipeline\.(platform_toolset_settings|component_register))/)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toContain("('function', 'public.admin_workflow_automations_v1', 'Operations', 'Workflows',")
})

test('the run window is a setting with a label, range, unit and used_by (G2); the stage-to-place mapping is the only fixed line', () => {
  expect(body).toMatch(/\('pipeline','workflow\.screen_days','[^']+',\s*\n\s*'[^']*(?:''[^']*)*',\s*\n\s*'number','7',1,60,'days',\d+,'Workflows','public\.admin_workflow_automations_v1/)
  expect(body).toContain("v_days := greatest(1, security.pipeline_num_v1('workflow.screen_days', 7)::integer);")
  expect(body).toContain('make_interval(days => v_days)')
  expect(body).not.toMatch(/interval '/)
  expect(M).toMatch(/-- fixed: where each stage kind runs \(simple flow v1\.1 section 2a, D82\)/)
  expect(body).toContain("when s.stage_kind = 'fetch' or s.engine_kind = 'website_discover' then 'fetcher'")
  expect(body).toContain("when s.stage_kind = 'read' then 'reader_container'")
})

test('universities, scheduled jobs and retiring jobs are full lists; paused jobs never restored are listed even when not marked retiring (s930, D82)', () => {
  expect(body.replace(/order by t\.version desc limit 1/, '')).not.toMatch(/\blimit\b/i)
  expect(body).toContain("r.template_key in ('university.standard', 'university.requalify')")
  expect(body).toContain('not coalesce(r.sandbox, false)')
  expect(body).toContain("coalesce(r.report -> 'held' ->> 'reason', r.report -> 'stop' ->> 'reason', r.report ->> 'stop') as reason")
  expect(body).toContain("where s.kind = 'job' and s.switched_off and s.restored_at is null")
  expect(body).toContain('full join paused pz on pz.name = cr.name')
  expect(body).toContain('where cr.name is not null or not coalesce(j.active, false)')
  expect(body).toContain("from cron.job j left join pipeline.automation_catalogue c on c.jobname = j.jobname where j.active")
  for (const key of ["'steps'", "'universities'", "'scheduled'", "'retiring'", "'days'", "'template'"]) expect(body).toContain(key)
})

test('the new Admin registers Workflow & automations on this read for Curator and above', () => {
  expect(screens).toContain("S('Configuration', 'workflow', 'Workflow & automations', '/workflow', CURATOR, 'built', ['admin_workflow_automations_v1'], null,")
})
