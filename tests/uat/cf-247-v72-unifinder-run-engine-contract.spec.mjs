// Guards: v7.2 UniFinder run engine, Platform Admin approval 11 Dec 2026 11:19 ("Approve: UniFinder run engine PR"), built on the v7.2 writers (approval 07:15 and 10:46): the run's fetch stage captures course pages through the university's declared view (E19), paces captures in flight per university, retries a transient fault once later, keeps every refusal reason, and the admitted qualification baseline sees a run's captures through its fetch plans
// CF-247 v7.2 UniFinder run engine. supabase/migrations/20261215050000_cf247_v72_unifinder_run_engine.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215050000_cf247_v72_unifinder_run_engine.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')

test('approval, housekeeping lines, md5 guards and no catalogue value', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME: Platform Admin, 11 Dec 2026 about 11:19 AEDT (RULE 0.1), relayed by COORD-S1 11:20: "Approve: UniFinder run engine PR"')
  expect(s).toMatch(/^-- Replaces: security\.workflow_stage_v1 \(md5 dbbbe41bafe5f61247dabf9259dc25c9/m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).toContain("('security.workflow_stage_v1(uuid,text,jsonb)', 'dbbbe41bafe5f61247dabf9259dc25c9')")
  expect(s).toContain("('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)', 'b1b47fb742386361eb0d9c1dd686cce7')")
  expect(s).not.toMatch(/https?:\/\/[a-z0-9]/i)
  expect(s).not.toMatch(/\b[0-9]{6}[A-Z]\b/)
  expect(s).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(s).not.toMatch(/cron\.(schedule|unschedule)\(|update cron\.job/i)
})

test('E19: a course page is captured through the declared view; pacing and the transient retry are settings', () => {
  const s = sql()
  expect(s).toContain("v_view := case when q.kind = 'course' then security.declared_view_url_v1(r.provider_id, q.url, security.d74_reporting_year_v1()) end;")
  expect(s).toContain("v_res := security.ondemand_page_capture_v3(r.provider_id, v_view->>'url',")
  expect(s).toContain("security.pipeline_num_v1('fetch.max_in_flight_per_university', 15)::int - v_flight")
  expect(s).toContain("security.pipeline_num_v1('fetch.transient_retry_minutes', 20)::int")
  for (const k of ['fetch.max_in_flight_per_university', 'fetch.transient_retry_minutes']) expect(s).toContain(`('pipeline', '${k}', `)
})

test('every refusal keeps its reason: the plan, the marker check and the capture worker', () => {
  const s = sql()
  expect(s).toContain("fetch_refusal = left('RETRY: ' || coalesce(q.refused, 'NOT_RECORDED'), 300)")
  expect(s).toContain("fetch_refusal = left(coalesce(q.refused, 'NOT_RECORDED'), 300)")
  expect(s).toContain("set fetch_refusal = 'INTL_MARKER_MISSING'")
  const w = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
  expect(w).toContain('const { data: rec, error: recError } = await c.rpc("svc_ondemand_crawl_page_v1"')
  expect(w).toContain('`NOT_RECORDED: ${String(recError.code || "")} ${String(recError.message || "")}`')
})

test('qualification: the admitted baseline binds a run capture through its fetch plan', () => {
  const s = sql()
  expect(s).toContain('pipeline.university_fetch_plans fp')
  expect(s).toContain('(f.evidence_id = res.evidence_id or k.via_plan)')
})
