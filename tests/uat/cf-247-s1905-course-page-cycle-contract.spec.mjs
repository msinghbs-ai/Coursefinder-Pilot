// Guards: the course page cycle (Platform Admin approval by name 11 Dec 2026 22:56, and 22:37 "not dependent of any prompt clicking overnight"): the engine re-points links (stored pages proven by CRICOS, else site-map candidates captured fresh), runs UniScout for universities without a proven view, captures linked pages with no Firecrawl capture inside the cadence and reads every capture with fields_v1, on the existing rollup scheduler, within the existing limits, with no university value
// CF-247 s1905. supabase/migrations/20261215150000_cf247_s1905_course_page_cycle.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215150000_cf247_s1905_course_page_cycle.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const tick = () => { const s = sql(); const i = s.indexOf('create or replace function security.course_page_cycle_tick_v1('); return s.slice(i, s.indexOf('\n$$;', i)) }

test('approval quoted, housekeeping lines, nothing dropped, no address, no cron job, no consumer object, no D74 function', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 22:56 AEDT')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s+pipeline)\b/i)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).not.toMatch(/cron\.schedule|website_v2_|website_edge_|zoho_edge_|website_api_v2_/)
  expect(s).not.toMatch(/function security\.d74_/)
  for (const t of ['pipeline.course_page_cycle_state', 'pipeline.course_page_cycle_runs']) expect(s).toContain(`comment on table ${t} is '`)
})

test('it runs on the existing rollup scheduler, is catalogued, and every size and time is an existing setting or a new one', () => {
  const s = sql()
  expect(s).toContain("insert into pipeline.rollup_targets (target_code")
  expect(s).toContain("'course-page-cycle', null, 'select security.course_page_cycle_tick_v1()'")
  expect(s).toContain("insert into pipeline.automation_catalogue (jobname")
  const t = tick()
  for (const k of ['gap.run_seconds', 'fetch.batch_per_tick', 'gap.reads_per_run', 'workflow.university.cadence_days', 'fetch.daily_firecrawl_credits_max',
    'course_cycle.refind_after_capture_minutes', 'course_cycle.enabled']) expect(t).toContain(`'${k}'`)
  expect(s).toContain("'course_cycle.enabled', 'Course page cycle: on'")
})

test('the four steps: re-point (refind, else site-map candidates), UniScout, capture through the declared view under the credit gate, read with fields_v1', () => {
  const t = tick()
  expect(t).toContain("security.course_page_refind_v1(c.course_id, v_reason, true, 'course-page-cycle')")
  expect(t).toContain("v_res->>'outcome' = 'no_proven_page'")
  expect(t).toContain('security.ondemand_site_map_v2(')
  expect(t).toContain('security.course_code_in_url_v1(u, v_pats)')
  expect(t).toContain('security.page_text_ensure_v1(')
  expect(t).toContain('security.university_run_start_v1(')
  expect(t).toContain('v_gate_open := v_credits < v_cap')
  expect(t).toContain('security.declared_view_url_v1(c.provider_id, v_url, v_year)')
  expect(t).toContain("'course_cycle', 'firecrawl', null,")
  expect(t).toContain("public.svc_ondemand_submit_v1(s.provider_id, 'fields_v1', v_ids")
  expect(t).toContain("capture_outcome = 'captured_elsewhere'")
  expect(t).toContain("capture_outcome = 'no_buildable_view'")
})
