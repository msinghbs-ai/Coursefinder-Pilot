// Guards: Build UniScout into the platform, runs read their fresh pages (Platform Admin approval by name, 11 Dec 2026 18:40 AEDT, RULE 0.1: lapse E25; the university.standard read stage presents the run's own fresh course captures to fields_v1 as soon as their page text is in, never a capture without the declared view's marker)
// CF-247 s1900. supabase/migrations/20261215100000_cf247_s1900_runs_read_fresh_pages.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215100000_cf247_s1900_runs_read_fresh_pages.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')

test('the live stage body is md5-guarded and edited in place once per edit, with the approval quoted', () => {
  const s = sql()
  expect(s).toContain("jsonb_build_object('fn', 'security.workflow_stage_v1(uuid,text,jsonb)', 'md5', '291e9e3557e7a2982b35d5e41e6eadcc'")
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 18:40 AEDT')
  expect(s).toContain('"Build UniScout into the platform"')
  expect(s).toContain('is not found exactly once (% time(s))')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)                                            // RULE 0.5
  expect(s).not.toMatch(/cron\.|website_v2_|zoho_edge_/i)                          // G1, G3
})

test('the read stage presents this run\'s fresh course captures, with a course on the plan and no missing marker, through the governed submit', () => {
  const s = sql()
  expect(s).toContain("where f.provider_id = r.provider_id and f.kind = 'course' and f.course_id is not null and f.evidence_id is not null")
  expect(s).toContain("and f.state = 'fetched' and f.last_fetched_at >= r.started_at and f.fetch_refusal is distinct from 'INTL_MARKER_MISSING');")
  expect(s).toContain("public.svc_ondemand_submit_v1(r.provider_id, 'fields_v1', v_ids, null, jsonb_build_object('by_provider', jsonb_build_object(r.provider_id::text, v_map)),")
  expect(s).toContain("security.d74_reporting_year_v1(), 'workflow run ' || p_run || ' read: fields_v1 of fresh captures (CF-247 s1900, E25)', r.build, null);")
  // after the page text and the marker check, before the bound-page cycle; once per run; a refusal never stops the stage
  const body = s.slice(s.indexOf('CF-247 s1900 (E25): the run'))
  expect(body.indexOf("svc_ondemand_submit_v1")).toBeLessThan(body.indexOf("a := security.mdg_cycle_module_plan_v1("))
  expect(s).toContain("j.reason like 'workflow run ' || p_run || ' read: fields_v1 of fresh captures%'")
  expect(s).toContain("v_fresh := jsonb_build_object('pages', cardinality(v_ids), 'refused', left(sqlerrm, 200));")
  expect(s).toContain("'detail', a || jsonb_build_object('fresh_fields', v_fresh));")
})
