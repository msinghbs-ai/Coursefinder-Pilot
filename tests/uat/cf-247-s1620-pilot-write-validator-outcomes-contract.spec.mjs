// Guards: CF-247 s1620 (COORD-20261204-120 PR-C): pilot write receipts get validator outcomes in exactly five states (valid, invalid, cannot_validate, recovered, superseded_by_newer_valid), recorded append-only beside the receipts; a receipt is never presented as an outcome; validation only reads live rows (no receipt coupling, no quarantine, no automatic suspension); existing functions are only called
// CF-247 s1620. supabase/migrations/20261213080000_cf247_s1620_pilot_write_validator_outcomes.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213080000_cf247_s1620_pilot_write_validator_outcomes.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('the outcome states are exactly the five locked states', () => {
  expect(M).toContain("state text not null check (state in ('valid', 'invalid', 'cannot_validate', 'recovered', 'superseded_by_newer_valid')),")
  const states = new Set([...body.matchAll(/v_state := (?:case when p\.state = 'invalid' then )?'([a-z_]+)'/g)].map(m => m[1]))
  for (const s of states) expect(['valid', 'invalid', 'cannot_validate', 'recovered', 'superseded_by_newer_valid']).toContain(s)
  expect(body).toContain("v_state := case when p.state = 'invalid' then 'recovered' else 'valid' end;")
  expect(body).toContain("v_state := 'superseded_by_newer_valid'; v_reason := 'newer_receipt_valid';")
})

test('receipts are the pilot_write_v1 contract rows and the older pilot_write_v1 action rows; anything else is refused, not recorded', () => {
  expect(body).toContain("if not (e.detail->>'contract' is not distinct from 'pilot_write_v1' or e.action = 'pilot_write_v1') then")
  expect(body).toContain("return jsonb_build_object('ok', false, 'code', 'NOT_A_RECEIPT', 'event', p_event);")
  expect(body.match(/x\.detail->>'contract' = 'pilot_write_v1' or x\.action = 'pilot_write_v1'/g).length).toBeGreaterThanOrEqual(3)
})

test('a receipt is never presented as an outcome: the report counts receipts without an outcome as not validated', () => {
  expect(body).toContain("'not_validated', (select count(*) from lo where state is null),")
  expect(body).toContain("'by_state', (select coalesce(jsonb_object_agg(state, n), '{}'::jsonb) from (select state, count(*) n from lo where state is not null group by 1) s),")
  expect(body).toContain("jsonb_object_agg(coalesce(state, 'not_validated'), n)")
})

test('outcomes are append-only and new objects only; nothing existing is replaced, dropped or deleted', () => {
  expect(M).toContain('create trigger pilot_write_outcomes_append_only before update or delete on pipeline.pilot_write_outcomes')
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/\bupdate\s+(pipeline|catalogue|scholarship|search|security|public)\./i)
  // every function created is a new s1620 object
  const created = [...body.matchAll(/create or replace function ([a-z_.0-9]+)\(/g)].map(m => m[1])
  expect(created.sort()).toEqual(['security.pilot_write_outcomes_append_only_v1', 'security.pilot_write_outcomes_report_v1',
    'security.pilot_write_receipt_target_v1', 'security.pilot_write_validate_batch_v1', 'security.pilot_write_validate_v1'])
  expect(body).not.toMatch(/create (or replace )?trigger [a-z_]+ [^;]* on pipeline\.admin_control_events/i)
})

test('the read-back functions are only called, after their live definitions are checked', () => {
  expect(M).toContain("<> 'efa700d3b797ac93ccf5911195a85353' then")
  expect(M).toContain("<> '141bf61dac63cc2852f5d024e3cb4872' then")
  expect(body).toContain("'security.fee_readback_v2(uuid)'::regprocedure")
  expect(body).toContain("'security.intake_readback_v1(uuid)'::regprocedure")
  expect(body).toContain("v_cons := jsonb_build_object('class', 'readback_error', 'sqlstate', sqlstate);")
  // a read-back is sampled per run (about 0.6 s each); a recursive check never reads back
  expect(body).toContain("v := security.pilot_write_validate_v1(r.id, 0, v_cons_left > 0);")
  expect(body).toContain("v_n := security.pilot_write_validate_v1(n.id, p_depth + 1, false);")
})

