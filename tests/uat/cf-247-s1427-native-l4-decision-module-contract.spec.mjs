// Guards: CF-247 s1427 (PC-20261130-S2-RM-END-TO-END DW-03.N1): the native Layer 4 decision module (native-l4-decision) is registered in the s1398 module register, never runs through the API, decides only fields released in layer4.native_decision_fields (empty), acts as the system automation account for one call and restores the session, and goes only through the s1426 adapter
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261202052000_cf247_s1427_native_l4_decision_module.sql'), 'utf8')

test('the module is registered with its exact function, layer and domain', () => {
  expect(mig).toMatch(/insert into pipeline\.native_intake_modules \(module_key, layer, caller_proc, domains, enabled, owner_lane, reason, change_ref\)\s+values \('native-l4-decision', 'l4', 'security\.native_l4_decision_admit_v1\(uuid,text,text,jsonb,text\)', array\['l4_decision'\]/)
  expect(mig).toContain('revoke all on function security.native_l4_decision_admit_v1(uuid,text,text,jsonb,text) from public, anon, authenticated, service_role')
})

test('never the API, a rule and reason, released fields only, nothing released here', () => {
  expect(mig).toContain('NATIVE_REFUSED: the native Layer 4 module never runs through the API')
  expect(mig).toContain("security.pipeline_list_v1('layer4.native_decision_fields', '[]'::jsonb)")
  expect(mig).toContain('HELD:FIELD_NOT_RELEASED')
  expect(mig).toMatch(/'pipeline', 'layer4\.native_decision_fields', 'Layer 4: fields the native decision module may decide',[\s\S]*?'list', '\[\]'::jsonb/)
  expect(mig).toMatch(/post-check: no field is released by this change/)
})

test('the system automation account for one call only, restored after; only through the governed adapter', () => {
  expect(mig).toContain("'17746202ae8014e5096d77803932a51b'")
  expect(mig).toContain('v_sys := security.system_actor_id();')
  expect(mig).toContain('NATIVE_REFUSED: another session actor is set')
  expect((mig.match(/perform set_config\('request\.jwt\.claim\.sub', coalesce\(v_prev, ''\), true\);/g) || []).length).toBe(2)
  expect(mig).toContain("r := security.gdam_l4_decision_admit_v1(p_review_item_id, p_action, v_reason, p_final_value, jsonb_build_object('rule', p_rule));  -- one line")
  expect(mig).not.toMatch(/insert into pipeline\.layer4_decisions|layer4_review_decide_impl\(/)
  expect(mig).not.toMatch(/cron\.schedule|create table|grant execute/i)
  expect(mig).toMatch(/post-check: a Layer 4 decision was written/)
})
