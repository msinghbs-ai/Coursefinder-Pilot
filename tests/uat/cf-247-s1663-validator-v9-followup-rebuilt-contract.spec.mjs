// Guards: CF-247 s1663 (ruling C82; C70 a; C58): write validator v9: for the no-revision delivery proof, a receipt that cites original_write_event, follow_up_of or corrects_event is judged for stored_rebuilt against the latest earlier write it cites (recorded in checks.rebuilt_against), a receipt citing none against its own time; both consumers must still show the row; changed only by exact replacements of the live s1661 definitions; switches unchanged
// CF-247 s1663. supabase/migrations/20261213102500_cf247_s1663_validator_v9_followup_rebuilt.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213102500_cf247_s1663_validator_v9_followup_rebuilt.sql', 'utf8')
const S1649 = fs.readFileSync('supabase/migrations/20261213097000_cf247_s1649_validator_v6_c70.sql', 'utf8')
const S1661 = fs.readFileSync('supabase/migrations/20261213099700_cf247_s1661_validator_v8_corrected_receipts.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s1663_validator_followup_rebuilt.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const pairs = [...body.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map(m => ({ o: m[1], n: m[2] }))

test('checked against the live s1661 definitions first; switches off; nothing dropped or deleted', () => {
  expect(M).toContain("<> 'cfc819a9f954f208cafa713aaca9bcf0' then")
  expect(M).toContain("<> 'f13443b59f163010ae85a3bb8a5630b4' then")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validate_v1 as shipped by s1661/m)
  expect(M).toMatch(/^-- Retires: judging a follow-up receipt's delivery against its own time\./m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/update pipeline\.admin_control_events|alter table|cron\.schedule|platform_toolset_settings \(|\bgrant\b/i)
})

test('four exact replacements of earlier text, each required once; v9 labels', () => {
  expect(pairs.length).toBe(4)
  for (const p of pairs) expect((S1649 + S1661).includes(p.o), p.o.slice(0, 80)).toBe(true)
  expect((body.match(/not found once'; end if;/g) || []).length).toBe(4)
  expect(pairs[3].n).toBe("'pilot-write-validator-v9 (s1620 to s1663) + recovery-v1 (s1621)'")
})

test('stored_rebuilt is judged against the latest earlier cited write, else the receipt\'s own time', () => {
  const c = pairs[2].n
  expect(c).toContain("where x.id < p_event")
  expect(c).toContain("(e.detail->>'original_write_event')::bigint")
  expect(c).toContain("(e.detail->>'follow_up_of')::bigint")
  expect(c).toContain("(e.detail->>'corrects_event')::bigint")
  expect(c).toContain("order by x.created_at desc, x.id desc limit 1;")
  expect(c).toContain("v_checks := v_checks || jsonb_build_object('rebuilt_against', jsonb_build_object('event', v_wrote_ev, 'at', v_wrote_at));")
  expect(c).toContain("v_wrote_at := e.created_at;")
  expect(c).toContain("(v_cons->>'website_stored_at')::timestamptz >= v_wrote_at)")
  expect(c).toContain("(v_cons->>'zoho_stored_at')::timestamptz >= v_wrote_at));")
  expect(c).not.toContain('>= e.created_at')
})

test('the integration fixture proves the rule on live follow-up receipts', () => {
  expect(T).toContain("r := security.pilot_write_validator_qualify_v1(null);")
  expect(T).toContain("if n = 0 then raise exception 'T2.0")
  expect(T).toContain("if v->'checks'->>'stored_rebuilt' is distinct from 'true' then")
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1663/)
})