test('no coupling, quarantine or suspension: an outcome is an insert into its own table; no lock is taken on live rows', () => {
  expect(body).not.toMatch(/for (update|share|no key update)\b/i)
  expect(body).not.toMatch(/quarantine|suspend/i)
  const inserts = [...body.matchAll(/insert into ([a-z_.]+)/g)].map(m => m[1])
  expect(new Set(inserts)).toEqual(new Set(['pipeline.pilot_write_validator_targets', 'pipeline.pilot_write_validator_routes', 'pipeline.pilot_write_outcomes',
    'pipeline.platform_toolset_settings', 'pipeline.component_register']))
})

test('decision order: target, evidence, equal keys, newer valid receipt, a later manual lock, else invalid', () => {
  const i = (s) => { const k = body.indexOf(s); expect(k, s).toBeGreaterThan(-1); return k }
  const order = [
    "v_state := 'cannot_validate'; v_reason := tg->>'reason';",
    "v_state := 'invalid'; v_reason := 'evidence_' || v_ev;",
    "v_state := 'cannot_validate'; v_reason := 'nothing_to_compare';",
    "v_reason := case when p.state = 'invalid' then 'matches_after_invalid' else 'matches' end;",
    "v_state := 'superseded_by_newer_valid'; v_reason := 'newer_receipt_valid';",
    "v_state := 'cannot_validate'; v_reason := 'manual_lock_after_receipt';",
    "v_state := 'invalid'; v_reason := case when v_obs is null then 'row_missing' else 'value_differs' end;",
  ].map(i)
  expect([...order].sort((a, b) => a - b)).toEqual(order)
  expect(body).toContain("o.state in ('valid', 'recovered') and o.target_table = t.table_name")
  // a manual lock on any compared column counts, not only the field the receipt names
  expect(body).toContain("and (l.field = any (t.lock_fields) or l.field = tg->>'field' or l.field = any (v_keys))")
})

test('receipts route by their stable action code (C36), so a new write label still finds its table', () => {
  expect(body).toContain("('fees', 'd40_fee_write', '', 'catalogue.course_fees',")
  expect(body).toContain("('fees_intakes', 'd40_intake_write', '', 'catalogue.course_intakes',")
  expect(body).toContain("('links', 'course_url_set', '', 'catalogue.courses',")
  expect(body).toContain("and (v_write like r.write_like or p_action like r.write_like)")
})

test('targets come from configuration; dynamic SQL names only registered tables and quotes identifiers', () => {
  expect(body).toContain("execute format('select to_jsonb(x) from %s x where x.%I = $1::%s', t.table_name::regclass, t.id_column, v_idtype) into v_obs using tg->>'row';")
  expect(body).toContain("table_name text primary key check (table_name ~ '^[a-z_]+\\.[a-z0-9_]+$'),")
  expect(body).toContain("return jsonb_build_object('reason', 'target_not_registered', 'table', v_table, 'row', v_row, 'field', v_field);")
  expect(body).toContain("return jsonb_build_object('reason', 'no_route', 'row', v_row, 'field', v_field);")
})

test('sizes are settings (G2) and nothing is scheduled; execute is the owner\'s only', () => {
  for (const k of ['validator.batch_size', 'validator.batch_size_max', 'validator.lookback_days', 'validator.revalidate_hours', 'validator.consumer_readback', 'validator.consumer_readbacks_per_run'])
    expect(body).toContain(`security.pipeline_num_v1('${k}', `)
  expect(body).not.toMatch(/cron\.schedule|automation_catalogue/i)
  expect(body).toContain('security.pilot_write_outcomes_append_only_v1() from public, anon, authenticated, service_role;')
  expect(body).not.toMatch(/\bgrant\b/i)
})
