// Guards: CF-247 s2217 Engine-ValidatorBatchBound, the statement limit (COORD-S1 release 306 §2, P0; a fix inside Engine-ValidatorBatchBound, s1951, and PR-A A12): a validator firing reads the statement limit it really has and starts a run only when its predicted end stays inside that limit less a fixed margin; a run that still reaches the limit is undone alone, the runs before it keep their outcomes and the firing ends cleanly (stopped_for statement_limit); the validator's qualified set and the D74 build key do not move. No setting value in code beyond the marked margin (G2).
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2217_validator_statement_limit.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228150_cf247_s2217_validator_statement_limit.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2217_validator_statement_limit.sql', 'utf8')
const prev = fs.readFileSync('supabase/migrations/20261217050000_cf247_s1951_engine_validator_batch_bound.sql', 'utf8')
const tickOf = (s) => { const i = s.indexOf('create or replace function security.pilot_write_validator_tick_v1('); expect(i).toBeGreaterThan(-1); return s.slice(i, s.indexOf('$function$', s.indexOf('as $function$', i) + 13)) }
const tick = tickOf(sql)

test('housekeeping header, md5 pre-check of the s1951 body, post checks on the qualified set and build key; nothing dropped or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: security\.pilot_write_validator_tick_v1 \(prosrc md5 d1c9834e85f9b8c729a52900abc52289, s1951\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$guard\$[\s\S]*d1c9834e85f9b8c729a52900abc52289[\s\S]*pilot_write_validator_md5_v1[\s\S]*d74_build_key_v1[\s\S]*end \$guard\$/)
  expect(body).toMatch(/do \$post\$[\s\S]*the validator qualified set moved[\s\S]*the D74 build key moved[\s\S]*end \$post\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column|constraint)\b|\btruncate\b|create\s+temp|insert\s+into|update\s+pipeline\./i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  // only the tick is replaced: nothing in the validator's qualified set
  expect(body).not.toMatch(/function security\.(pilot_write_validate_v1|pilot_write_validate_batch_v1|pilot_write_validator_run_v1|pilot_write_receipt_target_v1|fee_plausibility_row_v1|pilot_write_recover_v1)\(/)
})

test('release 306 §2: the firing ends at its budget and never later than the statement limit it really has less a marked margin', () => {
  expect(tick).toContain("v_margin constant numeric := 30;  -- fixed: ")
  expect(tick).toContain("current_setting('statement_timeout')")
  expect(tick).toContain('v_end := case when coalesce(v_stmt, 0) > 0 then least(v_budget, v_stmt - v_margin) else v_budget end;')
  expect(tick).toContain('v_left := v_end - extract(epoch from (clock_timestamp() - v_t0));')
  expect(tick).not.toContain('v_left := v_budget - extract(')
  expect(tick).toContain("if i > 1 and (v_lim < 1 or v_lim * coalesce(v_rate, 0) >= v_left) then v_stop := 'predicted_overrun'; exit; end if;")
})

test('release 306 §2: a run that reaches the limit is undone alone and the firing ends cleanly with what it saved', () => {
  const call = tick.indexOf('r := security.pilot_write_validator_run_v1(p_kind, v_lim);')
  const trap = tick.indexOf('exception when query_canceled then')
  expect(call).toBeGreaterThan(-1)
  expect(trap).toBeGreaterThan(call)
  expect(tick.slice(tick.lastIndexOf('begin', call), call)).toMatch(/begin\s*$/)
  expect(tick).toContain("r := jsonb_build_object('ok', false, 'code', 'STATEMENT_LIMIT', 'state', 'rolled_back');")
  expect(tick).toContain("if v_cancelled then v_stop := 'statement_limit'; exit; end if;")
  expect(tick).not.toMatch(/when others/)
  expect(tick).toContain("'statement_limit_s', v_stmt, 'margin_s', v_margin, 'end_s', round(v_end, 2)")
})

test('everything else in the tick is s1951\'s', () => {
  const count = (ls) => ls.reduce((m, l) => m.set(l, (m.get(l) || 0) + 1), new Map())
  const a = count(tickOf(prev).split('\n')), b = count(tick.split('\n'))
  const removed = [...a].filter(([l, n]) => (b.get(l) || 0) < n).map(([l]) => l.trim())
  expect(removed).toEqual(["v_left := v_budget - extract(epoch from (clock_timestamp() - v_t0));", "r := security.pilot_write_validator_run_v1(p_kind, v_lim);",
    "'longest_run_ms', round(v_longest * 1000), 'seconds_per_receipt', round(v_rate, 3));"])
})

test('rolled-back database test: a later run slower than the first, and a run that reaches the limit', () => {
  for (const k of ['s2217 (A)', 's2217 (B)', 's2217 (C)', 'CF-DBTEST-PASSED s2217', "set local statement_timeout = '36s';"]) expect(dbt).toContain(k)
  expect(dbt).toContain("set_config('s2217.rate_later', '0.3', true)")
  expect(dbt).toContain("b->>'stopped_for' is distinct from 'statement_limit'")
  expect(dbt).not.toMatch(/create\s+temp/i)
})
