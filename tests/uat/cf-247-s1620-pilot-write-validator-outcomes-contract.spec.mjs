// Guards: CF-247 s1620 (COORD-20261204-120 PR-C; rulings C58, C61): a pilot write is valid only if its evidence (with sha256), source, course, stored value, the field's own machine check and, for a consumer-facing course field, an acknowledged refresh revision plus read-back showing on both consumers all hold; outcomes are append-only beside the receipts in the locked states plus needs_review and would_restore; missing receipt parts are cannot_validate, never invalid; read-back is never skipped (deferred to the next run); the raising fee plausibility check is never called
// CF-247 s1620. supabase/migrations/20261213080000_cf247_s1620_pilot_write_validator_outcomes.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213080000_cf247_s1620_pilot_write_validator_outcomes.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const fn = (name) => {
  const i = body.indexOf(`create or replace function ${name}(`)
  expect(i, name).toBeGreaterThan(-1)
  return body.slice(i, body.indexOf('$function$;', i))
}
const V = () => fn('security.pilot_write_validate_v1')

test('outcome states: the five locked states plus needs_review and would_restore (C58)', () => {
  expect(M).toContain("state text not null check (state in ('valid', 'invalid', 'cannot_validate', 'recovered', 'superseded_by_newer_valid', 'needs_review', 'would_restore')),")
  expect(M).toMatch(/C58 adds needs_review and would_restore to the five locked states/)
  const states = new Set([...V().matchAll(/v_state := '([a-z_]+)'/g)].map(m => m[1]))
  for (const s of states) expect(['valid', 'invalid', 'cannot_validate', 'recovered', 'superseded_by_newer_valid', 'needs_review']).toContain(s)
})

test('receipts are the pilot_write_v1 contract rows and older pilot_write_v1 action rows; anything else is refused, not recorded', () => {
  expect(V()).toContain("if not (e.detail->>'contract' is not distinct from 'pilot_write_v1' or e.action = 'pilot_write_v1') then")
  expect(V()).toContain("return jsonb_build_object('ok', false, 'code', 'NOT_A_RECEIPT', 'event', p_event);")
})

test('C58 checks: evidence with sha256, source exists, the row belongs to the receipt\'s course, value equals the after value', () => {
  const v = V()
  expect(v).toContain("when a.content_hash is distinct from e.detail->'evidence'->>'sha256' then 'sha256_differs'")
  expect(v).toContain("when coalesce(e.detail->'evidence'->>'sha256', '') = '' then 'no_sha256_cited'")
  expect(v).toContain("not exists (select 1 from pipeline.sources s where s.id = v_src::uuid) then v_checks := v_checks || jsonb_build_object('source', 'missing');")
  expect(v).toContain("elsif v_course is not null and v_course <> v_rcourse then v_checks := v_checks || jsonb_build_object('course', 'differs', 'row_course', v_course);")
  expect(v).toContain("select coalesce(array_agg(k order by k), '{}') into v_bad from unnest(v_keys) k where (v_row->k) is distinct from (v_exp->k);")
})

test('decision order: target, definite failures, missing parts, machine check, plausibility, consumers, then valid', () => {
  const v = V()
  const order = [
    "v_state := 'cannot_validate'; v_reason := tg->>'reason';",
    "v_state := 'invalid'; v_reason := 'evidence_' || v_ev;",
    "v_state := 'invalid'; v_reason := 'source_missing';",
    "v_state := 'invalid'; v_reason := 'course_differs';",
    "v_state := 'superseded_by_newer_valid'; v_reason := 'newer_receipt_valid';",
    "v_state := 'cannot_validate'; v_reason := 'manual_lock_after_receipt';",
    "v_state := 'invalid'; v_reason := case when v_row is null then 'row_missing' else 'value_differs' end;",
    "v_state := 'cannot_validate'; v_reason := 'receipt_incomplete';",
    "v_state := 'invalid'; v_reason := 'machine_check_failed';",
    "v_state := 'needs_review'; v_reason := 'plausibility_flag';",
    "v_reason := 'readback_unavailable';",
    "v_reason := 'refresh_not_acknowledged';",
    "v_reason := 'consumer_not_showing';",
    "v_reason := case when p.state = 'invalid' then 'matches_after_invalid' else 'matches' end;",
  ].map(s => { const k = v.indexOf(s); expect(k, s).toBeGreaterThan(-1); return k })
  expect([...order].sort((a, b) => a - b)).toEqual(order)
})

