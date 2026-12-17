// Guards: CF-247 s1981 typed admission first-fill fee basis and report mode (COORD-S1 #3402 items 2 and 3; Platform Admin 17 Dec 2026 07:32 item 2): the basis comes from the page's own quote as the D74 fee proof classifies it, the live fee row is compared only, and report mode never filters the writers
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217174800_cf247_s1981_typed_first_fill_basis_report_mode.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1981: guarded; basis from the quote by the D74 rules; fee row compared only; report mode; no writer of its own', () => {
  expect(MIG).toContain("<> 'e5fbfd2bd48c9988541c10fb0ff81e62'")
  expect(MIG).toContain("<> '2743a75eae43189e60141143e15710f1'")
  expect(CODE).toContain("security.reader_rule_v1(v_prov, 'fees', 'allowed_periods', null)")
  expect(CODE).toContain("security.d74_fee_other_period_v1(v_prov, v_quote, null)")
  expect(CODE).toContain("security.d74_fee_period_proved_v1(v_prov, v_read, v_quote, null)")
  expect(CODE).toContain("'live_fee_basis', nullif(v_text, '')")
  expect(CODE).toContain("s.switched_on and s.mode = 'live'")
  expect(CODE).toContain("check (mode in ('report', 'live'))")
  expect(CODE).not.toMatch(/insert into catalogue|update catalogue|delete from|drop table|drop function|cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1981/first-fill-report-sql-test.sql', 'utf8')
  for (const n of [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]) expect(fx).toContain(`'PASS ${n} `)
})
