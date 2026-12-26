// Guards: CF-247 s2200 D74-CarryForwardPerModule (COORD-S1 release 252 §0 and release 253 §1; name approved by COORD-S1 under the Platform Admin's 26 Dec item 2): a qualification carries to a confirmed reader build per module, on that module's own values, status, null reasons, refusals and proof rows; page parts and unclassed parts hold every module; no threshold; only modules_passed; nothing activated.
// Source contract on the migration and its rolled-back database tests (no database). The database proofs are supabase/tests/s2200_d74_carry_forward_per_module.sql
// (the five cases of release 253 §1 and four more) and supabase/tests/s2200_d74_carry_forward_live_rehearsal.sql (the carry on live versions, rolled back).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261217227700_cf247_s2200_d74_carry_forward_per_module.sql'
const sql = fs.readFileSync(MIG, 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2200_d74_carry_forward_per_module.sql', 'utf8')
const live = fs.readFileSync('supabase/tests/s2200_d74_carry_forward_live_rehearsal.sql', 'utf8')
const fn = (name) => body.slice(body.indexOf(`create or replace function ${name}`), body.indexOf('$f$;', body.indexOf(`create or replace function ${name}`)))

test('housekeeping header, md5 pre-flight of the replaced definition, read-back; nothing dropped, deleted or temporary', () => {
  expect(sql).toMatch(/^-- Replaces: security\.mapping_qualification_carry_forward_v1\(integer\), in place/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toContain("md5(pg_get_functiondef('security.mapping_qualification_carry_forward_v1(integer)'::regprocedure)) <> 'b29e7b5e296a0b316cdb7dd671a8bce9'")
  expect(body).toMatch(/do \$rb\$[\s\S]*s2200 read-back/)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete\s+from\b/i)
  expect(body).not.toMatch(/create\s+temp/i)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings\s*\(/)
  for (const f of ['reader_output_part_module_v1(text, text)', 'reader_output_module_parts_v1(jsonb)', 'reader_output_module_diff_v1(jsonb, jsonb)', 'carry_forward_module_decision_v1(text[], integer, integer, jsonb)'])
    expect(body).toContain(`comment on function security.${f} is `)
})

test('page parts belong to every module; unknown parts are unclassed', () => {
  const m = fn('security.reader_output_part_module_v1')
  for (const k of ['cricos', 'cricos_codes', 'prepared_page_sha256', 'text_prep', 'year_presence', 'international_view']) expect(m).toMatch(new RegExp(`'${k}'[^\\n]*then 'page'`))
  expect(m).toMatch(/'version', 'year', 'identity'\) then 'page'/)
  expect(m).toContain("when p_key in ('fee', 'fee_status', 'fee_period', 'fee_refused') then 'fees'")
  expect(m).toContain("when p_key in ('intakes', 'intake_status', 'intake_month_only_seen') then 'intakes'")
  expect(m).not.toMatch(/\belse\b/)  // nothing defaults to a module: an unnamed part is null (unclassed)
})

test('proof rows and typed candidates are compared per field, in the order written; rules_sha through the field fingerprints only when both carry them', () => {
  const p = fn('security.reader_output_module_parts_v1')
  expect(p).toContain("'d74_proof.rows[' || f || ']', jsonb_agg(e order by n)")
  expect(p).toContain("'typed_candidates[' || f || ']', jsonb_agg(e order by n)")
  expect(p).toContain("- 'request_id' - 'reader'")
  const d = fn('security.reader_output_module_diff_v1')
  expect(d).toContain("jsonb_typeof(p_a->'d74_proof'->'field_shas') = 'object' and jsonb_typeof(p_b->'d74_proof'->'field_shas') = 'object' both_have")
  expect(d).toContain("case when s.both_have then null else 'page' end")
  expect(d).toContain('where a.part is null or b.part is null or a.val is distinct from b.val')
})

test('the decision: every item read and equal in the module, no page or unclassed difference, output present; no threshold', () => {
  const c = fn('security.carry_forward_module_decision_v1')
  expect(c).toContain('p_read = p_items and g.n = p_items and g.page_n = 0 and g.uncl_n = 0')
  expect(c).toContain('and m.identical = p_items and m.present > 0, false) carry')
  expect(c).not.toMatch(/pipeline_num_v1|percent|0\.9|ratio/)
  expect(c).toContain("'first_differing', first_diff")
})

test('the carry uses the decision, only modules_passed, saves module rows as before and switches nothing on', () => {
  const f = body.slice(body.indexOf('create or replace function security.mapping_qualification_carry_forward_v1'))
  expect(f).toContain('v_dec := security.carry_forward_module_decision_v1(v_modules, v_n, v_cov, v_diffs);')
  expect(f).toContain("case when jsonb_typeof(c.r->'modules_passed') = 'array' then c.r->'modules_passed' else '[]'::jsonb end")
  expect(f).not.toContain('\'["fees","intakes"]\'::jsonb')
  expect(f).toContain("'why', 'items not yet read on the confirmed build'")
  expect(f).toContain("'rule', 's2200 per-module unchanged sample output'")
  expect(f).toContain("'carry_forward');")
  expect(f).not.toMatch(/mapping_module_state|active_version\s*=|state\s*=\s*'active'\s*,|_activate_/)
  expect(f).toContain("if coalesce((v_dec->>'held_for_difference')::boolean, false)")
})

test('rolled-back database tests: the five cases of release 253 §1, and the live rehearsal holds the automatic re-qualification to 0', () => {
  for (const k of ['(1) only the English proof', '(2) one fee amount changed', '(3) the page identity changed', '(4) an unknown key changed', '(5) an item unread']) expect(dbt).toContain(k)
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED")
  expect(live).toContain("set value = '0'::jsonb where toolset_key = 'pipeline' and key = 'batch.mapping_auto_requalify'")
  expect(live).toContain("raise exception 'CF-DBTEST-PASSED")
})
