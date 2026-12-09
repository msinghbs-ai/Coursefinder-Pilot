// Guards: CF-247 PR-A A9 (COORD-20261209-022; PR-A approved by name 9 Dec 2026 17:45) and Rule 0 items 5 and 7: the governed fee-list cohort is the active fee schedule registrations, never provider ids written into engine code; one gap per (provider, schedule).
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261214004000_cf247_pra_a9_fee_list_cohort_from_registrations.sql', 'utf8')
const body = migration.slice(migration.indexOf('create or replace function security.brain_fee_schedule_cohort_v1'))

test('the cohort writes no provider into code: no uuid literal, no provider name, no CRICOS code', () => {
  expect(body).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'/i)
  expect(body).not.toMatch(/\bvalues\s*\(/i)
  expect(body).not.toMatch(/'\d{5}[A-Z]'/)
  expect(body).not.toMatch(/Edith Cowan|Excelsia|ACAP|\bSAE\b/)
})

test('the cohort is driven by active, applying registrations of the provider own CRICOS code for the reporting year', () => {
  expect(body).toContain('from pipeline.fee_schedule_registrations reg')
  expect(body).toContain("upper(btrim(pr.registration_code))=reg.provider_cricos")
  expect(body).toContain("reg.fee_year=reporting_year and reg.state='active' and not reg.capture_only and t.lacking>0")
  expect(body).toContain("security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)")
})

test('one gap per provider and schedule, naming its schedule, so step_v1 never holds a two-schedule provider as ambiguous', () => {
  expect(body).toContain("schedule_scope_key:=item.id::text||'/'||reporting_year||'/'||item.schedule_key||'/'||md5(item.source_marker)")
  expect(body).toContain("'schedule_key',item.schedule_key")
  expect(body).toContain("g.opened_by='d74-fee-schedule-cohort'")
})

test('the live body is checked before it is replaced, and nothing is scheduled or dropped', () => {
  expect(migration).toContain("'fbb7a3ac5b3e5d22f63536d5eedb00f8'")
  expect(migration).toMatch(/^-- Replaces: security\.brain_fee_schedule_cohort_v1\(\)/m)
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  expect(migration).not.toMatch(/\bdrop\s+(function|table)\b/i)
})
