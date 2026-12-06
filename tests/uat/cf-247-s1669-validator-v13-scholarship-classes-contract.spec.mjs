// Guards: CF-247 s1669 (COORD-20261206-227; SCH-20261206-006, -007; C58; D62): write validator v13: a held value-only scholarship write (open publication hold, not published) is validated for value and evidence, not publishability (held_value_only); a row-named reconciliation with writes_row false and before equal to after is cannot_validate not_a_row_write; scholarship consumers are read back by stable key through public.website_v3_scholarship and api.zoho_scholarship_lookup_v1 (published shows on both, unpublished on neither), readback_unavailable only without a usable answer; pipeline.scholarship_publication_holds is a registered target; no state or constraint changed; exact replacements of the live s1668 definitions; switches unchanged
// CF-247 s1669. supabase/migrations/20261213110500_cf247_s1669_validator_v13_scholarship_classes.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const F = '20261213110500_cf247_s1669_validator_v13_scholarship_classes'
const M = fs.readFileSync(`supabase/migrations/${F}.sql`, 'utf8')
const PRIOR = fs.readdirSync('supabase/migrations')
  .filter(f => /_cf247_s16\d\d_.*validator/.test(f) && f < `${F}.sql`)
  .map(f => fs.readFileSync(`supabase/migrations/${f}`, 'utf8')).join('\n')
const T = fs.readFileSync('supabase/tests/s1669_validator_scholarship_classes.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const pairs = [...body.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map(m => ({ o: m[1], n: m[2] }))

test('checked against the live definitions first; switches off; nothing dropped or deleted; no constraint or setting changed', () => {
  expect(M).toContain("<> '924e0db326f080b9f3293fc5d41eda61' then")
  expect(M).toContain("<> '5a5701761624b5308d423b7bd51f95a4' then")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validate_v1 as shipped by s1668/m)
  expect(M).toMatch(/^-- Retires: machine_check_failed for held value-only scholarship writes/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate|update)\b/im)
  expect(body).not.toMatch(/\bconstraint\b|alter table|cron\.schedule|\bgrant\b|platform_toolset_settings \(/i)
})

test('(d) the holds table is registered once as a value target with no consumer', () => {
  expect(body).toContain("values ('pipeline.scholarship_publication_holds', 'value', 'scholarship_id', array['scholarship_id'], 'none',")
  expect(body).toContain('on conflict (table_name) do nothing;')
})

test('five exact replacements of earlier text, each required once; v13 labels', () => {
  expect(pairs.length).toBe(5)
  for (const p of pairs) expect(PRIOR.includes(p.o), p.o.slice(0, 80)).toBe(true)
  expect((body.match(/not found once'; end if;/g) || []).length).toBe(5)
  expect(pairs[0].n).toContain("'pilot-write-validator-v13 (s1620, C58;")
  expect(pairs[4].n).toBe("'pilot-write-validator-v13 (s1620 to s1669) + recovery-v1 (s1621)'")
})

test('(b) not_a_row_write for a row-named reconciliation that writes nothing', () => {
  expect(pairs[1].n).toContain("e.detail->>'writes_row' = 'false' and jsonb_typeof(e.detail->'before') = 'object' and e.detail->'before' = e.detail->'after'")
  expect(pairs[1].n).toContain("tg := tg || jsonb_build_object('reason', 'not_a_row_write');")
})

test('(a) held_value_only needs an open hold and an unpublished award; otherwise publishability still decides', () => {
  const c = pairs[2].n
  expect(c).toContain("coalesce(v_row->>'publication_status', '') <> 'published'")
  expect(c).toContain('h.released_at is null')
  expect(c).toContain("jsonb_build_object('machine_check', 'held_value_only')")
  expect(c).toContain("elsif not coalesce(w.publishable, false) then v_state := 'invalid'; v_reason := 'machine_check_failed'; end if;")
})

test('(c) stable-key read-back on both consumers, read only', () => {
  const c = pairs[3].n
  expect(c).toContain("public.website_v3_scholarship(v_row->>'stable_key')")
  expect(c).toContain("api.zoho_scholarship_lookup_v1(v_row->>'stable_key')")
  expect(c).toContain("v_reason := 'consumer_not_showing'")
  expect(c).toContain("v_reason := 'consumer_still_carries'")
  expect(c).toContain("v_reason := 'readback_unavailable'")
  expect(c).toContain("'reason', 'consumer_readback_budget'")
})

test('the integration fixture proves all four on the live receipts', () => {
  for (const s of ["'cannot_validate/not_a_row_write'", 'T3.1 99642 still readback_unavailable', "'held_value_only'", 'T5.1 99645 still target_not_registered']) expect(T).toContain(s)
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1669/)
})
