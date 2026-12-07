// Guards: PA 7 Dec 2026 20:44 AER decision adapter (CF-247 s1778, COORD-20261207-407): decision A3 is configuration (the Platform Admin, or a registered, enabled native Layer 4 module with domain aer_decision proved from the call stack through gdam_l4_decision_admit_v1); the row rules are data (pipeline.aer_row_rules) with their switches and tuning as settings; a row is admitted only when it passes every rule that is on, failing rows are held as Approve except and never deleted; every row failing or an engine refusal leaves the item for a person
// CF-247 s1778. supabase/migrations/20261213231400_cf247_s1778_aer_decision_adapter.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213231400_cf247_s1778_aer_decision_adapter.sql', 'utf8')

test('A3 moves into configuration, proved from the call stack; the adapter decides through the governed adapter as the system account', () => {
  expect(M).toContain("if v_rank<6 and not security.aer_decision_adapter_caller_v1() then raise exception")
  expect(M).toContain("not like '55353f19%'")
  expect(M).toContain("'native-l4-aer-decision-adapter', 'l4', true, array['l4_decision', 'aer_decision'], 'security.aer_decision_adapter_v1(uuid)'")
  expect(M).toContain("if auth.uid() is distinct from security.system_actor_id() then return false; end if;")
  expect(M).toContain("r := security.gdam_l4_decision_admit_v1(v_item.id, v_action, v_reason, v_final, jsonb_build_object('rule', 'aer-decision-adapter', 'held_reasons', v_reasons));  -- one line")
  for (const f of ['security.aer_decision_adapter_caller_v1()', 'security.aer_decision_adapter_v1(uuid)', 'security.aer_decision_adapter_run_v1(int)'])
    expect(M).toContain(`revoke all on function ${f} from public, anon, authenticated, service_role;`)
})

test('seven rules as data, each switched and tuned by a setting; held rows are excluded, never deleted; decision lines; nothing dropped', () => {
  for (const k of ['numeric_value', 'quote_in_stored_text', 'not_english_rule', 'one_qualification', 'not_label', 'one_identity', 'plausible_value']) expect(M).toContain(`('${k}', `)
  for (const k of ['aer.adapter_rule_numeric_on', 'aer.adapter_rule_quote_on', 'aer.adapter_rule_english_on', 'aer.adapter_rule_one_qualification_on', 'aer.adapter_qualification_max_chars',
                   'aer.adapter_rule_label_on', 'aer.adapter_label_words', 'aer.adapter_rule_identity_on', 'aer.adapter_rule_plausible_on', 'aer.adapter_percentage_min',
                   'aer.adapter_scale_min_share', 'aer.adapter_gpa_max', 'aer.adapter_batch_items']) expect(M).toContain(`('pipeline', '${k}', `)
  expect(M).toContain("jsonb_build_object('mode', 'approve_except', 'exclude_row_ids'")
  expect(M).toContain("v_out := case when v_wait = 0 then 'left_no_waiting_rows' else 'left_every_row_held' end;")
  expect(M).toMatch(/^-- Replaces: security\.layer4_review_decide_impl/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M).toContain('comment on table pipeline.aer_row_rules is')
  expect(M).toContain('comment on table pipeline.aer_adapter_decisions is')
  const code = M.replace(/\$(pre|p|o|n|function)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})
