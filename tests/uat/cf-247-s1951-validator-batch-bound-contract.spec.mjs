// Guards: Engine-ValidatorBatchBound (Platform Admin named approval, 14 Dec 2026 12:11, PC-V73-20261214-05; PA-P0-ADMISSION-RECOVERY-01): every validator run is sized to the time its firing has left, so a firing commits bounded progress with no receipt skipped or validated twice, and the qualified validator is unchanged.
// CF-247 s1951. supabase/migrations/20261217050000_cf247_s1951_engine_validator_batch_bound.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261217050000_cf247_s1951_engine_validator_batch_bound.sql', 'utf8')
const tick = M.slice(M.indexOf('create or replace function security.pilot_write_validator_tick_v1'), M.indexOf('-- 3. checks'))

test('guarded replace of the A12 tick; the qualified validator and the D74 build key are checked unchanged', () => {
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validator_tick_v1 \(prosrc md5 0c9359e75fc4beee4a9680b0a9f76497/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M).toContain("if v is distinct from '0c9359e75fc4beee4a9680b0a9f76497' then raise exception")
  expect(M).toContain("raise exception 's1951: the validator qualified set moved'")
  expect(M).toContain("raise exception 's1951: the D74 build key moved'")
  // only the tick is replaced: the qualified functions and the run are not
  expect((M.match(/create or replace function/g) || []).length).toBe(1)
  expect(M).not.toMatch(/function security\.(pilot_write_validate_batch_v1|pilot_write_validate_v1|pilot_write_validator_run_v1)\s*\(/)
  // new settings sit outside the qualified validator.* set
  for (const k of ['validator_jobs.receipts_first_run', 'validator_jobs.receipts_per_run_max', 'validator_jobs.run_fill_percent']) expect(M).toContain(`'${k}'`)
  expect(M).not.toMatch(/'validator\.[a-z_]+', '/)
})

test('each run is sized: first run small, later runs from the slowest measured rate in a share of the time left, never past the budget', () => {
  expect(tick).toContain('r := security.pilot_write_validator_run_v1(p_kind, v_lim);')
  expect(tick).toContain("v_lim := case when v_rate is null then least(v_first, v_cap)")
  expect(tick).toContain('floor(v_left * v_fill / greatest(v_rate, 0.001))::int')
  expect(tick).toContain("if i > 1 and (v_lim < 1 or v_lim * coalesce(v_rate, 0) >= v_left) then v_stop := 'predicted_overrun'; exit; end if;")
  expect(tick).toContain('v_rate := greatest(coalesce(v_rate, 0), v_secs / v_did)')
  // the refusal and nothing-left stops of A12 are kept
  expect(tick).toContain("exit when not coalesce((r->>'ok')::boolean, false);")
  expect(tick).toContain("exit when coalesce((r->>'validated')::int, 0) = 0 and coalesce((r->'result'->>'deferred')::int, 0) = 0;")
})
