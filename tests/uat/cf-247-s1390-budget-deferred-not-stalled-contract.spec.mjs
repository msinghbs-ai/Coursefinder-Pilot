// Guards: CF-247 s1390 (PC-20261130-0305/0405/0505-OUTCOME, DW-02/21/23/24 P0): rule s720 does not release a plan whose step waits for a budget share or behind a capped lane (the tick ends it after plans.step_wait_hours); a "Not started:" policy refusal ends the step skipped and the plan as blocked_policy, not failed_remediation
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261201224500_cf247_s1390_budget_deferred_not_stalled.sql'), 'utf8')

test('the three live definitions are guarded and edited at anchors that occur once', () => {
  for (const m of ['7a04003e562caa8d5a2f65240e21e75c', '08287fd10fbab2ab3283095467b1f3b9', '953a160cf72ac1a25fded32c4e804373']) expect(mig).toContain(`'${m}'`)
  expect(mig).toMatch(/does not occur exactly once/)
  expect(mig).toMatch(/^-- Replaces: /m)
  expect(mig).toMatch(/^-- Retires: nothing/m)
  expect(mig).not.toMatch(/cron\.schedule|platform_toolset_settings|drop (table|function|constraint)/i)
})

test('s720 leaves a waiting step to the tick until plans.step_wait_hours', () => {
  expect(mig).toMatch(/where s->>'status' = 'waiting'\s+and coalesce\(\(s->'deferred'->>'since'\)::timestamptz, \(s->>'waiting_since'\)::timestamptz, now\(\)\)/)
  expect(mig).toMatch(/plans\.step_wait_hours', 48\)/)
})

test('a "Not started:" refusal is a policy hold, read as blocked_policy', () => {
  expect(mig).toContain(`v_state := case when sqlerrm like 'Not started:%' then 'skipped' else 'failed' end;`)
  expect(mig).toContain(`or coalesce(e->>'note', '') like 'Not started:%' then 'blocked_policy'`)
})
