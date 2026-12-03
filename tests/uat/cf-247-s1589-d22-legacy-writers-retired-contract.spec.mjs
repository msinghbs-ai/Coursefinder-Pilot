// Guards: D22 (Platform Admin 3 Dec 2026 22:09 AEDT; with D18): one writer for pilot-owned fields. The legacy jobs, lanes, rules and adapter admissions
// that write fees, intakes, calendars, course links, page identity, AER, scholarships or descriptions are retired in one audited change; resuming the
// maintenance pause cannot switch them back on; read-only, report and consumer jobs are kept.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213052000_cf247_s1589_d22_legacy_writers_retired.sql', 'utf8')

test('every D22 group is listed and retired by state, never dropped or unscheduled', () => {
  for (const n of ['adapter-overwrite', 'fee-reader', 'intake-dates-apply', 'calendar-reread', 'coverage-admit', 'course-link-search-worker', 'layer4-auto-admit',
                   'aer-machine-admission', 'aer-partial-admit', 'scholarship-auto-publish', 'course-description-machine', 'provider-description-self-heal'])
    expect(M).toContain(`('${n}', '`)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M.split('\n').filter((l) => !l.trimStart().startsWith('--')).join('\n')).not.toMatch(/cron\.unschedule/)
  expect(M).toContain('perform cron.alter_job(r.jobid, active => false);')
  expect(M).toContain("set status = 'retiring'")
})

test('kept items are named with their reason and are not in the list', () => {
  for (const k of ['fee-plausibility-guard', 'provider-identity-check', 'scholarship-flow-guard', 'scholarship-savings', 'cdesc-queue-refresh', 'coverage-lane-dispatch', 'admission-rule-runner'])
    expect(M).not.toContain(`('${k}', '`)
  expect(M).toMatch(/-- Kept \(each checked against its writer\)/)
})

test('resume cannot switch a blocked job back on; D18 removes fee, intakes and host pages; the result is read back in the migration', () => {
  expect(M).toContain("'4e07acb59aed8551d283945e5167a611'")
  expect(M).toContain('if exists (select 1 from pipeline.maintenance_job_snapshot b where b.id = r.id and b.restore_blocked is not null) then')
  expect(M).toContain("array(select f from unnest(u.admit_fields) f where f not in ('fee', 'intakes', 'host_pages'))")
  expect(M).toContain("admit_reason = 'D18 one writer per field, 3 Dec 2026'")
  expect(M).toContain("raise exception 's1589 post-check: cron % lanes % rules % rollups % restorable % unregistered % adapters %'")
})
