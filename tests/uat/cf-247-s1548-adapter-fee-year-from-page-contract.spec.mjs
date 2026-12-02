// Guards: overnight build Track W F4: the university adapter fee year comes from the page row only, and a same-year different amount raises a person re-check (capped by a setting) instead of a silent replace
// CF-247 S1548. supabase/migrations/20261212078000_cf247_s1548_adapter_fee_year_from_page.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212078000_cf247_s1548_adapter_fee_year_from_page.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('the year is the page row only; a row with no year is not written', () => {
  expect(code).toContain("$n2$v_fy := nullif(r.c->'fee'->>'fee_year', '')::int;")
  expect(code).toContain("and v_cur is not null and v_fy is not null and$n3$")
  expect(code).toContain("position('security.adapter_fee_year_setting(r.rd)' in d) > 0")
})

test('a same-year different amount raises a re-check through v2, capped by a setting; md5-guarded', () => {
  expect(code).toContain("perform security.fee_admitted_recheck_v2(f.id,")
  expect(code).toContain("security.pipeline_num_v1('fees.adapter_recheck_per_run', 20)::int")
  expect(code).toContain("'fees.adapter_recheck_per_run', 'Adapter fees: re-check items raised a run'")
  expect(code).toContain("<> 'c75041207df4f84f5f4eef9adcfa00a0' then")
})

test('no canonical change and nothing dropped', () => {
  expect(code).toContain("raise exception 's1548 post-check: a canonical fee row changed';")
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
