// Guards: COORD-S1 release 118 §5 (Engine-ReaderGateMaintenance; S3-FieldConfig-EN, UniSQ rule 465, 21 Dec 2026): a provider reader-rule change
// forces a fresh read. The English block rules are read at the university's own scope (provider row, active mapping rules, country row, global
// row) by the container snapshot and the database prover alike, so the snapshot's English field sha (which the reuse check compares) changes.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217199100_cf247_s2139_english_block_rules_provider_scope.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2139_rule_change_fresh_read.sql', 'utf8')

test('the block rules at a university scope, v1 kept as the global read', () => {
  expect(code).toContain("md5(replace(pg_get_functiondef('security.ielts_block_rules_v1()'::regprocedure), chr(13), '')) <> 'f31f305f306c37b35515192f0ad41c16'")
  expect(code).toContain('create or replace function security.ielts_block_rules_v2(p_provider uuid)')
  const fn = code.slice(code.indexOf('create or replace function security.ielts_block_rules_v2'), code.indexOf('revoke all on function security.ielts_block_rules_v2'))
  expect(fn.split("security.reader_rule_v1(p_provider, 'english', ").length - 1).toBe(9)
  expect(fn).not.toContain('reader_rule_v1(null')
  expect(code).not.toContain('create or replace function security.ielts_block_rules_v1')
})

test('the prover, the named-test block, the census and both snapshots read at that scope (edited against the definitions read)', () => {
  for (const k of [
    "'security.english_test_named_block_v1(text,text)'::regprocedure, '7beee261cd7c8571625b6c1a7838a5a6'",
    "'security.d74_english_proofs_v2(uuid,uuid,integer)'::regprocedure, 'fff33672391637a5899725f9fffb610c'",
    "'security.d74_english_test_proofs_v1(uuid,uuid,integer)'::regprocedure, '868a2be50dfd4ceb50ae648569a7c290'",
    "'security.mapping_build_module_census_v1(uuid,uuid,integer,text)'::regprocedure, 'a609d31f3147b07fe0ae68a221cebbdb'",
    "'security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure, '59bbe60243fc515c66aa561799fb37b2'",
    "'security.d74_proof_snapshot_v2(uuid,integer,jsonb,jsonb)'::regprocedure, '4b088c5fba85c55cf41789daeea53516'",
    "'security.reader_rule_v1(p_provider, ''english'', '], array[1, 9]);",
    "'security.reader_rule_in_mapping_v1(p_provider, p_mapping, ''english'', '], array[1, 9]);",
    "array[1, 8, 1]);", "'security.ielts_block_rules_v2(p_provider)'"])
    expect(code).toContain(k)
  expect(code).toContain("if strpos(s1, 'reader_rule_v1(null, ''english''') > 0 or strpos(s2, 'reader_rule_v1(null, ''english''') > 0 then")
  expect(code).toContain('if security.ielts_block_rules_v2(null) is distinct from security.ielts_block_rules_v1() then')
})

test('the rolled-back test: reused before the rule, read again after it, through the rule route', () => {
  for (const k of ["v := public.svc_ondemand_submit_v1(cand.pid, 'fields_v1', array[cand.evidence_id], null, null, null, 's2139 rolled-back test', 'fields-v1', null);",
    "perform security.reader_rule_set_v1('provider', p, 'english', 'every_band_patterns', val, 's2139 rolled-back test');",
    "'(2) the English field sha did not change'", "'(2) the fees field sha changed with an English rule'",
    "'(3) a provider rule change did not force a fresh read: %'", "'(2) another university reads the row too'", 'CF-DBTEST-PASSED s2139'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(code).toContain('comment on function security.ielts_block_rules_v2(uuid) is')
  expect(code).toContain('comment on function security.english_test_named_block_v2(text, text, uuid) is')
})
