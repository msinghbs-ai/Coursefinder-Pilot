// Guards: CF-247 s1859 (S2BUILD-20261208-1915, with s1861): an amount printed with cents ("$34,432.50" for 34432.5) is accepted the same way by admission, the qualification sample check and the fee schedule apply (one rule, one reading).
// CF-247 s1859. supabase/migrations/20261213293400_cf247_s1859_cents_in_sample_and_schedule.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = fs.readdirSync('supabase/migrations').find((f) => /_cf247_s1859_cents_in_sample_and_schedule\.sql$/.test(f))
const M = fs.readFileSync(`supabase/migrations/${FILE}`, 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edits; nothing dropped or deleted; housekeeping lines', () => {
  expect(M).toMatch(/^-- Replaces: security\.mapping_sample_row_rule_v2/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  for (const md5 of ['9e82b47e43181cadd1fa42ed170b4594', '3320ad5534aa133608e3e425e11c0226']) expect(body).toContain(`<> '${md5}' then`)
})

test('cents may print a trailing zero in the sample check and the schedule apply', () => {
  expect(body).toContain("case when f.amount <> trunc(f.amount) /* s1859: cents may print a trailing zero */ then '0?' else '([.]00)?' end")
  expect(body).toContain("case when x.printed_amount <> trunc(x.printed_amount) /* s1859: cents may print a trailing zero */ then '0?' else '([.]00)?' end")
  expect(body).toContain("s1859 read-back: the cents pattern is wrong")
})
