// Guards: CF-247 s1639 (ruling C64, COORD-20261205-122): a controller cycle's proposed mapping version is set only by the Platform Admin with a reason, only to a qualified or active version of that university, and every change is logged with before and after; readiness never follows the active version by itself and nothing is activated or started
// CF-247 s1639. supabase/migrations/20261213093000_cf247_s1639_cycle_proposal_set.sql; supabase/tests/s1639_cycle_proposal_set.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213093000_cf247_s1639_cycle_proposal_set.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s1639_cycle_proposal_set.sql', 'utf8')
const F = M.slice(M.indexOf('create or replace function security.mdg_cycle_proposal_set_v1('), M.indexOf('$function$;'))

test('s1623 is required; the change log is a new append-only table', () => {
  expect(M).toContain("raise exception 's1639 pre-check: s1623 (mdg_cycle_proposals, mdg_mapping_readiness_v1) is not applied'")
  expect(M).toContain('create table if not exists pipeline.mdg_cycle_proposal_changes (')
  expect(M).toContain("comment on table pipeline.mdg_cycle_proposal_changes is '")
  expect(M).toContain('alter table pipeline.mdg_cycle_proposal_changes enable row level security;')
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).toMatch(/^-- Replaces: nothing\.$/m)
  expect(M).toMatch(/^-- Retires: nothing\.$/m)
})

test('only the Platform Admin, with a reason, to a qualified or active version that exists', () => {
  expect(F).toContain("if current_user <> 'postgres' and coalesce(security.current_role_rank(), 0) < 5 then")
  expect(F).not.toContain("'service_role'")
  expect(F).toContain("raise exception 'INVALID_INPUT: a reason is required'")
  expect(F).toContain("raise exception 'INVALID_INPUT: university % has no mapping version %'")
  expect(F).toContain("if v_state not in ('qualified', 'active') then")
})

test('every call writes one change row with before and after; the proposal row keeps who and why', () => {
  expect(F).toContain('insert into pipeline.mdg_cycle_proposal_changes (label, provider_id, version_before, version_after, included_before, included_after, changed_by, reason)')
  expect(F).toContain('set version = excluded.version, included = excluded.included, proposed_by = excluded.proposed_by, reason = excluded.reason, created_at = excluded.created_at;')
  for (const f of ['mapping_module_activate_v1', 'uni_adapter_mapping_qualify_v1', 'mdg_cycle_start_v1', 'reader_build_confirm_v1'])
    expect(F, f).not.toContain(f)
})

test('the fixture proves refusals, logging, readiness following the proposal, and rolls back', () => {
  for (const t of ['T1.1', 'T1.2', 'T1.3', 'T1.4', 'T1.5', 'T2.1', 'T2.2', 'T2.5', 'T3.1', 'T3.3', 'T3.4']) expect(T).toContain(`'${t} `)
  expect(T.trim().endsWith("do $done$ begin raise exception 'CF-DBTEST-PASSED s1639 (T1 refusals, T2 change logged and readiness follows, T3 new label and every call logged)'; end $done$;")).toBe(true)
  expect(T).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
})
