// Guards: CF-247 s1991 field-specific closure (Platform Admin approval, SS-Programme-Control #3452 item 1; #3450; Platform Admin P0 17 Dec 2026 19:14): a fee schedule never closes an intake gap; only intake decisions that rested on the fee list are re-decided, the earlier decision kept
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175600_cf247_s1991_field_specific_closure.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1991: guarded edit; the year list closes fees only; affected intake gaps retried with the prior decision kept; nothing deleted', () => {
  expect(MIG).toContain("<> '99c39c40bfb9915abb05b94a16546300' then")
  expect(CODE).toContain("elsif f.year_list and f.field = 'fees' and v_in_list is false then")
  expect(CODE).toContain("'s1991_prior', jsonb_build_object('action', s.action")
  expect(CODE).toContain("fingerprint = 'retry'")
  expect(CODE).toContain("s.outcome_class = 'not_published_for_year' and s.reason like 'Not in the university''s own %'")
  expect(CODE).not.toMatch(/delete from|drop table|drop function|cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1991/field-specific-closure-sql-test.sql', 'utf8')
  for (let n = 1; n <= 3; n++) expect(fx).toContain(`'PASS ${n} `)
})
