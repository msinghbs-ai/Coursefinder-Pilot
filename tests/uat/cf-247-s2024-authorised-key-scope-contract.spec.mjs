// Guards: CF-247 s2024 Engine-AuthorisedKeyScope (Platform Admin approval by name, Admin #3592 PC-V743-KEYS-01): one shared exact-key control for fee schedules and D74; checked at dispatch and commit; never unrestricted once bound; receipts carry the scope digest
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217182200_cf247_s2024_authorised_key_scope.sql', 'utf8')
const code = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
test('s2024: one shared table; the s2023 table is retired, not dropped', () => {
  expect(MIG).toContain('create table if not exists pipeline.authorised_key_scopes')
  expect(MIG).toContain("'pipeline.d74_authorised_scopes', 'L3 admit', 'D74', 'Replaced by pipeline.authorised_key_scopes (never held a row)', 'retiring'")
  expect(MIG).toContain("select security.authorised_key_scope_set_v1(p_provider, p_field, 'd74',")
  expect(code).not.toMatch(/delete from|drop |cron\.schedule|https?:\/\//i)
})
test('s2024: the check covers missing, expired, source and configuration change', () => {
  for (const r of ['AUTHORISED_SCOPE_MISSING', 'AUTHORISED_SCOPE_EXPIRED', 'AUTHORISED_SCOPE_SOURCE_CHANGED', 'AUTHORISED_SCOPE_CONFIG_CHANGED']) expect(MIG).toContain(`'${r}'`)
  expect(MIG).toContain('security.field_rules_digest_v1(p_provider, p_field)')
})
test('s2024: commit and dispatch are guarded on the live bodies; no fallback; receipts carry the digest', () => {
  expect(MIG).toContain("'1ff40b96072d3fd451b8555f58c80e0e'")
  expect(MIG).toContain("'38249e63208ddbb1da0d7eebdfaf892e'")
  expect(MIG).toContain("  if reg.authorised_scope_required then")
  expect(MIG).toContain("and (v_scope is null or x.course_id::text in (select jsonb_array_elements_text(v_scope->''keys'')))")
  expect(MIG).toContain("''authorised_scope'',case when v_scope is not null then jsonb_build_object(''id'',v_scope->''id'',''digest''")
  expect(MIG).toContain('update pipeline.fee_schedule_registrations r set authorised_scope_required = true')
  expect(code).not.toMatch(/authorised_scope_required\s*=\s*false/)
})
