// Guards: CF-247 s1990 Engine-FeeScheduleRowIdentity (Platform Admin, approved by name 17 Dec 2026 18:59 AEDT; COORD-S1 #3446): a fee-list row with a blank CRICOS column binds by its exact unique title; a registration may list codes for its stated period beside the general one; never annualised
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175800_cf247_s1990_fee_schedule_row_identity.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1990: guarded edits of bind, apply and verified apply; register v2 with a code list; no catalogue value; nothing deleted', () => {
  expect(MIG).toContain("<> '795248b43edf61231908f2ed0ca21775' then")
  expect(MIG).toContain("<> '816f0de769bc2f7c46de3683c9c2318e' then")
  expect(MIG).toContain("<> '865bad2e9426d8e67e59ca200205c4b1' then")
  expect(CODE).toContain("'exact_title'::text, null::text, null::uuid;")
  expect(CODE).toContain("case when g.code like 'T:%' then '' else g.code end")
  expect(CODE).toContain('title_scoped as (')
  expect(CODE).toContain("return jsonb_build_object('registered', false, 'reason', 'CODES_ALREADY_REGISTERED');")
  expect(CODE).not.toMatch(/https?:\/\/[a-z]/i)
  expect(CODE).not.toMatch(/delete from|drop table|drop function|cron\.schedule|update catalogue/i)
  const fx = fs.readFileSync('tests/fixtures/s1990/fee-schedule-row-identity-sql-test.sql', 'utf8')
  for (let n = 1; n <= 8; n++) expect(fx).toContain(`'PASS ${n} `)
})
