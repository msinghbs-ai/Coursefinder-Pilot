// Guards: CF-247 s1660 (COORD-20261205-181; C58): write validator v7: a receipt whose action is in its target's quote_proof_actions (course_entry_requirements: aer_policy_row_write, d40_entry_row_value_from_quote) passes the machine check only when the row's quote is found, whitespace and case normalised, in the latest page_text_v1 reading of the row's own evidence; no quote or no page text is cannot_validate, a truncated text without the quote is cannot_validate, a whole text without it is invalid; changed only by exact replacements of the live s1649 definitions; switches unchanged
// CF-247 s1660. supabase/migrations/20261213099000_cf247_s1660_validator_v7_quote_on_page.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213099000_cf247_s1660_validator_v7_quote_on_page.sql', 'utf8')
const S1635 = fs.readFileSync('supabase/migrations/20261213092000_cf247_s1635_validator_c62_c63.sql', 'utf8')
const S1649 = fs.readFileSync('supabase/migrations/20261213097000_cf247_s1649_validator_v6_c70.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s1660_validator_quote_on_page.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const pairs = [...body.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map(m => ({ o: m[1], n: m[2] }))

test('checked against the live s1649 definitions first; switches off; nothing dropped or deleted; no job, setting or table', () => {
  expect(M).toContain("<> '1a993d51d4504ce865478327d1a3900a' then")
  expect(M).toContain("<> '5ce47bf3269d4a5d6e7429af2788ad33' then")
  expect(M).toContain("key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0'")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validate_v1 as shipped by s1649/m)
  expect(M).toMatch(/^-- Retires: the Layer 4 decision as the only machine check for AER policy rows\./m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/cron\.schedule|insert into pipeline\.platform_toolset_settings|create table|update pipeline\.platform_toolset_settings|\bgrant\b/i)
  expect(body).not.toMatch(/(insert into|update|delete from) pipeline\.reader_job_results/)
})

test('each replacement takes out text the s1649 (or s1635) definitions hold, required once; v7 labels', () => {
  expect(pairs.length).toBe(3)
  expect(S1649.includes(pairs[0].o) || S1649.includes(pairs[0].o.replace('v6', 'v6'))).toBe(true)
  expect(S1635.includes(pairs[1].o)).toBe(true)
  expect(S1649.includes(pairs[2].o)).toBe(true)
  expect((body.match(/not found once'; end if;/g) || []).length).toBe(3)
  expect(pairs[0].n).toContain("'pilot-write-validator-v7 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page)'")
  expect(pairs[2].n).toBe("'pilot-write-validator-v7 (s1620 to s1660) + recovery-v1 (s1621)'")
})

test('the quote check reads the row\'s own evidence page text and decides pass, cannot_validate or invalid', () => {
  const c = pairs[1].n
  expect(c).toContain("elsif t.machine_check = 'review_item_decided' and e.action = any (t.quote_proof_actions) then")
  expect(c).toContain("v_pev := nullif(v_row->>'evidence_id', '');")
  expect(c).toContain("where r.evidence_id = v_pev::uuid and r.route = 'page_text_v1' and r.status = 'ok' order by r.recorded_at desc limit 1;")
  expect(c).toContain("position(lower(regexp_replace(btrim(v_row->>'quote'), '\\s+', ' ', 'g')) in lower(regexp_replace(v_x->>'text', '\\s+', ' ', 'g'))) > 0")
  expect(c).toContain("jsonb_build_object('machine_check', 'quote_on_stored_page')")
  expect(c).toContain("jsonb_build_object('machine_check', 'page_text_missing')")
  expect(c).toContain("jsonb_build_object('machine_check', 'page_text_truncated')")
  expect(c).toContain("jsonb_build_object('machine_check', 'quote_not_on_page');\n        v_state := 'invalid'; v_reason := 'machine_check_failed';")
  // the withdrawal branch it is placed before stays as it was
  expect(c.trimEnd().endsWith("elsif t.machine_check = 'review_item_decided' and e.action = any (t.own_proof_actions) and cardinality(v_keys) = 1 and v_exp -> v_keys[1] = 'null'::jsonb then")).toBe(true)
  expect(body).toContain("set quote_proof_actions = array['aer_policy_row_write', 'd40_entry_row_value_from_quote']")
  expect(body).toContain('comment on column pipeline.pilot_write_validator_targets.quote_proof_actions is')
})

test('the integration fixture proves pass on live receipts and invalid on a quote not on its page, inside one rolled-back transaction', () => {
  expect(T).toContain("r := security.pilot_write_validator_qualify_v1(null);")
  expect(T).toContain("if n = 0 then raise exception 'T2.0")
  expect(T).toContain("is distinct from 'invalid/machine_check_failed' or v->'checks'->>'machine_check' is distinct from 'quote_not_on_page' then")
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1660/)
})
