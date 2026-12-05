// Guards: CF-247 s1635 (COORD-20261205-109 (2), (3); rulings C62, C63 under C58): a machine description withdrawal validates on its own proof with no Layer 4 decision; a control-row target takes evidence and source from the target row (or the before row of a removal, the evidence artifact's source when the row has none) and its receipt needs decision and reverse, with failures recovery never acts on; page_rejections registered by (course_id, url); the qualification pack gains five removal cases; switches unchanged
// CF-247 s1635. supabase/migrations/20261213092000_cf247_s1635_validator_c62_c63.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213092000_cf247_s1635_validator_c62_c63.sql', 'utf8')
const S1632 = fs.readFileSync('supabase/migrations/20261213085500_cf247_s1632_validator_row_absent.sql', 'utf8')
const S1621 = fs.readFileSync('supabase/migrations/20261213081000_cf247_s1621_validator_recovery_qualification_harness.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const fnOf = (src, name) => {
  const i = src.indexOf(`create or replace function ${name}(`)
  expect(i, name).toBeGreaterThan(-1)
  return src.slice(i, src.indexOf('$function$;', src.indexOf('as $function$', i) + 14))
}
const val = fnOf(M, 'security.pilot_write_validate_v1')
const qual = fnOf(M, 'security.pilot_write_validator_qualify_v1')

test('checked against the live s1632, s1621 and s1633 state first; switches off; nothing dropped or deleted', () => {
  expect(M).toContain("<> '227a63d50fe37ee5fe8cb5d1332e1a8e' then")
  expect(M).toContain("<> 'c5d7177a2b7e2811838b15031405e187' then")
  expect(M).toContain("<> '01d06e2be8e145bf7f91d33ef26c09f7' then")
  expect(M).toContain("where table_name = 'pipeline.locked_field_updates') then")
  expect(M).toContain("is distinct from 'CREATE UNIQUE INDEX page_rejections_pkey ON pipeline.page_rejections USING btree (course_id, url)' then")
  expect(M).toContain("key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0'")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validate_v1 .* security\.pilot_write_validator_qualify_v1/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/(insert into|update|delete from) pipeline\.(page_rejections|locked_field_updates|manual_locks)\b/)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings \(/)
  expect((body.match(/create or replace function/g) || []).length).toBe(2)
})

test('C62: a listed withdrawal action with the compared field withdrawn passes the machine check on its own proof', () => {
  expect(val).toContain("elsif t.machine_check = 'review_item_decided' and e.action = any (t.own_proof_actions) and cardinality(v_keys) = 1 and v_exp -> v_keys[1] = 'null'::jsonb then")
  expect(val).toContain("v_checks := v_checks || jsonb_build_object('machine_check', 'withdrawal_own_proof');")
  expect(val.indexOf("'withdrawal_own_proof'")).toBeLessThan(val.indexOf("v_ri := coalesce(nullif(e.detail->>'review_item_id'"))
  expect(body).toContain("update pipeline.pilot_write_validator_targets set own_proof_actions = '{course_description_machine_withdraw_v1}'\n where table_name = 'catalogue.courses';")
})

test('C63: a control row takes evidence and source from the row (before row for a removal) and needs decision and reverse; its failures are not recovery reasons', () => {
  expect(val).toContain("v_prow := e.detail->'before';")
  expect(val).toContain('v_prow := v_row;')
  expect(val).toContain("v_pev := nullif(v_prow->>t.row_evidence_column, '');")
  expect(val).toContain("v_src := case when t.row_source_column is not null then nullif(v_prow->>t.row_source_column, '')")
  expect(val).toContain("when v_pev ~ c_uuid then (select a.source_id::text from pipeline.evidence_artifacts a where a.id = v_pev::uuid) end;")
  expect(val).toContain("if 'decision' = any (t.receipt_requires) and coalesce(e.detail->>'decision', '') = '' then v_missing := v_missing || 'decision'::text; end if;")
  expect(val).toContain("if 'reverse' = any (t.receipt_requires) and coalesce(e.detail->>'reverse', '') = '' then v_missing := v_missing || 'reverse'::text; end if;")
  expect(val).toContain("v_reason := case when t.proof_from_row then 'row_evidence_' else 'evidence_' end || v_ev;")
  expect(val).toContain("v_reason := case when t.proof_from_row then 'row_source_missing' else 'source_missing' end;")
  const rec = fnOf(S1621, 'security.pilot_write_recover_v1')
  const list = rec.match(/o\.reason not in \(([^)]*)\)/)[1]
  expect(list).not.toContain('row_evidence_')
  expect(list).not.toContain('row_source_missing')
  expect(body).toContain("set proof_from_row = true, row_evidence_column = 'evidence_id', row_source_column = 'source_id', receipt_requires = '{decision,reverse}',")
  expect(body).toContain('check (not proof_from_row or row_evidence_column is not null);')
})

