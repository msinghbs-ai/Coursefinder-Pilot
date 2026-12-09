// Guards: CF-247 RULE 0.1 approval "v7.2 close: reader gaps and self-recovery" (Platform Admin, by name, in writing, 10 Dec 2026 07:52 AEDT), item 2: a D74 reason whose gap_reason_actions row names view_action recapture_declared_view (INTERNATIONAL_VIEW_UNPROVED, DOMESTIC_VIEW_SELECTED) re-captures the course page through the university's declared view (query, data_path, intl_url, declared steps) with security.ondemand_page_capture_v3, capped per provider (G2 settings), then queues page_text_v1 and fields_v1 for the stored page; the gap decider returns the action and the gap controller executes it.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261214110500_cf247_v72close_declared_view_recapture.sql', 'utf8')

test('the action is a column beside action (the deploy refuses a dropped constraint); COORD sets the rows', () => {
  expect(M).toContain("alter table pipeline.gap_reason_actions add column if not exists view_action text")
  expect(M).toContain("check (view_action is null or view_action in ('recapture_declared_view'))")
  expect(M.split('\n').filter((l) => !l.trim().startsWith('--')).join('\n')).not.toMatch(/drop constraint/i)
  expect(M).toContain("if exists (select 1 from pipeline.gap_reason_actions g where g.view_action is not null) then")
  expect(M).not.toMatch(/update pipeline\.gap_reason_actions/i)
})

test('the decider chooses the re-capture only when a view can be built and none is recent, with its own fingerprint; the controller runs it', () => {
  expect(M).toContain("    if v_map.view_action = 'recapture_declared_view' and security.declared_view_capture_due_v1(v_provider, v_link.url, p_year) then")
  expect(M).toContain("       || case when v_action = 'recapture_declared_view' then '|declared_view' else '' end),")
  expect(M).toContain("    elsif d->>'action' = 'recapture_declared_view' then")
  expect(M).toContain("      v_exec := security.declared_view_capture_v1(p.provider_id, p.course_id, d->>'link_url', v_year, 'gap-controller');")
  expect(M).toContain(`      if v_exec->>'skipped' = 'daily_cap' then d := jsonb_set(d, '{fingerprint}', '"capped"'); end if;`)
  for (const [sig, md] of [['security.gap_decide_v1(uuid,text,integer,jsonb)', '994ed3ff937958731ab12556efe23bb6'], ['security.gap_controller_tick_v1()', 'fc81543ccdd9620d1a8064dda13c7ebd'],
    ['public.svc_ondemand_crawl_page_v1(text,text,text,text)', '4a19dd0ae05f62f15d7c3feb557827df']]) expect(M).toContain(`('${sig}', '${md}')`)
})

test('the view address is built from the mapping, on the provider\'s own host; caps and route are settings; the reads follow the stored copy', () => {
  expect(M).toContain("if v.pv->>'type' = 'query' and nullif(btrim(ltrim(btrim(coalesce(v.pv->>'query', '')), '?')), '') is not null then")
  expect(M).toContain("elsif v.pv->>'type' = 'data_path' and position('{any}' in coalesce(v.pv->>'template', '')) = 0 and p_year is not null then")
  expect(M).toContain("elsif v.pv->>'type' = 'intl_url' and nullif(btrim(coalesce(v.pv->>'suffix', '')), '') is not null and btrim(v.pv->>'suffix') !~ '^#' then")
  expect(M).toContain("if security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return null; end if;")
  for (const k of ['gap.recapture_view_daily_per_provider', 'gap.recapture_view_retry_hours', 'gap.recapture_view_read']) expect(M).toContain(`('pipeline', '${k}', `)
  expect(M).toContain(">= security.pipeline_num_v1('gap.recapture_view_daily_per_provider', 20) then")
  expect(M).toContain("make_interval(hours => security.pipeline_num_v1('gap.recapture_view_retry_hours', 168)::int)")
  expect(M).toContain("'declared_view', v_read, null, v->'actions');")
  expect(M).toContain("    if r.requested_via = 'declared_view' and v_ev is not null then")
  expect(M).toContain("from unnest(array['page_text_v1', 'fields_v1']) x(route);")
  const code = M.split('\n').filter((l) => !l.trim().startsWith('--')).join('\n')
  expect(code).not.toMatch(/https?:\/\/[a-z]/i)
})
