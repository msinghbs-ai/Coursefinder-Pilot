// Guards: CF-247 s1679 (D61, COORD-20261206-220, -222, -226): engine release E1: workflow templates, stages and the module registry are data; one dispatcher (rollup target workflow-dispatch) advances every open run by its template's stage kinds inside a time budget; workflow-start opens university runs on the cadence within the per-country limit; no new cron job
// CF-247 s1679. supabase/migrations/20261213110000_cf247_s1679_engine_e1_workflows.sql
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213110000_cf247_s1679_engine_e1_workflows.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1679/e1-tests.sql', 'utf8')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')

test('workflows are data: templates, stages from a fixed set of kinds, a module registry and recovery rules', () => {
  for (const t of ['workflow_templates', 'workflow_stages', 'module_registry', 'recovery_rules']) {
    expect(M).toContain(`create table if not exists pipeline.${t} (`)
    expect(M).toContain(`comment on table pipeline.${t} is`)
  }
  expect(M).toContain("stage_kind text not null check (stage_kind in ('discover_sources', 'register_load', 'site_map', 'plan', 'fetch', 'read', 'admit', 'validate', 'publish', 'report'))")
  expect(M).toContain("('university.standard', 1, 'university', 'active', 'workflow.university.cadence_days'")
  expect((M.match(/\('university\.standard', 1, \d, '[a-z_]+'/g) || []).length).toBe(7)
  expect(M).toContain("('fees', 'Tuition fees'")
  expect(M).toContain("('intakes', 'Intakes'")
  expect(M).toContain('alter table pipeline.university_runs add column if not exists template_key text;')
})

test('one dispatcher and one starter, both rollup targets with the right md5 and catalogue rows; no cron job', () => {
  expect(M).toContain(`'select security.workflow_dispatch_tick_v1()', '${md5('select security.workflow_dispatch_tick_v1()')}', '*/2 * * * *'`)
  expect(M).toContain(`'select security.workflow_start_tick_v1()', '${md5('select security.workflow_start_tick_v1()')}', '11 * * * *'`)
  expect(M).toMatch(/insert into pipeline\.automation_catalogue[\s\S]*'workflow-dispatch'[\s\S]*'workflow-start'/)
  expect(M).not.toMatch(/cron\.schedule/)
  expect(M).toContain("security.pipeline_num_v1('workflow.dispatch_tick_seconds_max', 60)")
  expect(M).toContain("exit when extract(epoch from clock_timestamp() - t0) >= v_max;")
})

test("settings carry every limit (G2): cadence, open runs per country, batch, lease, wait, the day's Firecrawl credit cap", () => {
  for (const k of ['workflow.university.cadence_days', 'workflow.max_open_runs_per_country', 'workflow.dispatch_tick_seconds_max', 'workflow.lease_minutes', 'workflow.wait_minutes', 'fetch.batch_per_tick', 'fetch.daily_firecrawl_credits_max']) {
    expect(M).toContain(`('pipeline', '${k}', `)
  }
  expect(M).toContain("'HELD:BUDGET_GATE'")
})

test('stage kinds wrap the existing machinery, pre-checked by md5; nothing dropped', () => {
  for (const p of ["'1da83eb7%'", "'7724765b%'", "'d253da6f%'", "'7868419c%'", "'938f7cee%'", "'a7a05a5d%'"]) expect(M).toContain(`not like ${p}`)
  for (const f of ['security.university_run_plan_gate_v1(p_run)', 'security.ondemand_page_capture_v2(r.provider_id', 'security.mdg_cycle_start_v1(array[r.provider_id]', 'security.mdg_cycle_admit_v1(v_cycle)', 'security.mdg_cycle_step_v1(v_cycle)', 'security.mdg_cycle_c23_readback_v1(v_cycle)', 'security.mdg_cycle_revision_recheck_v1(v_cycle)']) expect(M).toContain(f)
  const code = M.replace(/\$(function|pre)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(CASES).toMatch(/^-- CF-247 s1679 executed cases\. Runs only inside a rolled-back rehearsal/)
})
