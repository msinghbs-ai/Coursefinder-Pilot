// Guards: CF-247 s2388 CarryForward-NoBlockedHead (COORD-S1 release 693, fault U1 of rehearsal 2): after a reader confirm no held version keeps another one from having its proof carried over
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

const sql = readFileSync('supabase/migrations/20261217231101_cf247_s2388_carry_forward_no_blocked_head.sql', 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')

test('three places of the live definition, each once, and nothing else', () => {
  expect(code).toContain("is distinct from 'ae9645165383958db0e884d966312883'")
  expect(code).toContain('is not found exactly once')
  expect(code).toContain('more than the three places changed')
  expect(code).not.toMatch(/\b(drop|truncate|delete from|insert into|grant|revoke|cron\.)\b/i)
})

test('the order: carryable first, switched on first, then by turns; never newest first alone', () => {
  const b = code.slice(code.indexOf('b text[]'))
  const at = (s) => b.indexOf(s)
  expect(at("coalesce((z.r->>'passed')::boolean, false)) desc")).toBeGreaterThan(0)
  expect(at('ms.active_version = z.version) desc')).toBeGreaterThan(at("coalesce((z.r->>'passed')::boolean, false)) desc"))
  expect(at('|| v_turn)')).toBeGreaterThan(at('ms.active_version = z.version) desc'))
  expect(b).not.toContain('order by v.version desc')
})
