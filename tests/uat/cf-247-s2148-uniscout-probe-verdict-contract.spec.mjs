// Guards: COORD-S1 release 126 item 1 (P0, Platform Admin 22 Dec 2026 05:37, "make sure all 9 modules are working end to end"; Engine-ModulesEndToEnd):
// UniScout's probe verdict no longer raises an ambiguous column, and profiles left open by an ended run are closed with a reason after a setting's age.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200000_cf247_s2148_uniscout_probe_verdict.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2148_uniscout_probe_verdict.sql', 'utf8')

test('the stage is edited against the definition read; no x alias is left; a new run closes older open profiles', () => {
  expect(code).toContain("'security.uniscout_stage_v1(uuid,text,jsonb)'::regprocedure, '1673b29eef6d6fa2a123229c4946dc1c'")
  const fresh = code.split('array[')[2].split('do $rb$')[0]
  expect(fresh).not.toMatch(/jsonb_array_elements\(v_results\) x /)
  expect(fresh).toContain("jsonb_array_elements(v_results) pr where pr->'missing_sections'")
  expect(fresh).toContain("jsonb_array_elements(v_results) pr where pr->>'own_code'")
  expect(fresh).toContain('perform security.uniscout_profile_close_ended_v1(r.provider_id, true, true);')
})

test('closure: ended runs only, after a setting (G2), with a reason, preview by default, service only', () => {
  expect(code).toContain("'pipeline', 'uniscout.profile_stale_minutes'")
  expect(code).toContain("security.pipeline_num_v1('uniscout.profile_stale_minutes', 60)")
  expect(code).toContain("r.state in ('done', 'failed', 'refused')")
  expect(code).toContain("'reason', 'RUN_ENDED: the workflow run ended '")
  expect(code).toContain('create or replace function security.uniscout_profile_close_ended_v1(p_provider uuid default null, p_apply boolean default false, p_ignore_age boolean default false)')
  expect(code).toContain('revoke all on function security.uniscout_profile_close_ended_v1(uuid, boolean, boolean) from public, anon, authenticated;')
})

test('the rolled-back test proves the verdict, the closure and the closure at a new run', () => {
  for (const k of ["'(1) the probe verdict still raises: %'", "'(2) closed % of % previewed'", "'(2) a profile of a run still open was closed'",
    "'(3) the older open profile was not closed when a new run started (stage error %)'", "raise exception 'CF-DBTEST-PASSED s2148"]) expect(DBT).toContain(k)
})

test('nothing dropped or deleted, no consumer API, Decision 260 lines', () => {
  const outside = code.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/\$f\$[\s\S]*?\$f\$/g, '').replace(/\$rb\$[\s\S]*?\$rb\$/g, '')
  expect(outside).not.toMatch(/^\s*(drop|delete|truncate|update)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
