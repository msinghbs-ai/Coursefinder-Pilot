// Guards: CF-247 s1426 (PC-20261130-NATIVE-GDAM / S2-RM-END-TO-END DW-03.N1): the native GDAM Layer 4 decision adapter accepts only an enabled native l4 module proved from the server call stack (never the API), refuses approval over a manual lock or a newer pending item, never re-decides a decided item, calls the unchanged Layer 4 writer, records module and provenance and is not an API entrypoint
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261202051000_cf247_s1426_gdam_l4_decision_adapter.sql'), 'utf8')

test('identity: never the API; the caller is an enabled native l4 module read from the call stack and the module register', () => {
  expect(mig).toContain("to_regclass('pipeline.native_intake_modules') is null")
  expect(mig).toMatch(/current_setting\('request\.jwt\.claims', true\)/)
  expect(mig).toContain('get diagnostics v_ctx = pg_context;')
  expect(mig).toContain("v_caller := security.native_caller_frame_v1(v_ctx, 'security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb)'::regprocedure);")
  expect(mig).toContain("if l[v_i] ~ '^(PL/pgSQL assignment|SQL statement|PL/pgSQL expression|SQL expression) \"' and l[v_i] !~ '\"$' then v_inq := true; end if;")
  expect(mig).toContain("if v_line is null or v_line not like 'PL/pgSQL function %' then return null; end if;")
  expect(mig).toContain('revoke all on function security.native_caller_frame_v1(text, regprocedure) from public, anon, authenticated, service_role')
  expect(mig).toMatch(/x\.layer = 'l4' and x\.enabled and 'l4_decision' = any \(x\.domains\) and x\.caller_proc = v_caller/)
  expect(mig).toMatch(/must be a SECURITY DEFINER function in schema security that no client role may execute/)
})

test('provenance comes from the register and is recorded with the decision', () => {
  expect(mig).toMatch(/insert into pipeline\.admin_control_events \(area, action, target, detail, actor\)\s+values \('gdam', 'l4_decision', 'pipeline\.layer4_decisions'/)
  expect(mig).toContain("'route', 'native', 'module', m.module_key, 'caller', m.caller_proc")
})

test('locks, newer items and decided items are protected; the Layer 4 writer is called unchanged', () => {
  for (const h of ['HELD:DECIDED_FINAL', 'HELD:MANUAL_LOCK', 'HELD:NEWER_ITEM']) expect(mig).toContain(h)
  expect(mig).toContain("'55353f1903c97b268255c8c1e4f5ca6f'")
  expect(mig).toContain('r := security.layer4_review_decide_impl(p_review_item_id, p_action, p_reason, p_final_value);')
  expect(mig).toMatch(/post-check: the Layer 4 writer changed/)
  expect(mig).not.toMatch(/delete from pipeline\.manual_locks|manual_lock_set|insert into pipeline\.manual_locks/i)
})

test('not an API entrypoint, no new table or job', () => {
  expect(mig).toContain('revoke all on function security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb) from public, anon, authenticated, service_role')
  expect(mig).not.toMatch(/cron\.schedule|create table|alter table|grant execute/i)
})
