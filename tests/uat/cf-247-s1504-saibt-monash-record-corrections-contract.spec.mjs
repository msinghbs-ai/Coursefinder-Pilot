// Guards: CF-247 s1504 (Platform Admin 1 Dec 2026, Priority 2 items 1 and 2): SAIBT 081518K follows its ended CRICOS registration (no lock, nothing
// deleted); the Monash B2030 copies name 097258E with the capture unchanged; 086380E and the protected courses are untouched.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210080000_cf247_s1504_saibt_lifecycle_monash_b2030_evidence.sql', 'utf8')

test('s1504: one course reconciled with its register, as history, without a lock', () => {
  expect(SQL).toContain("update catalogue.courses set lifecycle_status = 'inactive', open_to_international = false, updated_at = now()")
  expect(SQL).toContain("where id = '7f8eeb89-7817-4843-b082-fe6a1d2c6cb3' and lifecycle_status = 'active';")
  expect(SQL).not.toContain('manual_lock_set')
  expect(SQL).toContain("raise exception 'post-check: locks or cron changed'")
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(SQL).toMatch(/-- Replaces: nothing\n-- Retires: nothing/)
})

test('s1504: the B2030 copies are re-attributed by metadata only; held and protected courses unchanged', () => {
  expect(SQL).toContain("raise exception 'post-check: a capture changed'")
  for (const c of ['086380E', '0101584', '085445A', '085528J', '085537G']) expect(SQL).toContain(`'${c}'`)
  expect(SQL).toContain("'from_course_id', '4236e286-05cc-471f-9c98-b8c3a50dfc70'")
  expect(SQL).not.toMatch(/update catalogue\.course_(fees|intakes|entry_requirements|links)/i)
})
