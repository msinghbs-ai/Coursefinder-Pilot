// Guards: CF-247 s1533 (Master Delta & Gap Controller, admin docs/platform/globaled-pim/MASTER-DELTA-GAP-CONTROLLER-DESIGN.md v1.1; Platform Admin
// 2 Dec 2026 14:00 AEDT "Both in one release"): the completeness ledger, capability certificates (no auto-enable), token buckets, fenced resource
// claims (STALE_CLAIM), the bounded reaper slice, security.work_queue_v1's bounded envelope and signed cursor, the manual-lock entity mutex, the
// intakes event capture, and the 55 s worker soft stop and rollup chunking (IQ-00609).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261211007000_cf247_s1533_master_delta_gap_controller.sql', 'utf8')
const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')

test('the ledger, its masks and its due indexes follow the design (no now() in a partial index)', () => {
  expect(SQL).toMatch(/create table if not exists pipeline\.entity_completeness/)
  expect(SQL).toContain("check (scope_key ~ '^sc1:[0-9a-f]{64}$')")
  expect(SQL).toContain('fresh_mask & ~verified_mask = 0')
  expect(SQL).toContain('ready_mask & (locked_mask | l4_pending_mask | source_blocked_mask | changes_unavailable_mask) = 0')
  for (const ix of ['entity_completeness_dirty_due_idx', 'entity_completeness_ready_due_idx', 'entity_completeness_freshness_due_idx']) expect(SQL).toContain(ix)
  const partials = SQL.match(/create index[^;]*where[^;]*;/gi) || []
  for (const p of partials) expect(p).not.toMatch(/now\(\)|clock_timestamp\(\)/)
})

test('a settle clears only the bits it evaluated at its own revision (C04), and freshness dirties a clean row (C03)', () => {
  expect(SQL).toMatch(/and e\.revision = p_revision;\s+-- C04/)
  expect(SQL).toContain('create or replace function security.mdg_freshness_due_v1')
  expect(SQL).toContain("v_ok := security.mdg_completeness_settle_v1")
})

test('capability is OFF unless a qualified certificate (and a scoped approval for FULL_ADMISSION) exists; nothing is switched on', () => {
  expect(SQL).toContain("check (mode = 'OFF' or (qualification_state = 'QUALIFIED' and qualification_ref is not null and adapter_version is not null")
  expect(SQL).toContain("and (mode <> 'FULL_ADMISSION' or approval_ref is not null))))")
  expect(SQL).toMatch(/x\.scope_key = p_scope_key for share;/)
  expect(SQL).toContain("if exists (select 1 from pipeline.country_lane_capability where mode <> 'OFF') then raise exception")
  expect(SQL).not.toMatch(/insert into pipeline\.country_lane_capability/)
})

test('claims are fenced: one active owner, generation only increases, stale holders get STALE_CLAIM, expiry keeps UNKNOWN_RUNNING (C06, C14, C15)', () => {
  expect(SQL).toContain("return jsonb_build_object('claimed', false, 'reason', 'held'")
  expect(SQL).toContain("'reason', 'unknown_running'")
  expect(SQL).toContain("return jsonb_build_object('ok', false, 'code', 'STALE_CLAIM')")
  expect(SQL).toContain("physical_state = case when c.physical_state = 'ACTIVE' then 'UNKNOWN_RUNNING' else c.physical_state end")
  expect(SQL).toMatch(/v_now := clock_timestamp\(\);\s+if r\.state = 'active' and r\.lease_until > v_now/)
})

test('the reaper slice is bounded (SKIP LOCKED, batch setting, no vendor call) and the bucket never refills backwards (C09, C13)', () => {
  const reap = SQL.slice(SQL.indexOf('create or replace function security.mdg_reap_slice_v1'), SQL.indexOf('create or replace function public.svc_mdg_reap_slice_v1'))
  expect(reap).toContain('for update skip locked')
  expect(reap).toContain("security.pipeline_num_v1('mdg.reaper_batch', 16)")
  expect(reap).not.toMatch(/net\.http|svc_pilot_submit/)
  expect(SQL).toContain('greatest(0, extract(epoch from v_now - r.last_refill_at))')
  expect(SQL).toContain("v_backlog + p_n > r.queue_high_water")
})

test('work_queue_v1 always returns its envelope, caps examined rows and signs a scope-bound cursor; it is not executable by the API roles', () => {
  for (const k of ["'items'", "'examined_count'", "'returned_count'", "'has_more'", "'next_cursor'", "'deferred_reason'", "'observed_at'"]) expect(SQL).toContain(k)
  expect(SQL).toContain("security.pipeline_num_v1('mdg.queue_examine_max', 500)")
  expect(SQL).toContain("raise exception 'INVALID_INPUT: cursor scope'")
  expect(SQL).toContain("raise exception 'INVALID_INPUT: cursor signature'")
  expect(SQL).toContain("extensions.hmac(convert_to(p_body::text, 'UTF8'), (select s.secret from private.mdg_cursor_secret s where s.id = 1), 'sha256')")
  expect(SQL).toMatch(/security\.work_queue_v1\(uuid, text, smallint, jsonb, integer\), security\.mdg_intakes_capture_trg_v1\(\) from public, anon, authenticated/)
})

test('lock changes and Controller writers serialise on one entity mutex; manual_lock_set keeps its upsert (C17)', () => {
  expect(SQL).toContain('create or replace trigger manual_locks_mdg_mutex before insert or update or delete on pipeline.manual_locks')
  expect(SQL).toMatch(/perform security\.mdg_entity_mutex_v1\(p_entity, p_id\);\s+-- s1533/)
  expect(SQL).toContain("md5(pg_get_functiondef('security.manual_lock_set(text,uuid,text,text)'::regprocedure)) <> '8ff47a1c3cd09b0f02f3b2d61113ed54'")
  expect(SQL).toContain("m.field in (p_field, 'all')")
})

test('worker soft stop (55,000 ms) on fee_ai, provider_description and enrich_ai, and the rollup tick chunking (IQ-00609)', () => {
  expect(IX).toContain('const SOFT_STOP_MS = Math.min(BUDGET_MS - 25000, wsNum("reading.worker_soft_stop_ms", 55000));')
  expect((IX.match(/const late = \(\) => Date\.now\(\) - t0 > SOFT_STOP_MS;/g) || []).length).toBe(2)
  expect(IX).toContain('if (Date.now() - t0 > SOFT_STOP_MS) { await rec({ p_error: "time budget" }); return }')
  const upd = SQL.split('update pipeline.platform_toolset_settings set value = ').slice(1)
  expect(upd.some(u => u.startsWith('to_jsonb(75)') && u.includes("key = 'rollup.tick_finish_by_seconds'"))).toBe(true)
  expect(upd.some(u => u.startsWith('to_jsonb(45)') && u.includes("key = 'rollup.tick_budget_seconds'"))).toBe(true)
})

test('housekeeping and safety lines', () => {
  expect(SQL).toMatch(/^-- Replaces: security\.manual_lock_set/m)
  expect(SQL).toMatch(/^-- Retires: nothing\./m)
  expect(SQL).toContain("raise exception 's1533_selftest_ok'")
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(SQL).not.toMatch(/cron\.schedule/)
})
