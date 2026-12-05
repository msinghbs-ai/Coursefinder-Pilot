// Guards: CF-247 s1637 (COORD-20261205-106 (1)): the reader callback logs every database error on results, heartbeat and finish with its code, job and message (server log only), and its 500 answer names only the fixed database code, never the message
// CF-247 s1637. supabase/functions/ondemand-reader-callback/index.ts v1.5.1
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const E = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')

test('the callback is v1.5.1 and has one database-failure answer that logs code, job and message and answers only the code', () => {
  expect(E).toMatch(/const VERSION = "ondemand-reader-callback-v1\.5\.\d+";.*v1\.5\.1 \(s1637\)/)  // s1643 moved the callback to v1.5.2 (signing); the s1637 error codes stay
  const f = E.slice(E.indexOf('export function dbFail('), E.indexOf('\n}', E.indexOf('export function dbFail(')) + 2)
  expect(f).toContain('console.error(JSON.stringify({ at: what, job, code: error?.code || null, message: String(error?.message || "").slice(0, 300), hint: error?.hint || null }));')
  expect(f).toContain('return j({ error: what, code: error?.code || null, workerVersion: VERSION }, 500);')
  expect(f).not.toMatch(/j\(\{[^}]*message/)
})

test('results, heartbeat and finish failures go through it; no bare 500 is left on those paths', () => {
  expect(E).toContain('return dbFail("RESULTS", job, error);')
  expect(E).toContain('if (a.error) return dbFail("RESULTS", job, a.error);')
  expect(E).toContain('return error ? dbFail("HEARTBEAT", job, error) : j(data) }')
  expect(E).toContain('return error ? dbFail("FINISH", job, error) : j(data);')
  for (const bare of ['j({ error: "RESULTS" }, 500)', 'j({ error: "HEARTBEAT" }, 500)', 'j({ error: "FINISH" }, 500)']) expect(E).not.toContain(bare)
})
