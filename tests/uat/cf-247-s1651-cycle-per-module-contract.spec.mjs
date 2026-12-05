// Guards: CF-247 s1651 (COORD-20261205-180, -170 (4)): a controller cycle runs each active mapping module on its own (fees and intakes at different versions, or only one), each reader job admits only the module it was started for, and the daily cycle takes only modules bound to cycle.intended_reader_build after its confirmation (security.mdg_cycle_module_plan_v1)
// CF-247 s1651. supabase/migrations/20261213098000_cf247_s1651_cycle_per_module.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213098000_cf247_s1651_cycle_per_module.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1651/cycle-module-tests.sql', 'utf8')

test('governance: md5 pre-checks, one added column, read-only helper with service-only grants, nothing dropped', () => {
  for (const h of ["'55d4abd13ad1791641a1f7d2aeec93c4'", "'8f425294031d1e13f9c5f1baf6c227d3'", "'40e2830efa0418236e1fb81b87c1d6bd'"]) expect(M).toContain(h)
  expect(M).toContain("alter table pipeline.mdg_cycles add column if not exists job_domains jsonb not null default '{}'::jsonb;")
  expect(M).toMatch(/create or replace function security\.mdg_cycle_module_plan_v1\(p_provider uuid, p_build text\)\s+RETURNS jsonb\s+LANGUAGE plpgsql\s+STABLE SECURITY DEFINER/)
  expect(M).toContain('grant execute on function security.mdg_cycle_module_plan_v1(uuid, text) to service_role;')
  expect(M).toMatch(/^-- Replaces: security\.mdg_cycle_start_v1/m); expect(M).toMatch(/^-- Retires: the rule that a cycle needs fees and intakes active at one version\./m)
  const code = M.replace(/\$(function|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the module plan: not active, not bound to the build, build not confirmed, bound before the confirmation', () => {
  for (const s of ["'NOT_ACTIVE'", "'NOT_BOUND_TO_BUILD: v'", "'BUILD_NOT_CONFIRMED: '", "'BOUND_BEFORE_CONFIRMATION: v'"]) expect(M).toContain(s)
  expect(M).toContain('select k.confirmed_at into c from pipeline.reader_build_confirmations k where k.build = p_build and k.superseded_at is null order by k.confirmed_at desc limit 1;')
})

test('the start: a burst per module that runs, jobs grouped both / fees / intakes, job_domains recorded; no one-version rule', () => {
  expect(M).not.toContain('needs its fees and intakes modules active at one version')
  expect(M).toContain("raise exception 'INVALID_INPUT: university % has no module to run (%)'")
  expect(M).toContain("v_pd := array(select x.key::uuid from jsonb_each(v_plans) x where jsonb_typeof(x.value->d) = 'number');")
  expect(M).toContain("where case when v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes' then 'both' else r->>'d' end = g;")
  expect(M).toContain("insert into pipeline.mdg_cycles (id, country_id, provider_ids, domains, reader_version, state, bursts, sources, jobs, job_domains, report, requested_by, reason)")
})

test('the admit gates each job by its module; the daily candidates use the module plan on the intended build', () => {
  expect(M).toContain("v_dom := coalesce(cy.job_domains->>jb, 'both');")
  expect(M).toContain("v_f := case when v_dom in ('fees', 'both') then security.reader_job_admit_fees_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle) end;")
  expect(M).toContain("v_i := case when v_dom in ('intakes', 'both') then security.reader_job_admit_intakes_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle) end;")
  expect(M).toContain("with u as (select s.provider_id, security.mdg_cycle_module_plan_v1(s.provider_id, v_build) plan")
  expect(M).toContain("'candidates', to_jsonb(v_provs), 'excluded', v_excl,")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1651 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'NOT_BOUND_TO_BUILD:%'", "v_due->'excluded'", "array['fees']", "sqlstate '22023'", "'%v_dom := coalesce(cy.job_domains->>jb, ''both'');%'"]) expect(CASES).toContain(s)
})
