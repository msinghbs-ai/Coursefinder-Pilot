// Guards: COORD-S1 release 139 (22 Dec 2026 17:45; Engine-D74Checks): a READY fee or intake key counts as taken only when its cycle's writer
// returned an outcome row for the course (written, unchanged or a named refusal); reports without outcome lists, the one retry and a served scope
// keep the s2155 test, so the stranded keys are re-routed once by mdg_stranded_reroute_v1 and no re-read loop starts.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217201000_cf247_s2162_ready_taken_needs_writer_outcome.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2162_ready_taken_writer_outcome.sql', 'utf8')

test('replaced only from the read definition; every s2155 condition is kept', () => {
  expect(code).toContain("where oid = 'security.mdg_ready_taken_v1(bigint)'::regprocedure)")
  expect(code).toContain("is distinct from '5bb7e177932067233617e69dd989aa2b' then")
  expect(code).toContain("join pipeline.mdg_burst_cohort k on k.burst_id = (y.bursts -> o.domain ->> 'burst_id')::uuid")
  expect(code).toContain('security.ondemand_write_scope_allows_v1(w.ws, o.domain)')
  expect(code).toContain('coalesce(o.entity_id = any (security.ondemand_write_scope_courses_v1(w.ws, o.domain)), true)')
  expect(code).toContain("where oc ->> 'course_id' = o.entity_id::text and oc ->> 'key' like 'failed:%')")
})

test('taken needs an outcome row for the course, with three bounded exceptions', () => {
  const noTrail = code.replace(/--[^\n]*$/gm, '')
  expect(noTrail).toContain("and ((y.report -> o.domain) @> jsonb_build_array(jsonb_build_object('outcomes', jsonb_build_array(jsonb_build_object('course_id', o.entity_id::text))))")
  expect(noTrail).toMatch(/or not exists \(select 1 from jsonb_array_elements\([^\n]+\) j\s+where jsonb_typeof\(j -> 'outcomes'\) = 'array'\)\s+or o\.reason = 'baseline_not_written'\s+or security\.mdg_key_served_v1\(o\.entity_type, o\.entity_id, o\.domain, o\.scope_key\)\)\)\)\)/)
})

test('served: the same scope test as the stranded pass', () => {
  expect(code).toContain('create or replace function security.mdg_key_served_v1(p_entity_type text, p_entity_id uuid, p_domain text, p_scope_key text)')
  expect(code).toContain("and (e.scope_payload ->> 'fee_year' is null or f.fee_year = (e.scope_payload ->> 'fee_year')::int)")
  expect(code).toContain("security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int)")
})

test('no catalogue value, nothing dropped or deleted, no consumer API, no temporary table, Decision 260 lines', () => {
  expect(code).not.toMatch(/flinders|adelaide|melbourne\.edu|rmit|https?:\/\//i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(code).not.toMatch(/temporary table|create temp /i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the rolled-back test proves equality with the rule, the changed keys, the negative controls and the once-only pass', () => {
  for (const k of ["'(1) % keys differ from the s2155 test plus the s2162 rule: %'", "'(1) % keys not taken under s2155 are taken now: %'",
    "'(2) no key the s2155 test counted as taken is untaken now: %'", "'(3) a negative control changed: %'",
    "'(4) the dry count finds no stranded key: % (%)'", "'(4) the stranded key was not re-routed READY baseline_not_written: % % (%)'",
    "raise exception 'CF-DBTEST-PASSED s2162"]) expect(DBT).toContain(k)
  expect(DBT.replace(/^\s*--.*$/gm, '')).not.toMatch(/temporary table|create temp /i)
})
