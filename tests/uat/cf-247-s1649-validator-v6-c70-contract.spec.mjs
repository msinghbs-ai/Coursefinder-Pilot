// Guards: CF-247 s1649 (COORD-20261205-169; ruling C70 under C58): write validator v6: a pilot course write with no refresh revision since the receipt proves delivery by the stored consumer items rebuilt at or after the write plus v3 showing (a pending revision still waits); a receipt setting its row to a target's status_off_values validates when v3 does not admit the row and the stored items equal the live builders; a status_keys column set later by a newer receipted write to the row's current value is released, never the receipt's own field; two qualification cases; changed only by exact replacements of the live s1635 definitions; switches unchanged
// CF-247 s1649. supabase/migrations/20261213097000_cf247_s1649_validator_v6_c70.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213097000_cf247_s1649_validator_v6_c70.sql', 'utf8')
const S1635 = fs.readFileSync('supabase/migrations/20261213092000_cf247_s1635_validator_c62_c63.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s1649_validator_c70.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
// each replacement: the text taken out (o) and the text put in (n), in order
const pairs = [...body.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map(m => ({ o: m[1], n: m[2] }))

test('checked against the live s1635 definitions first; switches off; nothing dropped or deleted; no job, setting or table', () => {
  expect(M).toContain("<> 'af883f5b189af47dcd9b4ba8cc766c50' then")
  expect(M).toContain("<> '829640dca9eefcc00a5c1b90efced440' then")
  expect(M).toContain("key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0'")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validate_v1 as shipped by s1635 .*$/m)
  expect(M).toMatch(/^-- Retires: the refresh-revision-only delivery proof/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/cron\.schedule|insert into pipeline\.platform_toolset_settings|create table/i)
  expect(body).not.toMatch(/update pipeline\.platform_toolset_settings/)
  expect(body).not.toMatch(/\bgrant\b/i)
  expect(body).toContain('revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)')
})

test('every replacement takes out text that is in the s1635 definitions, and each is required to be found exactly once', () => {
  expect(pairs.length).toBe(8)
  for (const p of pairs) expect(S1635.includes(p.o), p.o.slice(0, 80)).toBe(true)
  expect((body.match(/\) \/ length\(o\) <> 1 then raise exception/g) || []).length).toBe(8)
  expect((body.match(/execute d;/g) || []).length).toBe(2)
})

test('C70 (a): no refresh revision since the receipt: stored items rebuilt at or after the write, plus v3 showing; a pending revision still waits', () => {
  const c = pairs[3].n
  expect(c).toContain('v_rr_any := v_rr_ack or exists (select 1 from pipeline.refresh_revisions r where r.course_id = v_course::uuid and r.requested_at >= e.created_at);')
  expect(c).toContain("if not coalesce(v_off, false) and not v_rr_ack and v_rr_any then")
  expect(c).toContain("v_reason := 'refresh_not_acknowledged';")
  expect(c).toContain("when v_rr_ack then 'acknowledged' else 'no_revision' end")
  expect(c).toContain("(coalesce(v_cons->>'website', '') = 'not_published' or (v_cons->>'website_stored_at')::timestamptz >= e.created_at)")
  expect(c).toContain("(coalesce(v_cons->>'zoho', '') = 'not_in_scope' or (v_cons->>'zoho_stored_at')::timestamptz >= e.created_at)")
  expect(c).toContain("v_ok := v_ok and coalesce((v_checks->>'stored_rebuilt')::boolean, false);")
  expect(c).toContain("v_ok := v_ok and (v_x->>'class' = 'showing' or v_x->>'reason' = 'course_not_served');")
  // the read-back budget still defers, never passes without the read-back
  expect(c).toContain("return jsonb_build_object('ok', true, 'deferred', true, 'event', p_event, 'reason', 'consumer_readback_budget');")
})

test('C70 (b): a withdrawal validates when v3 does not admit the row and the stored items equal the live builders', () => {
  const c = pairs[3].n
  expect(c).toContain("v_off := cardinality(t.status_off_values) > 0 and (e.detail->'after'->>'status') = any (t.status_off_values)")
  expect(c).toContain("and (v_row->>'status') = any (t.status_off_values);")
  expect(c).toContain("v_ok := v_ok and (v_x->>'class' = 'not_admitted' or v_x->>'reason' = 'course_not_served');")
  expect(c).toContain("v_missing := v_missing || 'consumer_withdrawn'::text; v_state := 'cannot_validate'; v_reason := 'consumer_still_carries';")
  expect(body).toContain("status_off_values = array['inactive', 'superseded'] where table_name = 'catalogue.course_fees';")
  expect(body).toContain("status_off_values = array['inactive', 'withdrawn'] where table_name = 'catalogue.course_intakes';")
})

test('C70 (c): only a status key, set later by a newer receipted write to the row value, is released; never the receipt\'s own field', () => {
  const c = pairs[2].n
  expect(c).toContain("if cardinality(v_bad) > 0 and cardinality(t.status_keys) > 0 then")
  expect(c).toContain("where x.id > p_event and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')")
  expect(c).toContain("and jsonb_typeof(x.detail->'after') = 'object' and (x.detail->'after') ? k and (x.detail->'after'->k) = (v_row->k)")
  expect(c).toContain("where k = any (t.status_keys) and k is distinct from tg->>'field') z")
  expect(c).toContain("v_checks := v_checks || jsonb_build_object('owned', jsonb_build_object('released', to_jsonb(v_rel), 'by', v_relby));")
  expect(body).toContain("set status_keys = array['publication_status', 'lifecycle_status'] where table_name = 'catalogue.courses';")
  expect(body).toContain("comment on column pipeline.pilot_write_validator_targets.status_keys is")
  expect(body).toContain("comment on column pipeline.pilot_write_validator_targets.status_off_values is")
})

test('the qualification pack gains the two C70 (c) cases and the version labels move to v6; the integration fixture covers (a) and (b) on live receipts', () => {
  const q = pairs.slice(4).map(p => p.n).join('\n')
  expect(q).toContain("'case', 'owned_status_released', 'event', e_old, 'expect', 'valid/matches'")
  expect(q).toContain("security.pilot_write_validator_qcase_v1('owned_status_not_released', c_area, 'q_owned_alone',")
  expect(q).toContain("'pilot-write-validator-v6 (s1620 to s1649) + recovery-v1 (s1621)'")
  expect(pairs[0].n).toContain("'pilot-write-validator-v6 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70)'")
  expect(T).toContain("r := security.pilot_write_validator_qualify_v1(null);")
  expect(T).toContain("if n = 0 then raise exception 'T2.0")
  expect(T).toContain("if n = 0 then raise exception 'T3.0")
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1649/)
})
