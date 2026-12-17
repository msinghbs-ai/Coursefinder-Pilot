// Guards: D74 D-4 and C77 require the retained official fee schedule, year and unit proof, qualified application and actual D57 read-back.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213145500_cf247_s1733_brain_fee_schedules.sql', 'utf8')
const worker = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')

test('uses exact retained documents for the four registered actions', () => {
  expect(worker).toContain('registerSource || retainedOnly ? ["stored_capture"]')  // s1801: retained work reads only the stored copy
  expect(worker).toContain('want !== expectedSha')
  expect(worker).toContain('retainedScheduleYearContext(headingRows, sc, readRules.docAudience || [], readRules.otherAudience || [])')  // s2000: the document-title audience rule is passed through
  expect(migration).toContain("r.state='active' and not r.capture_only")
  expect(migration).toContain("'FEE_SCHEDULE_REGISTRATION_MISSING'")
  expect(migration).toContain("'EXACT_SCHEDULE_QUALIFICATION_MISSING'")
})

test('passes verified rows through the existing writer and uses its actual D57 receipt outcomes', () => {
  expect(migration).toContain('native_result:=public.svc_fee_schedule_apply(')
  expect(migration).toContain('f.evidence_id and e.content_hash=p_sha256')
  expect(migration).toContain("'method','schedule_verified'")
  expect(migration).toContain('security.pilot_write_validate_v1(receipt,0,true)')
  expect(migration).toContain('security.d74_batch_must_stop_v1(total,invalid)')
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
