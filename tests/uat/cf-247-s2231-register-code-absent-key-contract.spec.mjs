// Guards: CF-247 s2231 Identity-RegisterCodeAbsentKey (COORD-S1 release 389 §2): the rule key all.register_code_absent_patterns is registered key first with its label and description and no value, read by nothing until s2224 is live, so #2629 goes live with the "no register code" refusal already configurable; RULE 0 §2, §4 and §5.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2231_register_code_absent_key.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const sql = fs.readFileSync('supabase/migrations/20261217229655_cf247_s2231_register_code_absent_key.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2231_register_code_absent_key.sql', 'utf8')
const KEY = /values \('all', 'register_code_absent_patterns', '((?:[^']|'')+)',\s*'((?:[^']|'')+)',\s*'regex_list', null, 0, 'patterns', 'security\.course_identity_v2 \(s2224\)', true, 53, '((?:[^']|'')+)'\)\s*on conflict do nothing;/

test('housekeeping header; one key row, no value, nothing else; nothing dropped, deleted or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: nothing/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toMatch(/^-- Guards: tests\/uat\/cf-247-s2231-register-code-absent-key-contract\.spec\.mjs/m)
  expect(body.match(/insert into /gi)).toHaveLength(1)
  expect(body).toMatch(/insert into pipeline\.reader_rule_keys \(field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref\)/)
  expect(body).toMatch(KEY)
  expect(body).not.toMatch(/reader_rule_set_v1\(|reader_rule_apply_v1\(|insert into pipeline\.reader_rules\b|update\s+pipeline\./i)
  expect(body).not.toMatch(/create or replace function|create\s+(temp|table|index|view|trigger)|alter\s+table/i)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+|\btruncate\b/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.(schedule|unschedule|alter_job)|platform_toolset_settings/)
})

test('the row is #2629\'s row byte for byte (label and help), so its own registration is a no-op; no catalogue value', () => {
  const m = body.match(KEY)
  const [label, help] = [m[1], m[2]].map((s) => s.replaceAll("''", "'"))
  expect(crypto.createHash('md5').update(label + '|' + help).digest('hex')).toBe('61cc68ac2c773fa5441978eb2974ee28')
  expect(dbt).toContain("'61cc68ac2c773fa5441978eb2974ee28'")
  // RULE 0 §5: no university, address, course code, pattern or amount
  expect(body).not.toMatch(/https?:|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-|\$\d/i)
  expect(body).not.toMatch(/\b(ANU|Southern Cross|Australian National)\b/)
})

test('guarded and post-checked: no value at any scope, nothing reads it before s2224, controls unchanged', () => {
  expect(body).toMatch(/do \$guard\$[\s\S]*pipeline\.reader_rules r[\s\S]*pipeline\.reader_rules_country r[\s\S]*end \$guard\$/)
  expect(body).toMatch(/do \$post\$[\s\S]*the key is not registered as written[\s\S]*more than the one key moved[\s\S]*a value was written[\s\S]*a function reads the key before s2224 is live[\s\S]*the validator qualified set moved[\s\S]*the D74 build key moved[\s\S]*the active jobs moved[\s\S]*end \$post\$/)
})

test('the rolled-back test covers registration, no reading, the configuration route and controls, and ends with the marker', () => {
  for (const k of ['(A)', '(B)', '(C)', '(D)', 'CF-DBTEST-PASSED s2231',
                   "perform security.reader_rule_set_v1('provider', v_prov, 'all', 'register_code_absent_patterns',",
                   "security.reader_rule_v1(null, 'all', 'register_code_absent_patterns'"])
    expect(dbt).toContain(k)
  expect(dbt).not.toMatch(/create\s+temp|create\s+table/i)
})
