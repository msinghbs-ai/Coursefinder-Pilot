// Guards: CF-247 s1994 companion scope correction (SS-Programme-Control #3460 HOLD on Pilot #2293; approval scope #3452): the intake companion binding needs the university's configured companion pages (intakes.companion_pages) and the course's active official link; a page printing CRICOS codes of no active course proves nothing
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175450_cf247_s1994_companion_scope_correction.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1994: rule key, guarded edits of the companion binding and the identity helper; the pattern is configuration only', () => {
  expect(MIG).toContain("<> '71fcd5c35ad47fe01a5fbfdac24bf39d' then")
  expect(MIG).toContain("<> '56a08cf8f7c68065b452a906862acd31' then")
  expect(CODE).toContain("('intakes', 'companion_pages',")
  expect(CODE).toContain("security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)")
  expect(CODE).toContain('if cardinality(v_codes) > 0 then return; end if;')
  expect(CODE).not.toMatch(/https?:\/\/[a-z]/i)
  expect(CODE).not.toMatch(/insert into pipeline\.reader_rules |delete from|drop table|drop function|cron\.schedule|update catalogue/i)
  const fx = fs.readFileSync('tests/fixtures/s1994/companion-scope-correction-sql-test.sql', 'utf8')
  for (let n = 1; n <= 5; n++) expect(fx).toContain(`'PASS ${n} `)
})
