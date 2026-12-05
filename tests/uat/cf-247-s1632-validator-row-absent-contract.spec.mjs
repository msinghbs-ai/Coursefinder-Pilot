// Guards: CF-247 s1632 (COORD-20261205-106 (3)(a); ruling C54 under C58): the write validator proves a removal receipt (after null, a before row) by the row being absent by the target's key_columns, with the parts absent_requires names; manual_locks is registered by its primary key and needs decision and reverse; a keyed table is read only for removals; a row still present is invalid, one written again is cannot_validate; recovery never restores a removed row; switches unchanged
// CF-247 s1632. supabase/migrations/20261213085500_cf247_s1632_validator_row_absent.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213085500_cf247_s1632_validator_row_absent.sql', 'utf8')
const S1631 = fs.readFileSync('supabase/migrations/20261213084500_cf247_s1631_validator_reads_receipt_source_correction.sql', 'utf8')
const S1620 = fs.readFileSync('supabase/migrations/20261213080000_cf247_s1620_pilot_write_validator_outcomes.sql', 'utf8')
const S1621 = fs.readFileSync('supabase/migrations/20261213081000_cf247_s1621_validator_recovery_qualification_harness.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const fnOf = (src, name) => {
  const i = src.indexOf(`create or replace function ${name}(`)
  expect(i, name).toBeGreaterThan(-1)
  return src.slice(i, src.indexOf('$function$;', src.indexOf('as $function$', i) + 14))
}
const val = fnOf(M, 'security.pilot_write_validate_v1')
const tgt = fnOf(M, 'security.pilot_write_receipt_target_v1')

test('checked against the live s1631, s1620 and s1621 definitions and the lock key first; nothing dropped or deleted', () => {
  expect(M).toContain("<> 'a81622586a5fabe84567eecfbbb3db9a' then")
  expect(M).toContain("<> '13c04852b3b5b2c91bace97ad795bb4d' then")
  expect(M).toContain("<> '7628fbe583d3a9e46311777cea008fb8' then")
  expect(M).toContain("is distinct from 'CREATE UNIQUE INDEX manual_locks_pkey ON pipeline.manual_locks USING btree (entity, entity_id, field)' then")
  expect(M).toContain("key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0'")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_receipt_target_v1 .* security\.pilot_write_validate_v1/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/(insert into|update|delete from) pipeline\.manual_locks/)
  expect(body).not.toMatch(/platform_toolset_settings \(|cron\.schedule|create table/)
  expect((body.match(/create or replace function/g) || []).length).toBe(2)
})

test('keyed targets: key_columns and absent_requires on this lane\'s targets table; manual_locks by its primary key needs decision and reverse', () => {
  expect(body).toContain("add column absent_requires text[] check (absent_requires is null or absent_requires <@ '{decision,reverse,evidence,source}'::text[]);")
  expect(body).toContain('check (absent_requires is null or key_columns is not null);')
  expect(body).toContain("values ('pipeline.manual_locks', 'entity_id', 'value', 'none', '{entity,entity_id,field}', '{decision,reverse}',")
})

test('the target of a removal is named by the key columns of before; a keyed table is never read for anything else', () => {
  expect(tgt).toContain("if jsonb_typeof(p_detail->'before') = 'object' and v_table is not null then")
  expect(tgt).toContain("not exists (select 1 from unnest(t.key_columns) c where coalesce(p_detail->'before'->>c, '') = '')")
  expect(tgt).toContain("return jsonb_build_object('table', t.table_name, 'kind', 'absent', 'field', v_field,")
  expect(tgt).toContain("if t.key_columns is not null then return jsonb_build_object('reason', 'key_target_not_removal'")
  const v1 = fnOf(S1620, 'security.pilot_write_receipt_target_v1')
  const back = tgt
    .replace(/    -- s1632 \(C54\)[\s\S]*?    end if;\n(?=    return jsonb_build_object\('reason', 'no_row_named', 'field', v_field\);)/, '')
    .replace(/  if t\.key_columns is not null then return jsonb_build_object\('reason', 'key_target_not_removal'.*\n/, '')
  expect(back).toBe(v1)
})

test('a removal: absent and complete is valid; a missing part is cannot_validate; present unchanged is invalid; present changed or written again is cannot_validate', () => {
  const order = ["v_reason := 'removal_not_validated'", "v_reason := 'removal_evidence_' || v_ev", "v_reason := 'removal_source_missing'",
    "v_reason := 'row_set_again'", "v_reason := 'row_written_again_by_newer_receipt'", "v_reason := 'row_still_present'",
    "v_reason := 'receipt_incomplete'", "v_reason := 'row_absent'"]
    .map(c => { const k = val.indexOf(c); expect(k, c).toBeGreaterThan(-1); return k })
  expect([...order].sort((a, b) => a - b)).toEqual(order)
  expect(val).toContain("if 'decision' = any (t.absent_requires) and coalesce(e.detail->>'decision', '') = '' then v_missing := v_missing || 'decision'::text; end if;")
  expect(val).toContain("if 'reverse' = any (t.absent_requires) and coalesce(e.detail->>'reverse', '') = '' then v_missing := v_missing || 'reverse'::text; end if;")
  expect(val).toContain("execute format('select to_jsonb(x) from %s x where %s', t.table_name::regclass, v_where) into v_row using tg->'key';")
  expect(val).toContain("format('x.%I = ($1->>%L)::%s', c, c, format_type(a.atttypid, a.atttypmod))")
  expect(val).toContain("jsonb_build_object('absent', jsonb_build_object('key', tg->'key', 'row', case when v_row is null then 'absent' else 'present' end))")
})

test('every other receipt is validated exactly as in s1631', () => {
  const v3 = fnOf(S1631, 'security.pilot_write_validate_v1')
  const start = val.indexOf("    if tg->>'kind' = 'absent' then\n")
  const end = val.indexOf("    elsif t.kind = 'queue' then\n")
  expect(start).toBeGreaterThan(-1)
  const back = (val.slice(0, start) + "    if t.kind = 'queue' then\n" + val.slice(end + "    elsif t.kind = 'queue' then\n".length))
    .replace("  v_where text; v_kcols integer;\n", '')
    .replace("'pilot-write-validator-v4 (s1620, C58; s1631 source correction; s1632 row absent)'", "'pilot-write-validator-v3 (s1620, C58; s1631 source correction)'")
  expect(back).toBe(v3)
})

test('recovery never acts on a removal: none of its reasons is on recovery\'s list; execute stays owner only', () => {
  const rec = fnOf(S1621, 'security.pilot_write_recover_v1')
  const list = rec.match(/o\.reason not in \(([^)]*)\)/)[1]
  for (const r of ['removal_not_validated', 'removal_evidence_', 'removal_source_missing', 'row_set_again', 'row_written_again_by_newer_receipt', 'row_still_present', 'row_absent']) {
    expect(list).not.toContain(r)
  }
  expect(body).toContain('revoke all on function security.pilot_write_receipt_target_v1(jsonb, text, text), security.pilot_write_validate_v1(bigint, integer, boolean)\n  from public, anon, authenticated, service_role;')
  expect(body).not.toMatch(/\bgrant\b/i)
})
