// Guards: design change part I: carry-forward and the re-read queue count a result the submit route reused for a job of the version, carry-forward still needs identical sample output, and the re-read queue takes the newest qualified version per module and skips superseded ones (Platform Admin approval by name 12 Dec 2026 07:59)
// CF-247 s1928. supabase/migrations/20261216140000_cf247_s1928_carry_forward_reused_results.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216140000_cf247_s1928_carry_forward_reused_results.sql', 'utf8')

test('a reused result counts; output must still be identical; newest wanted versions first', () => {
  expect(s.match(/r1\.reader_version = i1\.result_reader_version/g).length).toBe(2)
  expect(s).toContain("'output changed on the confirmed build: a new qualification is needed'")
  expect(s.match(/security\.mapping_requalify_wanted_v1\(v\.provider_id, v\.version\)/g).length).toBe(2)
  expect(s.match(/order by v\.version desc/g).length).toBe(2)
  expect(s).toContain("<> 'e9b03dd186db7521f4835e57f315678c'")
  expect(s).toContain("<> 'ec9bd24817871bfa4d8a90bbe031b01e'")
})

test('no D74 function; header lines; nothing dropped', () => {
  expect(s).not.toMatch(/create\s+or\s+replace\s+function\s+security\.d74_/i)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
