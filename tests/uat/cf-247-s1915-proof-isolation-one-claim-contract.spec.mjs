// Guards: a cut-off D74 proof claim goes first in its run, at most one per run, and no longer limits the run to one claim (item 2 parallel proof, Platform Admin approvals of 11 Dec 2026 23:06/23:07)
// CF-247 s1915. supabase/migrations/20261216010000_cf247_s1915_proof_isolation_one_claim.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216010000_cf247_s1915_proof_isolation_one_claim.sql', 'utf8')

test('isolation keeps one cut-off claim first and lets the run continue; live body md5-checked; nothing dropped', () => {
  expect(s).toContain("order by k.attempts desc, k.id loop  -- CF-247 s1915")
  expect(s).toContain('continue when v_done > 0 and c.attempts > 0;')
  expect(s).toContain("<> '863d0b1b646b50c5d67a8d0732e2e146'")
  expect(s).toContain('found % time(s)')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})
