// Guards: CF-247 s2237 EntryClause-OwnFeeLineKey (COORD-S1 release 409 §1, approved by name under item 2): the Admit now entry clause proofs refuse a fee line through their own rule key aer.clause_fee_line_patterns (no value: FEE_LINE_RULE_NOT_SET) and no longer read the fee reader's fees.currency_patterns; the locator and the writer are unchanged; RULE 0 §5.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2237_entry_clause_own_fee_line_key.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229832_cf247_s2237_entry_clause_own_fee_line_key.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2237_entry_clause_own_fee_line_key.sql', 'utf8')
const i = body.indexOf('create or replace function security.admit_now_entry_clause_proofs_v1(')
const proofs = i < 0 ? '' : body.slice(i, body.indexOf('$p$;', i))

test('housekeeping header, pre-flight on the live proofs, grants, read-back; nothing dropped, deleted or temporary; no catalogue value', () => {
  expect(proofs).toBeTruthy()
  expect(sql).toMatch(/^-- Replaces: the read of fees\.currency_patterns inside security\.admit_now_entry_clause_proofs_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toContain("is distinct from '9895be1a3cf9c88b3abf96ba87db7c6e' then")
  expect(body).toContain("is distinct from '06a10b2dccd727a4ab2219f35b6f0a7f' then")
  expect(body).toMatch(/do \$rb\$[\s\S]*s2237 read-back[\s\S]*end \$rb\$/)
  expect(body).toContain('revoke all on function security.admit_now_entry_clause_proofs_v1(uuid[]) from public, anon, authenticated;')
  expect(body).toContain('grant execute on function security.admit_now_entry_clause_proofs_v1(uuid[]) to service_role;')
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|alter\s+table|create\s+table|\bupdate\s+catalogue\./i)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\//i)
  expect(body).not.toMatch(/insert into pipeline\.reader_rules\b/)
  expect(body).not.toContain('create or replace function security.entry_clause_locate_v1(')
  expect(body).not.toContain('create or replace function security.admit_now_entry_clause_v1(')
})

test('the proofs read their own key, used only to refuse; no value holds FEE_LINE_RULE_NOT_SET before the locator', () => {
  expect(body).toMatch(/insert into pipeline\.reader_rule_keys[\s\S]*\('aer', 'clause_fee_line_patterns'[\s\S]*'regex_list', null, 0/)
  expect(proofs.replace(/^\s*--.*$/gm, '')).not.toContain("'fees', 'currency_patterns'")
  expect(proofs).toContain("v_fee := security.reader_rule_v1(r.pid, 'aer', 'clause_fee_line_patterns', null);")
  expect(proofs).toContain("v_reason := 'FEE_LINE_RULE_NOT_SET';")
  expect(proofs).toContain("v_fee := (select jsonb_agg('fee_line=' || x) from jsonb_array_elements_text(v_fee) x where btrim(x) <> '');")
  expect(proofs).toMatch(/security\.entry_clause_locate_v1\(v_out->>'text', v_out->'headings', v_out->'links',[\s\S]*?v_fee,\s+security\.reader_rule_v1\(r\.pid, 'aer', 'clause_footnote_mark_patterns', null\)\)/)
  expect(body).toContain("like '%''fees'', ''currency_patterns''%' then")
  expect(dbt).toContain("'s2237 (A): with no value a course was verified or reached the locator: %'")
  expect(dbt).toContain("'s2237 (B): the fee reader''s key changed'")
})
