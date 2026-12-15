// Guards: Engine-CRICOSRetirementTimeout (Platform Admin by name, 15 Dec 2026 13:33 AEDT): register retirement approval recorded at once and applied in the background, all or nothing; the courses sync trigger compares by grouping, not a pair join; Platform Admin authorisation, audit, re-entry protection, before/after snapshots and idempotency kept; no global time-out raised; an older held plan is never approved.
// CF-247 s1960. supabase/migrations/20261217170100_cf247_s1960_cricos_retirement_async.sql and src/ui-v1/Layer1RegisterView.jsx. Behaviour is shown on the disposable local rebuild and the rolled-back live rehearsal (admin evidence s1960); this spec holds the reviewed shape.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261217170100_cf247_s1960_cricos_retirement_async.sql', 'utf8')
const V = fs.readFileSync('src/ui-v1/Layer1RegisterView.jsx', 'utf8')
const fnBody = (name) => { const i = M.indexOf(`create or replace function ${name}(`); expect(i, name).toBeGreaterThan(-1); const j = M.indexOf('$function$', i) + 10; return M.slice(j, M.indexOf('$function$', j)) }

test('guarded forward migration on the reviewed bodies; nothing dropped or deleted; no course retired by the migration', () => {
  expect(M).toMatch(/^-- Replaces: security\.admin_layer1_approve_departures_v1/m)
  expect(M).toMatch(/^-- Retires: /m)
  expect(M).toContain("if v is distinct from 'b60ee0763bfcb1e2263ae3176334d4db' then raise exception")
  expect(M).toContain("if v is distinct from '1ef1c4afec46d8f1d9c1954b379b7742' then raise exception")
  expect(M).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(M).not.toMatch(/delete\s+from/i)
  expect(M).not.toMatch(/update\s+catalogue\.courses/i)
  expect(M).toContain('comment on table pipeline.layer1_departure_approvals is')
})

test('approval: signed-in Platform Admin, reason, newest held plan only, one open approval per source, returns without retiring', () => {
  const a = fnBody('security.admin_layer1_approve_departures_v1')
  expect(a).toContain("if auth.uid() is null then raise exception 'authentication required'")
  expect(a).toContain("if coalesce(v_rank,0)<6 then raise exception 'platform_admin role required'")
  expect(a).toContain("if length(trim(coalesce(p_reason,'')))<5 then raise exception 'reason required'")
  expect(a).toContain("p.departures_status <> 'held'")
  expect(a).toContain('r.source_id=p.source_id and r.created_at>p.created_at')
  expect(a).toContain("a.status in ('approved','processing')")
  expect(a).toContain("'layer1_departures_approved'")
  expect(a).not.toContain('layer1_plan_finish_v1')
  expect(M).toContain("on pipeline.layer1_departure_approvals (source_id) where status in ('approved', 'processing')")
})

test('worker: claim then apply the unchanged finish all or nothing; failure recorded and the plan back to held', () => {
  const w = fnBody('security.layer1_departures_worker_v1')
  expect(w).toContain('for update skip locked')
  expect(w).toContain('v_res := security.layer1_plan_finish_v1(a.run_id, true, a.approved_by);')
  expect(w).toContain('exception when others or query_canceled then')
  expect(w).toContain("set departures_status='held' where run_id=a.run_id and departures_status in ('approved','processing')")
  expect(w).toContain("'layer1_departures_applied'")
  expect(w).toContain("'layer1_departures_failed'")
  expect(M).toContain('revoke all on function security.layer1_departures_worker_v1() from public, anon, authenticated;')
})

test('no global time-out: the job sets its own transaction-local limit from a setting; catalogued', () => {
  expect(M).not.toMatch(/alter\s+(role|database|system)/i)
  expect(M).toContain("security.pipeline_num_v1('layer1.departures_apply_timeout_ms', 600000)::bigint::text, true); select security.layer1_departures_worker_v1();")
  expect(M).toContain("('pipeline', 'layer1.departures_apply_timeout_ms',")
  expect(M).toContain("values ('layer1-departures-worker', 'Layer 1 register',")
})

test('Admin screen shows approved, processing, applied and failed, and refreshes while pending', () => {
  for (const s of ['approved', 'processing', 'failed', 'held', 'applied']) expect(V).toContain(`data-departures="${s}"`)
  expect(V).toContain("pending=['approved','processing'].includes(d?.status)")
  expect(V).toContain("supabase.rpc('layer1_approve_departures',{p_run_id:run.id,p_reason:reason.trim()})")
})

test('sync trigger: the catalogue.courses comparison groups old and new rows by id; other branches unchanged', () => {
  const t = fnBody('security.sync_priority_enqueue_v1')
  expect(M).toContain("if v is distinct from '1108a434712fb0fce113af89ccc5962a' then raise exception 's1960: security.sync_priority_enqueue_v1")
  expect(t).toContain("select n.id, md5((to_jsonb(n) - 'updated_at' - 'last_verified_at')::text) h from new_rows n")
  expect(t).toContain('having count(*) = 2 and min(u.h) <> max(u.h);')
  expect(t).not.toContain('from new_rows n join old_rows o on o.id = n.id')
  expect(t).toContain('from new_rows n join old_rows o on o.course_id = n.course_id')
  expect(t).toContain("raise warning 's1625 sync priority enqueue skipped (%): %', tg_table_name, sqlerrm;")
})

test('approved course set and newest plan re-checked before the apply; worker justification and cap recorded', () => {
  const a = fnBody('security.admin_layer1_approve_departures_v1')
  expect(a).toContain('v_ids := security.layer1_departure_targets_v1(p_run_id);')
  expect(a).toContain("cardinality(v_ids), md5(array_to_string(v_ids, ','))")
  const w = fnBody('security.layer1_departures_worker_v1')
  expect(w.indexOf("raise exception 'SUPERSEDED")).toBeLessThan(w.indexOf('security.layer1_plan_finish_v1('))
  expect(w.indexOf("raise exception 'TARGET_CHANGED")).toBeLessThan(w.indexOf('security.layer1_plan_finish_v1('))
  expect(M).toContain('active cron jobs 22 -> 23')
  expect(M).toContain('(cap 140)')
  expect(M).toContain('PASTE-S1960-CRICOS-RETIREMENT-ROLLBACK.sql')
})
