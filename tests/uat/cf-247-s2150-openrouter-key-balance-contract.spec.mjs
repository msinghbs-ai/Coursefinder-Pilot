// Guards: COORD-S1 release 126 third addendum (P0, every AI route held balance_stale; Platform Admin 22 Dec 2026 06:38, "Key was working and expecting to work as usual in all context"; Engine-UniFinderRoute):
// job openrouter-balance records the balance from the key's own limit_remaining (GET /api/v1/key); /api/v1/credits is read only with a management key; never opened without a fresh reading.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const W = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const mode = W.slice(W.indexOf('if (mode === "openrouter_balance") {'), W.indexOf('// openrouter_key: retired 18 Oct 2026'))

test('the key is read first and recorded; credits only with a management key', () => {
  expect(W).toMatch(/const WORKER = "coverage-sweep-worker-v1\.0\.(9[5-9]|[1-9]\d{2,})"/)
  expect(mode.indexOf('https://openrouter.ai/api/v1/key')).toBeGreaterThan(0)
  expect(mode.indexOf('https://openrouter.ai/api/v1/key')).toBeLessThan(mode.indexOf('https://openrouter.ai/api/v1/credits'))
  expect(mode).toContain('Deno.env.get("OPENROUTER_MANAGEMENT_KEY")')
  expect(mode).toMatch(/if \(mgmt\) \{\s*const r = await fetch\("https:\/\/openrouter\.ai\/api\/v1\/credits", \{ headers: \{ authorization: `Bearer \$\{mgmt\}` \}/)
  expect(mode).toContain('rpc("svc_openrouter_key_record_v1", { p_source: "poll"')
})

test('the balance reading is the key limit_remaining, and none is recorded without one', () => {
  expect(mode).toContain('const rem = k ? num(k.limit_remaining) : null;')
  expect(mode).toMatch(/if \(rem == null\) return j\(\{ ok: false,[\s\S]*?502\);/)
  expect(mode).toContain('rpc("svc_openrouter_balance_record", { p_payload: { source: "key_limit_remaining", total_credits: rem, total_usage: 0')
})

test('no key value leaves the worker; time-outs marked fixed', () => {
  expect(mode).not.toMatch(/j\(\{[^)]*\bkey: key\b/)
  expect(mode).not.toMatch(/console\.(log|error|warn)\([^)]*key/)
  for (const m of mode.matchAll(/fetch\("https:\/\/openrouter\.ai[^\n]*/g)) expect(m[0]).toContain('// fixed: API time-out')
})
