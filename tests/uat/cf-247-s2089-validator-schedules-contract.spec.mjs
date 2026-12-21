// Guards: COORD-S1 release 86 §2 (option (b), 20 Dec 2026; G2): validator-batch hourly and validator-recheck daily; schedules only, the
// validator's qualified md5 unchanged, no requalification.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217192200_cf247_s2089_validator_schedules.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('validator-batch hourly and validator-recheck daily; the qualified md5 is checked unchanged', () => {
  expect(code).toContain("select cron.alter_job(j.jobid, schedule := '7 * * * *') from cron.job j where j.jobname = 'validator-batch';")
  expect(code).toContain("select cron.alter_job(j.jobid, schedule := '41 3 * * *') from cron.job j where j.jobname = 'validator-recheck';")
  expect(code).toContain("if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then")
})

test('schedules only: no command, function, validator setting or table change; nothing dropped', () => {
  expect(code).not.toMatch(/command :=|create (or replace )?function|platform_toolset_settings|alter table|drop |delete from|cron\.schedule\(|cron\.unschedule/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
