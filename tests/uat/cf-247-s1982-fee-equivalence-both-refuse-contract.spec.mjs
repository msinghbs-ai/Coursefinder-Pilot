// Guards: CF-247 s1982 fee proof equivalence (COORD-S1 #3410 option 2; Platform Admin 17 Dec 2026 12:32): two proofs that both refuse the same course compare as equal with both reasons recorded; any admitting row still needs reason, course, amount, quote and period to agree
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217174900_cf247_s1982_fee_equivalence_both_refuse.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1982: guarded; fees only; both-refuse is equal for the same course; an admitting difference still shuts the gate', () => {
  expect(MIG).toContain("<> '6dd17d6f9d79c35676e178faf132927d' then")
  expect(CODE).toContain("or (a.reason is not null and b.reason is not null and a.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and b.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES')")
  expect(CODE).toContain("and a.course_id is not distinct from b.course_id),")
  expect(CODE).toContain("then 'both_refuse' end")
  expect(CODE).not.toMatch(/d74_english_proofs_v2\(p_provider, p_job, p_year\) a[\s\S]{0,40}both_refuse/)
  expect(CODE).not.toMatch(/insert into catalogue|update catalogue|delete from|drop table|drop function|cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1982/both-refuse-sql-test.sql', 'utf8')
  expect(fx).toContain("(1, 'QUOTE_NOT_ON_PAGE', 'FIELD_ALREADY_FILLED', 'c1', 'c1', 52240, 52240, true,  'both_refuse')")
})
