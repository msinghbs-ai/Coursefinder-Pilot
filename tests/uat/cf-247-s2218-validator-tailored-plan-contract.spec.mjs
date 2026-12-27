// Guards: CF-247 s2218 Engine-ValidatorBatchBound, the tailored plan (COORD-S1 release 307 §2 (a) and (c), release 308 §2; P0; a fix inside Engine-ValidatorBatchBound, s1951, and PR-A A12): the validator firing (security.pilot_write_validator_tick_v1) runs with plan_cache_mode = force_custom_plan, so the receipt query keeps a plan made for its own values in every round; nothing in the validator's qualified set changes, the tick's body is unchanged, and the D74 build key does not move.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2218_validator_tailored_plan.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228160_cf247_s2218_validator_tailored_plan.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2218_validator_tailored_plan.sql', 'utf8')

test('housekeeping header, pre-check of the s2217 body, post checks; nothing dropped or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: the settings of security\.pilot_write_validator_tick_v1 \(search_path only; body s2217, prosrc md5 9395ceb22302182486bb4ce86037458e, unchanged\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$guard\$[\s\S]*9395ceb22302182486bb4ce86037458e[\s\S]*pilot_write_validator_md5_v1[\s\S]*d74_build_key_v1[\s\S]*end \$guard\$/)
  expect(body).toMatch(/do \$post\$[\s\S]*plan_cache_mode=force_custom_plan[\s\S]*the tick body moved[\s\S]*the validator qualified set moved[\s\S]*the D74 build key moved[\s\S]*end \$post\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column|constraint)\b|\btruncate\b|create\s+temp|insert\s+into|update\s+pipeline\.|create\s+or\s+replace/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
})

test('release 307 §2 (a): the tick carries plan_cache_mode = force_custom_plan; nothing in the qualified set is touched', () => {
  expect(body).toContain('alter function security.pilot_write_validator_tick_v1(text) set plan_cache_mode = force_custom_plan;')
  expect(body.match(/alter function/gi)).toHaveLength(1)
  expect(body).not.toMatch(/(pilot_write_validate_v1|pilot_write_validate_batch_v1|pilot_write_receipt_target_v1|fee_plausibility_row_v1|pilot_write_recover_v1)\s*\(/)
})

test('release 307 §2 (c): the rolled-back test runs the receipt query eight times in one session after a generic plan is cached, and times the planning', () => {
  for (const k of ['(G)', '(A)', '(P)', '(C)', 'CF-DBTEST-PASSED s2218', "set_config('plan_cache_mode', 'force_generic_plan', true)"]) expect(dbt).toContain(k)
  expect(dbt).toContain("set value = to_jsonb(8) where toolset_key = 'pipeline' and key = 'validator_jobs.runs_per_tick'")
  expect(dbt).toContain('jsonb_array_length(a->\'runs\') < 6')
  expect(dbt).not.toMatch(/create\s+temp/i)
})
