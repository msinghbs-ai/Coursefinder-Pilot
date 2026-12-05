// Guards: CF-247 s1661 (COORD-20261206-186; C58): write validator v8: a receipt that the newest later pilot write receipt on the same row cites through corrects_event, follow_up_of or original_write_event is judged with that correction applied (its after keys, and its source_id, evidence and evidence_id where it carries them), recorded in checks.correction; a receipt's source is detail.source_id or else the source_id its own after writes, still required to exist; two qualification cases; changed only by exact replacements of the live s1660 definitions; receipts never changed; switches unchanged
// CF-247 s1661. supabase/migrations/20261213099700_cf247_s1661_validator_v8_corrected_receipts.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213099700_cf247_s1661_validator_v8_corrected_receipts.sql', 'utf8')
const S1635 = fs.readFileSync('supabase/migrations/20261213092000_cf247_s1635_validator_c62_c63.sql', 'utf8')
const S1649 = fs.readFileSync('supabase/migrations/20261213097000_cf247_s1649_validator_v6_c70.sql', 'utf8')
const S1660 = fs.readFileSync('supabase/migrations/20261213099000_cf247_s1660_validator_v7_quote_on_page.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s1661_validator_corrected_receipts.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const pairs = [...body.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map(m => ({ o: m[1], n: m[2] }))

test('checked against the live s1660 definitions first; switches off; nothing dropped or deleted; receipts never written to', () => {
  expect(M).toContain("<> '5c276d06feaf7c4b4aee8fb5ddeb1a28' then")
  expect(M).toContain("<> '4724f4d5e6cc0492bad2930e6e066aab' then")
  expect(M).toContain("key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0'")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validate_v1 as shipped by s1660/m)
  expect(M).toMatch(/^-- Retires: judging a corrected receipt without its correction/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/update pipeline\.admin_control_events|alter table|cron\.schedule|platform_toolset_settings \(|\bgrant\b/i)
})

test('each replacement takes out text an earlier definition holds, each required once; v8 labels', () => {
  expect(pairs.length).toBe(8)
  const src = S1635 + S1649 + S1660
  for (const p of pairs) expect(src.includes(p.o), p.o.slice(0, 80)).toBe(true)
  expect((body.match(/not found once'; end if;/g) || []).length).toBe(8)
  expect(pairs[0].n).toContain("'pilot-write-validator-v8 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page; s1661 corrections)'")
  expect(pairs[7].n).toBe("'pilot-write-validator-v8 (s1620 to s1661) + recovery-v1 (s1621)'")
})

test('(a) the newest later receipt on the same row that cites this one is applied to the receipt as read, and recorded', () => {
  const c = pairs[2].n
  expect(c).toContain("where x.id > p_event and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')")
  expect(c).toContain("and (x.detail->>'corrects_event' = p_event::text or x.detail->>'follow_up_of' = p_event::text or x.detail->>'original_write_event' = p_event::text)")
  expect(c).toContain("and coalesce(x.detail->>'row_id', x.detail->>'entity_id', '') = coalesce(e.detail->>'row_id', e.detail->>'entity_id', '')")
  expect(c).toContain("order by x.id desc limit 1;")
  expect(c).toContain("e.detail := jsonb_set(e.detail, '{after}', (e.detail->'after') || (v_cfx->'after'));")
  expect(c).toContain("e.detail := e.detail || jsonb_build_object('source_id', v_cfx->'source_id');")
  expect(c).toContain("e.detail := e.detail || jsonb_build_object('evidence', v_cfx->'evidence');")
  expect(c).toContain("v_checks := v_checks || jsonb_build_object('correction', jsonb_build_object('event', v_cfx_id, 'parts', to_jsonb(v_cfx_parts)));")
})

test('(b) the source is detail.source_id or else the source_id the receipt\'s own after writes; it must still exist', () => {
  expect(pairs[3].o).toBe("  v_src := nullif(e.detail->>'source_id', '');")
  expect(pairs[3].n).toContain("v_src := coalesce(nullif(e.detail->>'source_id', ''), case when jsonb_typeof(e.detail->'after') = 'object' then nullif(e.detail->'after'->>'source_id', '') end);")
  // the existence check that follows is untouched
  expect(S1635).toContain("elsif v_src !~ c_uuid or not exists (select 1 from pipeline.sources s where s.id = v_src::uuid) then v_checks := v_checks || jsonb_build_object('source', 'missing');")
})

test('(c) two qualification cases, and the integration fixture exercises live corrected and after-source receipts', () => {
  const q = pairs.slice(4).map(p => p.n).join('\n')
  expect(q).toContain("'case', 'corrected_receipt', 'event', e_old, 'expect', 'valid/matches'")
  expect(q).toContain("security.pilot_write_validator_qcase_v1('source_from_after', c_area, 'q_src_after',")
  expect(T).toContain("if (r->>'cases')::int < 41 then")
  expect(T).toContain("if n = 0 then raise exception 'T2.0")
  expect(T).toContain("if n = 0 then raise exception 'T3.0")
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1661/)
})
