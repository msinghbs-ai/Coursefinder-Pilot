// Guards: UNTETHER-01 phase 3 C6 (Platform Admin approval 19 Dec 2026 20:15; COORD-S1 release 89 item 1): global, country and provider reader
// rules have a draft, independent review, compare-and-set activation and roll-back route that writes through the one existing writer; nothing is
// seeded by migration.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217193300_cf247_s2098_untether_c6_reader_rule_drafts.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2098_reader_rule_drafts.sql', 'utf8')

test('drafts cover global, country and provider scopes, keep their base, and are checked against the registered key', () => {
  expect(code).toContain("scope text not null check (scope in ('global', 'country', 'provider')),")
  expect(code).toContain('foreign key (field, rule_key) references pipeline.reader_rule_keys(field, rule_key),')
  expect(code).toContain("if p_value is not null then perform security.reader_rule_check_v1(p_field, p_key, p_value, p_provider);")
  expect(code).toContain('security.reader_rule_scope_value_v1(p_scope, p_provider, v_cc, p_field, p_key), btrim(p_reason), v_actor)')
  expect(code).toContain("comment on table pipeline.reader_rule_drafts is")
})

test('no self-review; one qualified draft per key; activation is compare and set through the one writer', () => {
  expect(code).toContain("check (reviewer is null or reviewer <> author)")
  expect(code).toContain("if v_actor = d.author then raise exception 'SELF_REVIEW: the author of a draft cannot review it'")
  expect(code).toContain("where state = 'qualified';")
  expect(code).toContain("raise exception 'STALE_BASE: the active value changed since draft % was made; draft it again'")
  expect(code).toContain('v_out := security.reader_rule_apply_v2(d.scope, d.provider_id, d.country_code, d.field, d.rule_key, d.value,')
  expect(code).toContain("raise exception 'STALE_LIVE: the live value is no longer draft %''s; roll back by a new draft'")
})

test('ranks: save and review need a Pipeline Operator or the service; activate and roll back need the Platform Admin or the service', () => {
  expect(code.match(/coalesce\(security\.current_role_rank\(\), 0\) < 4 then/g)?.length).toBe(2)
  expect(code.match(/coalesce\(security\.current_role_rank\(\), 0\) < 6 then/g)?.length).toBe(2)
  expect(code).toContain('revoke all on function public.admin_reader_rule_drafts_v1(text, jsonb) from public, anon;')
})

test('the migration writes no rule or draft', () => {
  expect(code).not.toMatch(/insert into pipeline\.reader_rules\b|insert into pipeline\.reader_rules_country|perform security\.reader_rule_set_v/)
  expect(code).toContain("if exists (select 1 from pipeline.reader_rule_drafts) then raise exception 's2098 read-back: the migration wrote a draft'; end if;")
})

test('the rolled-back database test covers the whole cycle', () => {
  for (const k of ["'the draft or its base is wrong: %'", "'a global draft removed a rule'", "'the author reviewed their own draft'", "'two drafts were qualified for one key'",
    "'a stale draft was activated'", "'the draft did not go live: % / %'", "'the roll back did not restore the base: %'", "'a later draft did not supersede the active one'",
    'CF-DBTEST-PASSED s2098']) expect(DBT).toContain(k)
})

test('no university value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
