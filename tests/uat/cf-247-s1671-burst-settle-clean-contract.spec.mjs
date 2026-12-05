// Guards: CF-247 s1671 (COORD-20261206-202 (1)): once a controller cycle is admitted, security.mdg_cycle_step_v1 hands over each burst member still pending whose completeness row is clean and evaluated since its start (counted unchanged or ready in settled_clean), so the bursts end drained instead of waiting for max_until
// CF-247 s1671. supabase/migrations/20261213104500_cf247_s1671_burst_settle_clean.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213104500_cf247_s1671_burst_settle_clean.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1671/burst-settle-tests.sql', 'utf8')

test('governance: pre-check, one exact replacement, nothing dropped', () => {
  expect(M).toContain("not like '633ab278%'")
  expect(M).toMatch(/^-- Retires: an admitted cycle's bursts waiting for max_until/m)
  const code = M.replace(/\$(o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('only an admitted cycle; clean and evaluated members; counted; stepped again', () => {
  expect(M).toContain("if cy.state = 'admitted' and v_s->>'state' = 'draining' then")
  expect(M).toContain("and e.dirty_mask = 0 and e.last_evaluated_revision >= k.start_revision")
  expect(M).toContain("returning e.revision = k.start_revision unch)")
  expect(M).toContain("jsonb_build_object('settled_clean', jsonb_build_object('unchanged', v_unch, 'ready', v_ready))")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1671 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'settled_clean'", "'drained'"]) expect(CASES).toContain(s)
})
