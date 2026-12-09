// Guards: CF-247 PR-C C3 (COORD-20261209-023 and -025; PR-C approved by name 9 Dec 2026 17:45; D1, PA-016): the country chain is template rows run by the existing dispatcher (country runs, stages register_load, discover_sources, start_runs, report); every number is a setting, schedules are configuration rows and no country is written in code.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214030200_cf247_prc_c3_c4_country_runs.sql', 'utf8')
const stage = m.slice(m.indexOf('create or replace function security.country_stage_v1'), m.indexOf('revoke all on function security.country_stage_v1'))
const tick = m.slice(m.indexOf('create or replace function security.country_run_tick_v1'), m.indexOf('revoke all on function security.country_run_tick_v1'))

test('country runs are advanced by the existing dispatcher inside its budget; no cron job is added', () => {
  expect(m).toContain("'8d7c7703d1544346599dfe3b4a6aa9fb'")
  expect(m).toContain('v_cty := security.country_run_tick_v1(v_max - extract(epoch from clock_timestamp() - t0));')
  expect(m).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  for (const t of ['country_template_stages', 'country_workflow_schedules', 'country_runs', 'country_run_steps']) expect(m).toContain(`comment on table pipeline.${t} is '`)
})

test('country.chain is template rows: register_load, discover_sources, start_runs, report', () => {
  expect(m).toContain("('country.chain', 1, 'country', 'active', 'country.chain.cadence_days'")
  expect(m).toContain("('country.chain', 1, 1, 'register_load'), ('country.chain', 1, 2, 'discover_sources'), ('country.chain', 1, 3, 'start_runs'), ('country.chain', 1, 4, 'report')")
  expect(m).not.toMatch(/insert into pipeline\.country_workflow_schedules\s*\(/i)
})

test('register_load queues through the Layer 1 automatic-ingestion route under its own conditions; holds are named', () => {
  expect(stage).toContain("security.layer1_queue_system_run_v1(q.source_id, 'apply', 0, null,")
  expect(stage).toContain("when q.variance_decision is distinct from 'pass' then")
  expect(stage).toContain("'HELD:NO_REGISTER_SOURCE'")
  expect(stage).toContain("'HELD:REGISTER_NOT_LOADED'")
  expect(stage).toContain("security.pipeline_num_v1('country.register_fresh_days', 30)")
})

test('discover_sources and start_runs gate on configuration; start_runs uses the university template and the country cap', () => {
  expect(stage).toContain("'HELD:SOURCE_FINDER_OFF'")
  expect(stage).toContain("'HELD:NO_FEE_PROFILE'")
  expect(stage).toContain("security.workflow_attach_v1(v_run, 'university.standard',")
  expect(stage).toContain("security.pipeline_num_v1('workflow.max_open_runs_per_country', 3)")
  expect(stage).not.toMatch(/'(AU|NZ|CA|GB|US|IE)'/)
})

test('waits look again after a setting; a stage too old is held; a held stage ends the run', () => {
  expect(tick).toContain("security.pipeline_num_v1('country.stage_recheck_minutes', 30)")
  expect(tick).toContain("security.pipeline_num_v1('country.stage_max_age_hours', 72)")
  expect(tick).toContain("'STAGE_MAX_AGE'")
  expect(tick).toContain("set state = 'held', held_reason = coalesce(a->>'reason', 'held')")
  expect(m).not.toMatch(/\bdrop\s+(function|table|constraint)\b/i)
})
