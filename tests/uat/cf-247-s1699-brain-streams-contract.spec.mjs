// Guards: CF-247 s1699 and COORD-283 expose hourly AU coverage and signed Admin onboarding aggregates.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213135250_cf247_s1699_brain_streams_contracts.sql', 'utf8')

test('captures per-type active AU coverage at the course denominator', () => {
  expect(sql).toContain("country.iso_alpha2='AU'")
  expect(sql).toContain("coalesce(t.code,'unclassified')")
  expect(sql).toContain("f.audience='international' and f.fee_year=reporting_year")
  expect(sql).toContain('i.start_date>=from_date and i.start_date<to_date')
  expect(sql).toContain('where dst.observed_at<=excluded.observed_at')
  expect(sql).not.toContain('cron.schedule')
})

test('gates Streams and Onboarding to a signed Platform Admin', () => {
  expect(sql).toContain('public.admin_brain_streams_v1()')
  expect(sql).toContain('public.admin_brain_onboarding_v1()')
  expect(sql.match(/auth\.uid\(\) is null or coalesce\(security\.current_role_rank\(\),0\)<6/g)).toHaveLength(2)
})

test('gates Stream B publication on the exact receipt list and canonical provider', () => {
  expect(sql).toContain("stage_state->'d57_receipts'")
  expect(sql).toContain("c.provider_id=scoped_run.provider_id")
  expect(sql).toContain("'D57_TARGET_OUT_OF_SCOPE'")
  expect(sql).toContain("'wait','reason','D57_VALIDATION_PENDING'")
  expect(sql).not.toContain('security.pilot_write_validate_v1(')
})
