// Guards: COORD-S1 release 85 follow-up (Engine-ReaderGateMaintenance; S3-Build QA-1 21 Dec 2026 00:09 on s2090 line 28): an intake test case
// passes only when each expected row is met by its own distinct read row and its own passing proof row, in any order.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217192400_cf247_s2091_case_rows_one_to_one.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2091_case_rows_one_to_one.sql', 'utf8')

test('one-to-one matching by augmenting paths, order-free', () => {
  expect(code).toContain('create or replace function security.jsonb_rows_contain_match_v1(p_expected jsonb, p_got jsonb)')
  expect(code).toContain('if n > m then return false; end if;')
  expect(code).toContain("adj[(u - 1) * m + j] := coalesce((p_got -> (j - 1)) @> (p_expected -> (u - 1)), false);")
  expect(code).toContain('u := par[j]; nx := me[u]; me[u] := j; mg[j] := u;')
})

test('the cases baseline uses it for read rows and passing proof rows, replacing the any-row check (definition pinned)', () => {
  expect(code).toContain("'ca1f969c17d84f8579bfd24eabb01a1e'")
  expect(code).toContain("elsif not security.jsonb_rows_contain_match_v1(c.expected, o -> 'intakes') then")
  expect(code).toContain("(select coalesce(jsonb_agg(pw -> 'fact'), '[]'::jsonb) from jsonb_array_elements(coalesce(pr -> 'rows', '[]'::jsonb)) pw")
  expect(code).toContain("if strpos(v_def, 'got @> ex') > 0 then raise exception")
})

test('the rolled-back database test covers the shared-row refusal and the shuffled distinct pass', () => {
  for (const k of ["'overlapping expectations shared one row'", "'shuffled distinct rows did not pass'", "'overlapping intake case: %'", "'shuffled distinct intake case: %'", 'CF-DBTEST-PASSED s2091']) expect(DBT).toContain(k)
})

test('no university value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
