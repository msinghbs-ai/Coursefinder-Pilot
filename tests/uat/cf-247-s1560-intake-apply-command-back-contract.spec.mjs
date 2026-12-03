// Guards: Platform Admin 3 Dec 2026 11:05 (P0 INCIDENT 20261203-1014 follow-up): the intake-dates-apply rule runs its registered command again (call_md5 equals md5(call_sql)); repository first, smallest change
// CF-247 S1560. supabase/migrations/20261212098000_cf247_s1560_intake_apply_command_back.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212098000_cf247_s1560_intake_apply_command_back.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')
const OLD = "select security.intake_dates_apply_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int); select security.intake_publication_check_v1()"

test('only the s1555 command is put back to the registered one, and the post-check proves the md5 matches', () => {
  expect(code).toContain(`set call_sql = $c$${OLD}$c$,`)
  expect(code).toContain("and call_sql = $c$select security.intake_dates_apply_run_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int)$c$;")
  expect(code).toContain("where rule_code = 'intake-dates-apply' and call_md5 = md5(call_sql)")
})

test('the record names its rollback; nothing dropped or deleted; no cron', () => {
  expect(M).toMatch(/^-- Rollback: /m)
  expect(code).not.toMatch(/\bdrop\b|delete from|truncate|cron\.schedule/i)
})
