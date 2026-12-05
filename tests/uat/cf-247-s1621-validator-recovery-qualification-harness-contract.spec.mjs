// Guards: CF-247 s1621 (COORD-20261204-120 PR-D; rulings C22, D44, C25, C45): recovery locks the row and re-checks in the same transaction that the bad write is still current and no manual lock or Layer 4 hold applies, validates a newer write first, goes back to the last valid value and never past a newer valid correction, writes through the same row update with a full before-image and its own receipt, and ships off (would_restore); runs keep invariants R1 to R5; the qualification pack runs the validator cases and the seven C22 cases in a sub-transaction that is always rolled back and switches nothing on
// CF-247 s1621. supabase/migrations/20261213081000_cf247_s1621_validator_recovery_qualification_harness.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213081000_cf247_s1621_validator_recovery_qualification_harness.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const C = fs.readFileSync('scripts/ci/validator-concurrency.sh', 'utf8')
const W = fs.readFileSync('.github/workflows/pilot-write-validator-harness.yml', 'utf8')
const fn = (name) => {
  const i = body.indexOf(`create or replace function ${name}(`)
  expect(i, name).toBeGreaterThan(-1)
  return body.slice(i, body.indexOf('$function$;', i))
}

test('s1620 is checked first and none of its functions is replaced; nothing dropped or deleted', () => {
  for (const h of ['4937a8ea27c12c98b9fa4dbcdf9941ab', 'c9715b9f8d0f4b7f6734ace153e701b2', '13c04852b3b5b2c91bace97ad795bb4d', 'bcde738736877ab6acb036982c35a457'])
    expect(M).toContain(`<> '${h}' then`)
  for (const f of ['pilot_write_validate_v1', 'pilot_write_validate_batch_v1', 'pilot_write_receipt_target_v1', 'pilot_write_outcomes_report_v1', 'fee_plausibility_row_v1'])
    expect(body).not.toMatch(new RegExp(`create or replace function security\\.${f}\\(`))
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('C22: recovery locks the row and re-checks under the lock; a newer write is validated first', () => {
  const r = fn('security.pilot_write_recover_v1')
  expect(r).toContain("execute format('select to_jsonb(x) from %s x where x.%I = $1::%s for update', t.table_name::regclass, t.id_column, v_idtype) into v_cur using tg->>'row';")
  const lock = r.indexOf('for update')
  expect(r.indexOf('v_n := security.pilot_write_validate_v1(h.id, 0, true);')).toBeGreaterThan(lock)
  expect(r).toContain("values (p_event, 'superseded_by_newer_valid', 'newer_write_valid',")
  expect(r).toContain("elsif cardinality(v_bad) > 0 then v_hold := 'changed_without_receipt'; end if;")
  expect(r).toContain("v_hold := 'manual_lock'; end if;")
  expect(r).toContain("from pipeline.layer4_review_items i where i.entity_id = v_course::uuid and i.status = 'pending') then")
  expect(r.indexOf("v_hold := 'manual_lock'")).toBeLessThan(r.indexOf('update %s x set %s from jsonb_populate_record'))
})

test('D44: back over the bad chain to the last valid value, never past it, never over an unsettled one; none means restore nothing', () => {
  const r = fn('security.pilot_write_recover_v1')
  expect(r).toContain("if x.state in ('valid', 'recovered') then select * into lv from pipeline.admin_control_events z where z.id = r.id; exit;")
  expect(r).toContain("else v_hold := 'chain_unsettled'; exit; end if;")
  expect(r).toContain("if v_hold is null and lv.id is null then v_hold := 'no_previous_valid_value'; end if;")
  expect(r).toContain("values (p_event, 'invalid', 'recovery_held:' || v_hold,")
  expect(r).toContain("or o.reason not in ('evidence_missing', 'evidence_sha256_differs', 'evidence_storage_path_differs', 'source_missing', 'course_differs', 'machine_check_failed') then")
})

test('restore: the same row update with full before and after in its own pilot_write_v1 receipt by validator; off records would_restore', () => {
  const r = fn('security.pilot_write_recover_v1')
  expect(r).toContain("if security.pipeline_num_v1('validator.recovery_writes', 0) < 1 then")
  expect(r).toContain("values (h.id, 'would_restore', 'recovery_writes_off',")
  expect(r.indexOf("'would_restore'")).toBeLessThan(r.indexOf('update %s x set %s from jsonb_populate_record'))
  expect(r).toContain("values ('validator', 'validator_restore', 'validator:' || t.table_name || ':' || (tg->>'row'),")
  expect(r).toContain("jsonb_build_object('contract', 'pilot_write_v1', 'lane', 'validator', 'by', 'validator', 'table', t.table_name, 'row_id', tg->>'row',")
  expect(r).toContain("'before', v_cur, 'after', v_after, 'restored_from_event', lv.id, 'bad_events', to_jsonb(v_chain),")
  expect(body).toMatch(/'validator\.recovery_writes', 'Write validator: recovery restores values',[\s\S]*?'number', to_jsonb\(0\), 'switch', 0, 1, 1114,/)
})

test('the seven C22 cases and the switched-off case are in the pack, rolled back with the switch on inside the block', () => {
  const c = fn('security.pilot_write_recovery_cases_v1')
  for (const k of ['ordinary_invalid_write', 'manual_lock_appears', 'layer4_hold_appears', 'no_previous_valid_value', 'newer_valid_correction_lands', 'newer_invalid_value_lands', 'repeated_recovery', 'switched_off_would_restore'])
    expect(c).toContain(`'case', '${k}'`)
  const q = fn('security.pilot_write_validator_qualify_v1')
  expect(q).toContain("update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'validator.recovery_writes';")
  expect(q).toContain('v_cases := v_cases || security.pilot_write_recovery_cases_v1();')
  expect(q).toContain("raise exception using errcode = 'CFQ21', message = 's1621 qualification rollback';")
  expect(q).toContain("if exists (select 1 from pipeline.pilot_write_validator_fixtures) then raise exception 's1621: fixture rows survived the qualification'; end if;")
  expect(q).toContain('live_missing_by_area')
})

test('runs: R1 refused at once, R3 run id on outcomes, R4 reconciled from outcome rows, R5 needs a passing qualification of the validator as it is now', () => {
  const r = fn('security.pilot_write_validator_run_v1')
  expect(r).toContain("if not pg_try_advisory_xact_lock(hashtext('cf247_s1621_validator_run')) then")
  expect(r).toContain("values (p_kind, 'refused', 'RUN_IN_PROGRESS', p_limit, now()) returning id into v_run;")
  expect(body).toContain("new.run_id := coalesce(new.run_id, nullif(current_setting('cf.validator_run', true), '')::bigint);")
  expect(r).toContain("select count(*), count(distinct o.receipt_event_id) into v_out, v_rcpt from pipeline.pilot_write_outcomes o where o.run_id = v_run;")
  expect(r).toContain("where q.validator_md5 = v_md5 and q.verdict = 'pass' order by q.id desc limit 1;")
  expect(r).toContain("if p_kind is null or p_kind not in ('batch', 'recheck', 'recover', 'qualify') then")
})

test('the qualification md5 binds the validator build and settings, the two switches excepted (C45)', () => {
  const m = fn('security.pilot_write_validator_md5_v1')
  for (const f of ['pilot_write_receipt_target_v1', 'pilot_write_validate_v1', 'pilot_write_validate_batch_v1', 'fee_plausibility_row_v1', 'pilot_write_recover_v1']) expect(m).toContain(`'${f}'`)
  expect(m).toContain("s.key not in ('validator.unattended_writes', 'validator.recovery_writes')")
})

test('concurrency is tested live in rolled-back sessions only; the harness workflow is hand-started and never records a qualification', () => {
  expect(C).toContain('printf "begin;\\nset local statement_timeout')
  expect(C).toContain('check "T1 B refused RUN_IN_PROGRESS"')
  expect(C).toContain('check "T2 B waited for A"')
  expect(W).toMatch(/^on:\n  workflow_dispatch:/m)
  expect(W).not.toMatch(/^\s+(push|pull_request|schedule):/m)
  expect(W).toContain("raise exception \\'CF-QUALIFY-ROLLED-BACK %\\', v;")
})

test('settings are G2; no schedule; execute owner-only', () => {
  for (const k of ['validator.require_qualification', 'validator.recheck_minutes', 'validator.recheck_batch', 'validator.recover_batch', 'validator.recovery_writes'])
    expect(body).toContain(`'${k}'`)
  expect(body).not.toMatch(/cron\.schedule|automation_catalogue|\bgrant\b/i)
  expect(body).toContain('security.pilot_write_validator_run_v1(text, integer)\n  from public, anon, authenticated, service_role;')
})
