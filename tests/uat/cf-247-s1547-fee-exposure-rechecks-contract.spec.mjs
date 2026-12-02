// Guards: overnight build Track W exposure (D12): exposed admitted fees (F2, F3, F4) are raised as person re-check items, Swinburne fixtures first, up to a setting; adapter values are accepted; nothing canonical changes
// CF-247 S1547. supabase/migrations/20261212076000_cf247_s1547_fee_exposure_rechecks.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212076000_cf247_s1547_fee_exposure_rechecks.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('v2 is an md5-guarded copy of v1 that also takes the university adapter value', () => {
  expect(code).toContain("<> '79e49f4b46860e93dbc7bfdcdf4c500a' then")
  expect(code).toContain("$n1$FUNCTION security.fee_admitted_recheck_v2($n1$")
  expect(code).toContain("and coalesce(f.notes, '') not like 'University adapter reading of%') then$n2$")
  expect(code).toContain("revoke all on function security.fee_admitted_recheck_v2(uuid, text, text) from public, anon, authenticated;")
})

test('the cohort puts the Swinburne fixtures first and raises up to the setting; the rest are listed', () => {
  expect(code).toContain("c.course_code in ('092703G', '098002K', '111769E')")
  expect(code).toContain("security.pipeline_num_v1('fees.exposure_recheck_max', 200)::int")
  expect(code).toContain("comment on table pipeline.fee_exposure_cohort is")
  expect(code).toContain("raise exception 's1547 post-check: the three Swinburne fixtures were not all raised (%)', v_fix;")
})

test('no canonical change and nothing dropped', () => {
  expect(code).toContain("raise exception 's1547 post-check: a canonical fee row changed';")
  expect(code).not.toMatch(/(update|insert into|delete from)\s+catalogue\.course_fees/i)
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
