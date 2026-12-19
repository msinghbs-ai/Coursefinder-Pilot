// Guards: CF-247 s2071, correction under Engine-FeeScheduleOpenSearchGate (Platform Admin 19 Dec 2026 16:03/16:12, admin #3857) required by PC-V743-AU53-36:
// the fee-schedule search gate opens only after a valid per-receipt validation outcome; the winning gate row is re-read after an insert conflict; the writer
// no longer opens it; the validator's own functions are untouched; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217190500_cf247_s2071_fee_schedule_gate_after_validation.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2071_fee_schedule_gate_after_validation.sql', 'utf8')
const body = (name) => MIG.slice(MIG.indexOf(`create or replace function ${name}(`), MIG.indexOf('$f$;', MIG.indexOf(`create or replace function ${name}(`)))

test('the gate opens from a valid validation outcome of a verified schedule receipt, never at write time', () => {
  const tg = body('security.fee_schedule_gate_on_validation_tg_v1')
  expect(tg).toContain("where o.state = 'valid' and e.area = 'fees' and e.action = 'pilot_write_v1' and e.detail->>'method' = 'schedule_verified'")
  expect(tg).toContain('security.fee_schedule_search_gate_open_v1(s.source_id, s.courses,')
  expect(tg).toContain('exception when others then null;')
  expect(MIG).toContain('create or replace trigger fee_schedule_gate_on_validation after insert on pipeline.pilot_write_outcomes')
  expect(MIG).toContain("if md5(d) <> 'bb04c35f9c5350606e2f1f2fcfbb43a4' then raise exception")
  expect(MIG).toContain("v_search_gate := jsonb_build_object('outcome', 'after_validation')")
})

test('the helper re-reads the winning row after the insert conflict and never reports a blocked row as opened', () => {
  const h = body('security.fee_schedule_search_gate_open_v1')
  expect(MIG).toContain("<> '01e7983eb4b4c8642771a85d18d04b35' then")
  expect(h).toContain('get diagnostics v_ins = row_count;')
  expect(h.indexOf('on conflict (projection_code, domain_code, source_id) do nothing;')).toBeLessThan(h.indexOf("if v_status is distinct from 'approved' then return"))
  expect(h).toContain("v_outcome := case when v_ins = 1 then 'opened' else 'already_open' end;")
  expect(h).not.toMatch(/update search\.enrichment_source_gates|delete from/i)
})

test('the validator is untouched; housekeeping; the rolled-back test covers valid, cannot_validate and blocked', () => {
  expect(MIG).not.toMatch(/create or replace function security\.pilot_write_valid/)
  expect(MIG).toContain("security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20'")
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  for (const k of ["(2) a cannot_validate outcome opened the gate", "(3) another course was queued", "(4) a blocked gate was opened or queued", "(5) the blocked winner was not reported"]) expect(DBT).toContain(k)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2071")
})
