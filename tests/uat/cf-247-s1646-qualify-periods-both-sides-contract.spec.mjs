// Guards: CF-247 s1646 (COORD-20261205-165 (2), DEVC-20261205-030): when a mapping declares its teaching periods, qualification filters both the mapping's intakes and the pilot's or baseline's intakes by the same periods (months for month comparisons, period names for label comparisons); without declared periods both sides are whole sets
// CF-247 s1646. supabase/migrations/20261213095500_cf247_s1646_qualify_periods_both_sides.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213095500_cf247_s1646_qualify_periods_both_sides.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1646/periods-tests.sql', 'utf8')

test('governance: live v2 checked first; Replaces and Retires; nothing dropped', () => {
  expect(M).toContain("'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)) <> '32d73687e0693fa00d4139cd093f5935'")
  expect(M).toMatch(/^-- Replaces: security\.uni_adapter_mapping_qualify_v2 \(md5 32d73687/m)
  expect(M).toMatch(/^-- Retires: the one-sided teaching-period filter\./m)
  const code = M.replace(/\$[a-z0-9]*\$[\s\S]*?\$[a-z0-9]*\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the mapping side is filtered by the same periods, each replacement found once', () => {
  expect(M).toContain("raise exception 's1646: mapping month set not found once'")
  expect(M).toContain("raise exception 's1646: mapping label set not found once'")
  expect(M).toContain("q where q.m is not null and (v_tp is null or q.m = any (v_tp)))$n$);")
  expect(M).toContain("where (z->>'year')::int = v_year and (v_tpn is null or z->>'period' = any (v_tpn))) end ci,$n$);")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1646 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'de2201a1-69ee-40ff-b6aa-0e54e535e6c0'", 'intake_compared', "r->>'intake_basis' = 'whole_set'"]) expect(CASES).toContain(s)
})
