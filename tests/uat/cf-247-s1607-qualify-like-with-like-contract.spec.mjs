// Guards: CF-247 s1607 (Platform Admin 4 Dec 2026 18:10 (3), PA-020 (b)): mapping qualification compares intakes like with like (the mapping's own campus, view and teaching periods); a mapping without declared teaching periods is compared as before; qualifying never activates
// CF-247 s1607. supabase/migrations/20261213070000_cf247_s1607_qualify_intakes_like_with_like.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213070000_cf247_s1607_qualify_intakes_like_with_like.sql', 'utf8')

test('the live definition is checked first and each change is one exact replacement found once', () => {
  expect(M).toContain("<> 'db27234c308a5167a73048c8abc49b9d'")
  expect(M.match(/not found once'; end if;/g)).toHaveLength(6)
  expect(M).toContain('execute d;')
})

test('the teaching periods come from the mapping itself (calendar.periods); none declared means the whole-set comparison as before', () => {
  expect(M).toContain("jsonb_typeof(v.mapping->'calendar'->'periods') = 'object'")
  expect(M).toContain("case when v_tp is null and v_tpn is null then 'whole_set' else 'teaching_periods' end")
  expect(M).toContain('(v_tp is null or q.m = any (v_tp))')
  expect(M).toContain("(v_tpn is null or (z->>'label' = any (v_tpn)")
})

test('a pilot intake at another campus is not compared; agreement is over the pages where the pilot holds a value in those periods', () => {
  expect(M).toContain("lower(c->>'campus') = lower(z->>'location')")
  expect(M).toContain("else (select count(*) from i where cardinality(pi) > 0) end")
  expect(M).toContain("(r->>'intake_agree')::numeric / greatest((r->>'intake_compared')::numeric, 1) >= ")
})

test('no number is written in: the thresholds stay the existing settings; nothing is dropped; qualifying never activates', () => {
  expect(M).not.toMatch(/pipeline_num_v1\('mapping\.qualify_[a-z_]+', [0-9.]+\)\s*[^,)]/)
  expect(M).not.toMatch(/'active'/)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|alter table)\b/im)
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
})
