// Guards: CF-247 s1426 (PC-20261130-NATIVE-GDAM DW-03.N1): the native GDAM Layer 4 decision adapter requires route and module provenance, refuses approval over a manual lock or a newer pending item, never re-decides a decided item, calls the unchanged Layer 4 writer, records the provenance and is not an API entrypoint
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261202021000_cf247_s1426_gdam_l4_decision_adapter.sql'), 'utf8')

test('provenance is required and recorded with the decision', () => {
  expect(mig).toContain('HELD:NO_PROVENANCE')
  expect(mig).toMatch(/insert into pipeline\.admin_control_events \(area, action, target, detail, actor\)\s+values \('gdam', 'l4_decision', 'pipeline\.layer4_decisions'/)
  expect(mig).toContain("'route', v_route, 'module', v_module")
  expect(mig).toMatch(/auth\.uid\(\)\);/)
})

test('locks, newer items and decided items are protected; the Layer 4 writer is called unchanged', () => {
  for (const h of ['HELD:DECIDED_FINAL', 'HELD:MANUAL_LOCK', 'HELD:NEWER_ITEM']) expect(mig).toContain(h)
  expect(mig).toContain("when 'official_course_url' then 'official_url'")
  expect(mig).toContain('r := security.layer4_review_decide_impl(p_review_item_id, p_action, p_reason, p_final_value);')
  expect(mig).toMatch(/post-check: the Layer 4 writer changed/)
  expect(mig).not.toMatch(/delete from pipeline\.manual_locks|manual_lock_set|insert into pipeline\.manual_locks/i)
})

test('not an API entrypoint, no new table or job', () => {
  expect(mig).toContain('revoke all on function security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb) from public, anon, authenticated, service_role')
  expect(mig).not.toMatch(/cron\.schedule|create table|alter table|grant execute/i)
})
