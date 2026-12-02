// Guards: housekeeping Decision 260 and s1539: a job folded into a lane is marked retiring (replaced by its lane) so an area or single resume can never switch its cron row on again; fee-reader and fid-det-sweep (folded by s1538) are switched off again
// CF-247 S1541. supabase/migrations/20261212064000_cf247_s1541_folded_cron_rows_retiring.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212064000_cf247_s1541_folded_cron_rows_retiring.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('both folded jobs are marked retiring, replaced by their lanes, with the retention window from the setting', () => {
  expect(code).toContain("set status = 'retiring', replaced_by = 'lane ' || name || ' (coverage-lane-dispatch)',")
  expect(code).toContain("retire_after = current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int,")
  expect(code).toContain("where kind = 'job' and name in ('fee-reader', 'fid-det-sweep');")
})

test('the cron rows are switched off, not unscheduled; the lanes must be live first; the count falls by exactly the folded rows', () => {
  expect(code).toContain('perform cron.alter_job(j.jobid, active := false);')
  expect(code).not.toMatch(/cron\.unschedule|cron\.schedule\(|\bdrop (table|function|view|index|schema|trigger)\b|delete from/i)
  expect(code).toContain("where lane_code in ('fee-reader', 'fid-det-sweep') and enabled and mode = 'live') <> 2")
  expect(code).toContain('<> b.cron_active - b.folded_on then')
})
