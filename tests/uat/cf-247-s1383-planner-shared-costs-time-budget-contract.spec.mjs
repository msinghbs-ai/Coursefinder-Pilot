// Guards: CF-247 s1383 (Platform Admin 29 Nov 2026 16:43 AEDT, PC-20261129-OUTCOME-RELIABILITY P0, DW-02/DW-21/DW-17): the hourly automatic planner (job 249, security.enrich_plan_auto_v1) works out the global unit costs once per run and hands them to each provider's plan, starts no further provider after plans.auto_time_budget_seconds, and skips a provider whose plan fails instead of failing the run; no new job, table, scheduler or time-out change.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261201184000_cf247_s1383_planner_shared_costs_time_budget.sql', 'utf8')

test('s1383: the unit costs are worked out once per automatic run and read by each provider plan (Run now unchanged)', () => {
  expect(sql).toContain("perform set_config('enrich.unit_costs', security.enrich_unit_costs_v1()::text, true);")
  expect(sql).toContain("c jsonb := coalesce(nullif(current_setting(''enrich.unit_costs'', true), '''')::jsonb, security.enrich_unit_costs_v1()) /* s1383: shared once per automatic run */;')")
  // transaction-local: the shared value never outlives the run
  expect(sql).not.toMatch(/set_config\('enrich\.unit_costs',[^;]*false\)/)
})

test('s1383: the run stops starting providers after its time budget, a G2 setting with label, range, unit and used_by', () => {
  expect(sql).toContain("v_budget int := security.pipeline_num_v1('plans.auto_time_budget_seconds', 75)::int;")
  expect(sql).toContain('if clock_timestamp() - v_t0 > make_interval(secs => v_budget) then v_budget_stop := true; exit; end if;')
  expect(sql).toMatch(/'plans\.auto_time_budget_seconds', 'number', '75'::jsonb, 'Automatic planner: time for one hourly run'/)
  expect(sql).toMatch(/'seconds', 30, 110, 'Onboarding', 122, 'job enrich-plan-auto/)
  expect(sql).toContain('on conflict (toolset_key, key) do nothing;')
})

test('s1383: the per-provider AER eligibility search is skipped only when the AER scheduler\'s fresh record found none waiting, unrefused and unheld', () => {
  expect(sql).toContain("perform set_config('enrich.aer_none', case when exists (select 1 from (select a.* from pipeline.aer_schedule_runs a order by a.ran_at desc limit 1) a")
  expect(sql).toContain("where a.ran_at > now() - make_interval(mins => security.pipeline_num_v1('plans.aer_snapshot_minutes', 90)::int)")
  expect(sql).toContain("and a.course_reads = 0 and a.refusal is null and jsonb_array_length(coalesce(a.detail->'new', '[]'::jsonb)) = 0")
  expect(sql).toContain("v_ent := case when current_setting('enrich.aer_none', true) = '1' then 0")
  expect(sql).toMatch(/'plans\.aer_snapshot_minutes', 'number', '90'::jsonb/)
})

test('s1383: one provider failure is noted and skipped; a cancel still ends the run; the run note says what happened', () => {
  expect(sql).toContain('exception when query_canceled then raise;')
  expect(sql).toContain('v_failed := v_failed + 1;')
  expect(sql).toContain("'failed', v_failed, 'errors', v_errors, 'budget_stop', v_budget_stop,")
})

test('s1383: anchored, md5-guarded and idempotent; no table, job, scheduler, time-out, lock or consumer change', () => {
  expect(sql).toContain("'f5d2c19a6ba027d26c3939483b16f933'")
  expect(sql).toContain("'b637caae7b71d9930a9f6cddd63e128c'")
  expect(sql).toContain('found % times')
  expect(sql).toContain('already applied')
  expect(sql).toContain('security.consumer_api_check_v1()')
  expect(sql).toContain('manual locks changed')
  expect(sql).toContain('active job count changed')
  expect(sql).toMatch(/^-- Replaces: /m)
  expect(sql).toMatch(/^-- Retires: nothing\./m)
  expect(sql).not.toMatch(/create table|alter table|cron\.(schedule|alter_job|unschedule)|statement_timeout|manual_lock_set|insert into pipeline\.manual_locks/i)
  expect(sql).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
