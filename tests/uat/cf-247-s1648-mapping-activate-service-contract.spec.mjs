// Guards: CF-247 s1648 (D56): Coordination activates one mapping module (fees or intakes) through security.mapping_module_activate_service_v1, callable only by the service role and postgres, which refuses (logged, with figures) a version not qualified, bound to another build or qualified before the build confirmation, below mapping.activate_min_agree or mapping.activate_min_coverage, already active, or with no reason; it switches the legacy adapter off for the field and logs the activation as coordination
// CF-247 s1648. supabase/migrations/20261213096500_cf247_s1648_mapping_activate_service.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213096500_cf247_s1648_mapping_activate_service.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1648/activate-tests.sql', 'utf8')

test('governance: settings for the bar; one added column; service-only grants; nothing dropped', () => {
  for (const k of ["('pipeline', 'mapping.activate_min_agree', ", "('pipeline', 'mapping.activate_min_coverage', "]) expect(M).toContain(k)
  expect(M).toContain('alter table pipeline.mapping_module_activations add column if not exists actor_label text;')
  expect(M).toContain('revoke all on function security.mapping_module_activate_service_v1(uuid, text, integer, text) from public, anon, authenticated;')
  expect(M).toContain('grant execute on function security.mapping_module_activate_service_v1(uuid, text, integer, text) to service_role;')
  expect(M).toMatch(/^-- Replaces: nothing/m); expect(M).toMatch(/^-- Retires: nothing\./m)
  const code = M.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the gates: role, module, reason, qualified, confirmed build, bound after confirmation, agreement, coverage, not already active', () => {
  expect(M).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;")
  expect(M).toContain("if p_module is null or p_module not in ('fees', 'intakes') then raise exception 'INVALID_INPUT: the module is fees or intakes'")
  for (const s of ["'NOT_QUALIFIED: the version is '", "'NO_INTENDED_BUILD'", "'BUILD_NOT_CONFIRMED: '", "'BOUND_TO_OTHER_BUILD: '", "'QUALIFIED_BEFORE_BUILD_CONFIRMATION'",
                   "'NO_QUALIFICATION_FIGURES'", "'AGREEMENT_BELOW: '", "'COVERAGE_BELOW: '", "'ALREADY_ACTIVE'"]) expect(M).toContain(s)
  expect(M).toContain("v_min_agree numeric := security.pipeline_num_v1('mapping.activate_min_agree', 0.95);")
  expect(M).toContain("v_min_cov numeric := security.pipeline_num_v1('mapping.activate_min_coverage', 0.9);")
  expect(M).toContain("select * into v_conf from pipeline.reader_build_confirmations c where c.build = v_build and c.superseded_at is null order by c.confirmed_at desc limit 1;")
})

test('activation: legacy adapter off for the field, module state set, logged as coordination, control event written', () => {
  expect(M).toContain("update pipeline.uni_adapters set admit_fields = array_remove(admit_fields, v_field), admit_reason = 'D56 '")
  expect(M).toContain("on conflict (provider_id, module) do update set active_version = excluded.active_version, updated_at = now();")
  expect(M).toContain("values (p_provider, p_module, 'activate', p_version, v_prev, v_off, null, 'coordination', btrim(p_reason));")
  expect(M).toMatch(/insert into pipeline\.admin_control_events \(area, action, target, detail, actor\)\s+values \('mapping', 'mapping_module_activate_service_v1'/)
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1648 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'AGREEMENT_BELOW:%'", "'BOUND_TO_OTHER_BUILD:%'", "x.actor_label = 'coordination'", "'ALREADY_ACTIVE'", "sqlstate '22023'"]) expect(CASES).toContain(s)
})