test('missing receipt parts are cannot_validate with each part named, never invalid', () => {
  const v = V()
  for (const part of ['source', 'receipt_course', 'evidence', 'evidence_sha256', 'machine_check', 'consumer_readback', 'refresh_acknowledged', 'consumer_showing'])
    expect(v).toContain(`v_missing := v_missing || '${part}'::text;`)
  expect(v).toContain("elsif cardinality(v_missing) > 0 then\n      v_state := 'cannot_validate'; v_reason := 'receipt_incomplete';")
  expect(M).toContain('missing text[] not null default \'{}\',')
})

test('machine checks: scholarship publishability; descriptions and AER only through the receipt\'s Layer 4 item decided (C61)', () => {
  const v = V()
  expect(v).toContain('from security.scholarship_publishability_for_v1(array[(tg->>\'row\')::uuid]) s limit 1;')
  expect(v).toContain("if coalesce(v_x->>'status', '') not in ('approved', 'edited_approved') then")
  expect(body).not.toMatch(/course_description_machine_check_v1\(|aer_machine_check_v1\(/)
})

test('plausibility: a read-only row check copied from the live raising check, with parity; the raising check is never called', () => {
  expect(M).toContain("<> '113fadd4642c4053578a4213038793b9' then")
  const r = fn('security.fee_plausibility_row_v1')
  expect(r).toMatch(/\n stable\n/)
  for (const reason of ['fee_amount_is_a_year', 'fee_ai_on_held_course', 'fee_year_out_of_range', 'fee_annual_equals_registered_total']) expect(r).toContain(`'${reason}'::text`)
  expect(r).not.toMatch(/\b(insert|update|delete)\b/i)
  expect(body).not.toMatch(/perform security\.fee_plausibility_check_v1|select security\.fee_plausibility_check_v1|:= security\.fee_plausibility_check_v1/)
  expect(fn('security.fee_plausibility_parity_v1')).toContain("'parity', not exists (select 1 from s where not (s.reason_code = any (security.fee_plausibility_row_v1(s.fee)))));")
})

test('consumers: acknowledged refresh after the receipt, stored v2 and Zoho items, v3 for fees and intakes; read-back deferred, never skipped', () => {
  const v = V()
  expect(v).toContain("where r.course_id = v_course::uuid and r.state = 'acknowledged' and r.acknowledged_at >= e.created_at) then")
  expect(v).toContain('from security.sync_item_readback_v1(array[v_course::uuid]) s limit 1;')
  expect(v).toContain("v_ok := v_ok and (v_x->>'class' = 'showing' or v_x->>'reason' = 'course_not_served');")
  expect(v).toContain("return jsonb_build_object('ok', true, 'deferred', true, 'event', p_event, 'reason', 'consumer_readback_budget');")
  const b = fn('security.pilot_write_validate_batch_v1')
  expect(b).toContain('v := security.pilot_write_validate_v1(r.id, 0, v_cons_left > 0);')
  expect(b).toContain('v_def := v_def + 1;')
})

test('latency recorded; append-only; no coupling, quarantine or suspension; new objects only; settings G2; owner-only execute', () => {
  expect(M).toContain('latency_ms bigint,')
  expect(V()).toContain('(extract(epoch from (now() - e.created_at)) * 1000)::bigint')
  expect(M).toContain('create trigger pilot_write_outcomes_append_only before update or delete on pipeline.pilot_write_outcomes')
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/\bupdate\s+(pipeline|catalogue|scholarship|search|security|public)\./i)
  expect(body).not.toMatch(/for (update|share|no key update)\b|quarantine|suspend/i)
  expect(body).not.toMatch(/create (or replace )?trigger [a-z_]+ [^;]* on pipeline\.admin_control_events/i)
  for (const k of ['validator.batch_size', 'validator.batch_size_max', 'validator.lookback_days', 'validator.revalidate_hours', 'validator.consumer_readbacks_per_run'])
    expect(body).toContain(`security.pipeline_num_v1('${k}', `)
  expect(body).not.toMatch(/cron\.schedule|automation_catalogue|\bgrant\b/i)
})

test('routes on the stable action code (C36) so new write labels still find their table', () => {
  for (const r of ["('fees', 'd40_fee_write', '', 'catalogue.course_fees',", "('fees_intakes', 'd40_intake_write', '', 'catalogue.course_intakes',",
    "('links', 'course_url_set', '', 'catalogue.courses',", "('bindings', 'rebind%', '', 'pipeline.coverage_course_pages',"]) expect(body).toContain(r)
  expect(fn('security.pilot_write_receipt_target_v1')).toContain('and (v_write like r.write_like or p_action like r.write_like)')
})
