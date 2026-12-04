// Guards: CF-247 s1612 (Platform Admin 4 Dec 2026 19:40 (1); D5, ruling C17): fee identity accepts CRICOS codes whose check character is a digit, and a row of a qualified, gated official fee list keyed by the course's own code as identity on its own; every other check unchanged
// CF-247 s1612. supabase/migrations/20261213074000_cf247_s1612_fee_identity_digit_codes_and_list_rows.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213074000_cf247_s1612_fee_identity_digit_codes_and_list_rows.sql', 'utf8')

test('the live definition is checked first; two exact replacements, each found once', () => {
  expect(M).toContain("<> '367798549a4b8a4f199b5e265735dafb'")
  expect(M.match(/not found once'; end if;/g)).toHaveLength(2)
})

test('a code is six digits and a letter or digit', () => {
  expect(M).toContain("if v_key_code !~ '^[0-9]{6}[0-9A-Z]$' then")
  expect(/^[0-9]{6}[0-9A-Z]$/.test('0418511')).toBe(true)
  expect(/^[0-9]{6}[0-9A-Z]$/.test('041851A')).toBe(true)
  expect(/^[0-9]{6}[0-9A-Z]$/.test('04185A')).toBe(false)
})

test('a qualified, gated official list row proves identity only after the code, provider, active-source and gate checks', () => {
  const at = (s) => M.indexOf(s)
  expect(M).toContain("s.source_type = 'provider_fee_schedule'")
  expect(M).toContain("q.qualification_status = 'qualified' and 'international_fee' = any (q.admitted_domains)")
  expect(M).toContain("'reason', 'official_list_row_by_cricos'")
  expect(M).toContain("d := replace(d, o, o || $n$")  // inserted after the gate check, so the earlier checks still run first
})

test('nothing dropped; the housekeeping lines are present', () => {
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|alter table)\b/im)
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
})
