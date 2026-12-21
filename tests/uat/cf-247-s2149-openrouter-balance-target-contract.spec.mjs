// Guards: COORD-S1 release 126 item 2 (P0, Platform Admin 22 Dec 2026 05:37; Engine-UniFinderRoute): the OpenRouter balance is read again through
// the dispatcher, byte for byte the legacy command and schedule, with no new cron job and the legacy job left off.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200100_cf247_s2149_openrouter_balance_target.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('one dispatcher target, the legacy command byte for byte, every 15 minutes, live', () => {
  expect(code).toContain(`values ('openrouter-balance', $c$select pipeline.svc_pilot_submit_nonce('coverage-sweep', '{"mode":"openrouter_balance"}'::jsonb)$c$,`)
  expect(code).toContain("'*/15 * * * *', 'A', 8, true, 'live'")
  expect(code).toContain("v ->> 'call_sql' <> (select command from cron.job where jobname = 'openrouter-balance')")
  expect(code).not.toMatch(/cron\.schedule|cron\.alter_job|update cron\.job/)
})

test('no route switched on, no model qualified, nothing dropped, Decision 260 lines', () => {
  expect(code).not.toMatch(/ai_route_qualifications|admin_ai_qualification_set_v1|ai_service_routes|^\s*(drop|delete|truncate)\b/im)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
