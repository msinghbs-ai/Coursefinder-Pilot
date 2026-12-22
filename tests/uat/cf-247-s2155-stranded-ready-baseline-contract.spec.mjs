// Guards: COORD-S1 release 136 (P0, 22 Dec 2026 13:33; Engine-D74Checks): a READY fee or intake key that no writer took to an outcome (its
// cycle's write scope left the course out, the cycle was not admitted, or no cycle reached it) is not the source baseline, so the same content
// routes READY (baseline_not_written) until a writer takes it; one receipted pass re-routes the keys already stranded; no temporary table.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200500_cf247_s2155_stranded_ready_baseline.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2155_stranded_ready_baseline.sql', 'utf8')

test('taken: a cycle holding the check has the key in its cohort, and is running or admitted with a scope that includes the course', () => {
  expect(code).toContain('create or replace function security.mdg_ready_taken_v1(p_outcome bigint)')
  expect(code).toContain("join pipeline.mdg_burst_cohort k on k.burst_id = (y.bursts -> o.domain ->> 'burst_id')::uuid")
  expect(code).toContain('security.ondemand_write_scope_allows_v1(w.ws, o.domain)')
  expect(code).toContain('coalesce(o.entity_id = any (security.ondemand_write_scope_courses_v1(w.ws, o.domain)), true)')
  expect(code).toContain("where oc ->> 'course_id' = o.entity_id::text and oc ->> 'key' like 'failed:%'")
})

test('the baseline: replaced only from the read definition; an untaken READY is skipped and the same content routes READY', () => {
  expect(code).toContain("is distinct from '9e93cfaa4273013bef8f79be114e0155' then")
  expect(code).toContain("if v_ready is not null and not security.mdg_ready_taken_v1(v_ready) then")
  expect(code).toContain("and o.id < v_ready and o.outcome in ('changed', 'unchanged', 'recovered')")
  expect(code).toContain("v_routed := 'READY'; v_reason := 'baseline_not_written';")
  expect(code).toContain("if p_entity_type = 'course' and p_domain in ('fees', 'intakes') and v_sha is not null and v_sha = v_base then")
})

test('the pass: dry count first, settings for look-back and size, through the routing function, one receipt, no temporary table', () => {
  expect(code).toContain("security.pipeline_num_v1('mdg.stranded_lookback_days', 3)")
  expect(code).toContain("security.pipeline_num_v1('mdg.stranded_reroute_max_keys', 3000)")
  expect(code).toContain("return jsonb_build_object('apply', false, 'stranded', v_count")
  expect(code).toContain("v_res := security.mdg_source_outcome_v1(r.entity_type, r.entity_id, r.domain, r.scope_key, 'changed',")
  expect(code).toContain("'mdg_stranded_reroute'")
  expect(code).not.toMatch(/temporary table|create temp /i)
})

test('no catalogue value, nothing dropped or deleted, no consumer API, Decision 260 lines', () => {
  expect(code).not.toMatch(/adelaide|117265C|115957B|119283G|https?:\/\//i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the rolled-back test proves the untaken READY, the negative control, the pass and the repeat', () => {
  for (const k of ["'(1) the out-of-scope READY of 117265C counts as taken (outcome %)'", "'(2) the negative control did not stay UNCHANGED_EVIDENCE: %'",
    "'(3) the pass did not re-route the Adelaide keys: %'", "'(3) % of the three Adelaide keys are READY baseline_not_written'",
    "'(4) the same content of an untaken key did not stay READY: %'", "raise exception 'CF-DBTEST-PASSED s2155"]) expect(DBT).toContain(k)
})
