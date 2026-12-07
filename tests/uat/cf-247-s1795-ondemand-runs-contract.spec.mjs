// Guards: CF-247 s1795 (admin docs/platform/2026-12-07-ondemand-flow.md section 6, COORD-20261207-382 and -383; defects 14 and 15): Run now previews (records nothing) then, on one Platform Admin confirm, records the request, opens the on-demand window and starts or joins one university run with the override flag and the chosen steps; the controller advances it first, raises its fetch batch and reports instead of holding it at the daily page-capture limit, skips the stages not chosen, writes the result and closes the window; the cadence counts only university.standard runs; a stage with no progress past workflow.stage_stuck_minutes closes its run with a stall gap
// CF-247 s1795. supabase/migrations/20261213210200_cf247_s1795_ondemand_runs.sql; admin/src/components/RunNow.jsx
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213210200_cf247_s1795_ondemand_runs.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const runNow = fs.readFileSync('admin/src/components/RunNow.jsx', 'utf8')
const freshness = fs.readFileSync('admin/src/screens/Freshness.jsx', 'utf8')
const autonomy = fs.readFileSync('admin/src/screens/Autonomy.jsx', 'utf8')
const jobs = fs.readFileSync('admin/src/screens/Jobs.jsx', 'utf8')

test('6.1 the request record: comment, RLS closed to the app, catalogue row (G1)', () => {
  expect(body).toContain('create table pipeline.ondemand_requests (')
  for (const c of ['requested_by uuid', 'scope jsonb not null', 'steps text[] not null', 'preview jsonb not null', 'overrides jsonb', 'accepted_at timestamptz',
    'run_ids uuid[]', 'window_id uuid references pipeline.on_demand_requests(id)', 'result jsonb', 'closed_at timestamptz']) expect(body).toContain(c)
  expect(body).toMatch(/comment on table pipeline\.ondemand_requests is 'CF-247 s1795/)
  expect(body).toContain('alter table pipeline.ondemand_requests enable row level security;')
  expect(body).toContain('revoke all on table pipeline.ondemand_requests from anon, authenticated;')
  expect(body).toContain("values ('ondemand-runs', 'Platform upkeep', 27, 'On-demand runs',")
  expect(body).not.toMatch(/cron\.schedule|rollup_targets/)
})

test('6.2 preview records nothing; run is the Platform Admin, records, opens the window, starts or joins', () => {
  const fn = body.slice(body.indexOf('create or replace function public.admin_ondemand_run_v1'), body.indexOf('-- 10. The result'))
  expect(fn).toContain("if auth.uid() is null or v_rank < 4 then -- fixed: Pipeline Operator and above see the preview")
  const preview = fn.indexOf("if p_mode = 'preview' then return")
  expect(preview).toBeGreaterThan(0)
  expect(fn.indexOf('insert into pipeline.ondemand_requests')).toBeGreaterThan(preview)
  expect(fn).toContain("if v_rank < 6 then raise exception 'Signed Platform Admin required to run' using errcode = '42501'; end if;")
  expect(fn).toContain("v_win := security.on_demand_open_v1('admin_screen', v_reason, v_providers, v_preview->'totals', auth.uid(), array['firecrawl', 'openrouter']);")
  expect(fn).toContain('a := security.university_run_start_v1(p, v_reason);')
  expect(fn).toContain("update pipeline.university_runs set trigger = 'on_demand' where id = v_run;")
  expect(fn).toContain('perform security.workflow_attach_v1(v_run, v_tpl, v_reason);')
  expect(fn).toContain("v_joined := v_joined || v_open.id;")
  expect(fn).toContain("insert into pipeline.admin_control_events (area, action, target, detail, actor)")
  expect(body).toContain("'will_not_do', jsonb_build_array(")
  expect(body).toContain("raise exception 'INVALID_INPUT: the scope names more universities than ondemand.max_universities'")
  expect(body).toContain("raise exception 'INVALID_INPUT: admit, validate and publish follow read; add read'")
})

test('6.3 the controller honours the flag: first in the queue, raised fetch batch, reported not held, step subsets', () => {
  expect(body).toContain("order by (u.stage_state #> '{ondemand,override}' = 'true'::jsonb) desc nulls last, u.next_at, u.id loop")
  expect(body).toContain("and r.stage_state #> '{ondemand,override}' is distinct from 'true'::jsonb then$n$")
  expect(body).toContain("security.pipeline_num_v1('ondemand.fetch_batch_per_tick', 50)")
  expect(body.match(/r\.stage_state #> '\{ondemand,steps\}' is null or coalesce\(w\.engine_kind, w\.stage_kind\) in/g)).toHaveLength(2)
  expect(M).toContain("not like 'bba3ac49%' then raise exception 's1795 pre-check: advance'")
  expect(M).toContain("not like 'a112f6d8%' then raise exception 's1795 pre-check: stage'")
})

test('6.4 the result is written when every run has ended, and the window closes', () => {
  const fn = body.slice(body.indexOf('create or replace function security.ondemand_settle_v1'), body.indexOf('-- 11. The read'))
  expect(fn).toContain("and not exists (select 1 from pipeline.university_runs u where u.id = any(r.run_ids || r.joined_run_ids) and u.state not in ('done', 'failed', 'refused'))")
  for (const k of ["'admitted'", "'held'", "'d74_by_reason'", "'notes'", "'closed'", "'cost'", "'container_minutes'", "'preview', q.preview->'totals'"]) expect(fn).toContain(k)
  expect(fn).toContain('v_win := security.on_demand_close_v1(q.window_id);')
  expect(fn).toContain("perform security.currency_validate_v1(p, 'on_demand');")
  expect(body).toContain('v_od := security.ondemand_settle_v1(null);')
})

test('6.6 defect 14: the cadence counts only university.standard runs; 6.7 defect 15: a stage with no progress closes as stuck', () => {
  expect(body).toContain('and not u.sandbox and u.template_key = v_tpl and u.started_at > now() - make_interval(days => ceil(v_days)::int))$n$')
  expect(M).toContain("not like '9d9eb1af%' then raise exception 's1795 pre-check: start tick'")
  expect(body).toContain("security.pipeline_num_v1('workflow.stage_stuck_minutes', 360)")
  expect(body).toContain("a := jsonb_build_object('status', 'held', 'reason', 'STAGE_STUCK: '")
  expect(body).toContain("('pipeline', 'workflow.stage_stuck_minutes', 'Workflow: a stage with no progress is stuck after',")
})

test('COORD-386: a read refused by a draining burst waits (never closes); bursts block only the universities they read', () => {
  expect(body).toContain("if sqlstate = '55000' and sqlerrm like 'HELD:%draining%' then")
  expect(body).toContain("return jsonb_build_object('status', 'wait', 'reason', 'read waits: ' || left(substr(sqlerrm, 6), 200));")
  expect(body).toContain("and coalesce(a->>'reason', '') not like 'read waits:%'")
  expect(body).toContain('alter table pipeline.mdg_bursts add column if not exists provider_ids uuid[];')
  expect(body).toContain("and (b.provider_ids is null or b.provider_ids && p_providers)) then$n$")
  expect(body).toContain('exception when unique_violation then')
  expect(M).toContain("not like '9d9a60ca%' then raise exception 's1795 pre-check: burst start'")
  // the one-burst index is dropped only by the Platform Admin's paste file, never by this migration
  expect(body).not.toMatch(/drop index/i)
})

test('G2: every operating value is a setting; only role ranks, the template name and time units stay in code, marked fixed', () => {
  for (const k of ['workflow.stage_stuck_minutes', 'ondemand.fetch_batch_per_tick', 'ondemand.max_universities', 'ondemand.firecrawl_credits_per_page',
    'ondemand.container_seconds_per_page', 'ondemand.ai_usd_per_page', 'ondemand.requests_listed']) {
    expect(body).toMatch(new RegExp(`\\('pipeline', '${k.replace(/\./g, '\\.')}', '[^']+',\\n  '[^\\n]+',\\n  'number', '[0-9.]+', [0-9.]+, [0-9.]+, '[^']+', \\d+, '[^']+', '[^']+', 's1795`))
  }
  for (const l of body.split('\n')) {
    if (/v_rank < [46]\b|< 4 then|86400|'university\.standard'; /.test(l)) expect(l, l).toContain('-- fixed:')
  }
})

test('the new Admin: Run now previews first, one Confirm for the Platform Admin, then watches the request (no reason box)', () => {
  expect(runNow).toContain("rpc('admin_ondemand_run_v1', { p_scope: scope, p_steps: nextSteps, p_mode: 'preview' })")
  expect(runNow).toContain("rpc('admin_ondemand_run_v1', { p_scope: scope, p_steps: steps, p_mode: 'run' })")
  expect(runNow).toContain("rpc('admin_ondemand_requests_v1', { p_request: request.request })")
  expect(runNow).toContain('export const ONDEMAND_RUN_RANK = 6     // fixed: role rule')
  expect(runNow).toContain('>Confirm and run</button>')
  expect(runNow).not.toContain('<textarea')
  expect(freshness).toContain("<RunNow key={`${selection.provider}-${selection.code || ''}`} access={access} providerId={selection.provider}")
  expect(autonomy).toContain('<RunNow access={access} providerId={university.provider_id} name={university.provider}/>')
  expect(jobs).toContain("useRpc('admin_ondemand_requests_v1', {})")
})

test('housekeeping: replaces and retires lines, nothing dropped or deleted, G3 untouched, release record', () => {
  expect(M).toMatch(/^-- Replaces: security\.workflow_start_tick_v1 \(9d9eb1af…/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M.replace(/\$(function|pre|start|advance|stage|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1/)
  expect(body).toContain("select 's1795', '20261213210200', jsonb_object_agg(f, md5(pg_get_functiondef(f::regprocedure)))")
})