test('page_rejections: removals by (course_id, url), evidence from the row and source from that evidence artifact', () => {
  expect(body).toContain("values ('pipeline.page_rejections', 'course_id', 'value', 'none', '{course_id,url}', '{decision,reverse,evidence,source}',\n        true, 'evidence_id', null, '{decision,reverse}',")
})

test('the qualification pack gains five removal cases on an empty keyed fixture table', () => {
  for (const c of ["'removal_absent'", "'removal_still_present'", "'removal_set_again'", "'removal_without_reverse'", "'keyed_target_not_removal'"]) expect(qual).toContain(c)
  for (const x of ["'valid/row_absent'", "'invalid/row_still_present'", "'cannot_validate/row_set_again'", "'cannot_validate/receipt_incomplete'", "'cannot_validate/key_target_not_removal'"]) expect(qual).toContain(x)
  expect(qual).toContain("if exists (select 1 from pipeline.pilot_write_validator_key_fixtures) then raise exception 's1635: key fixture rows survived the qualification'; end if;")
  expect(qual.indexOf("'removal_absent'")).toBeLessThan(qual.indexOf("raise exception using errcode = 'CFQ21'"))
  expect(body).toContain("comment on table pipeline.pilot_write_validator_key_fixtures is")
  expect(body).toContain('revoke all on pipeline.pilot_write_validator_key_fixtures from public, anon, authenticated, service_role;')
  expect(body).toContain("values ('pipeline.pilot_write_validator_key_fixtures', 'k1', 'value', 'none', '{k1,k2}', '{decision,reverse}',")
})

test('outside C62 and C63 the validator is the s1632 code; execute stays owner only', () => {
  const v4 = fnOf(S1632, 'security.pilot_write_validate_v1')
  let back = val
    .replace("'pilot-write-validator-v5 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63)'", "'pilot-write-validator-v4 (s1620, C58; s1631 source correction; s1632 row absent)'")
    .replace('  v_prow jsonb; v_pev text;\n', '')
    .replace(/        if v_state is null and t\.proof_from_row then\n[\s\S]*?\n        end if;\n(?=        if v_state is null then\n)/, '')
    .replace(/  if v_state is null and t\.proof_from_row and v_row is not null then\n[\s\S]*?\n  end if;\n(?=  if v_state is null then\n    -- the keys compared)/, '')
    .replace("v_reason := case when t.proof_from_row then 'row_evidence_' else 'evidence_' end || v_ev;", "v_reason := 'evidence_' || v_ev;")
    .replace("v_reason := case when t.proof_from_row then 'row_source_missing' else 'source_missing' end;", "v_reason := 'source_missing';")
    .replace(/    elsif t\.machine_check = 'review_item_decided' and e\.action = any \(t\.own_proof_actions\)[^\n]*\n      -- s1635 \(C62\)[^\n]*\n      v_checks := v_checks \|\| jsonb_build_object\('machine_check', 'withdrawal_own_proof'\);\n/, '')
  expect(back).toBe(v4)
  expect(body).toContain('revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)\n  from public, anon, authenticated, service_role;')
  expect(body).not.toMatch(/\bgrant\b/i)
})
