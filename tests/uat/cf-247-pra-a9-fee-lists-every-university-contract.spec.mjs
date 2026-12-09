// Guards: v7.2 PR-A A9 (Platform Admin approval by name 9 Dec 2026 17:45; Rule 0 items 5 and 7): fee lists are applied for every university with an active, applying registration for the reporting year; the cohort holds no provider written into code, opens one gap per (provider, schedule), and the chain (worker register, source choice) works for a provider with several lists.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const A9 = fs.readFileSync('supabase/migrations/20261214011000_cf247_pra_a9_fee_list_cohort.sql', 'utf8')
const A5 = fs.readFileSync('supabase/migrations/20261214011100_cf247_pra_a4_a5_a11_fees_year_basis_skip.sql', 'utf8')
const ETL = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const cohort = A9.slice(A9.indexOf('create or replace function security.brain_fee_schedule_cohort_v1'))

test('the cohort writes no provider into code: no uuid, no values list, no CRICOS code, no university name', () => {
  expect(cohort).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'/i)
  expect(cohort).not.toMatch(/\bvalues\s*\(/i)
  expect(cohort).not.toMatch(/'\d{5}[A-Z]'/)
  expect(cohort).not.toMatch(/Edith Cowan|Excelsia|ACAP|\bSAE\b/)
})

test('the cohort is every active provider with an active, applying registration of its own CRICOS code whose active courses lack the year fee', () => {
  expect(cohort).toContain('from pipeline.fee_schedule_registrations reg')
  expect(cohort).toContain("join catalogue.provider_registrations pr on pr.status='active' and lower(pr.registration_scheme)='cricos'")
  expect(cohort).toContain("upper(btrim(pr.registration_code))=reg.provider_cricos")
  expect(cohort).toContain("join catalogue.providers p on p.id=pr.provider_id and p.lifecycle_status='active'")
  expect(cohort).toContain("reg.fee_year=reporting_year and reg.state='active' and not reg.capture_only and t.lacking>0")
  expect(cohort).toContain("newer.audience='international' and newer.fee_type='provider_current_tuition' and newer.fee_year>=reporting_year")
  expect(cohort).toContain("security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)")
})

test('one gap per provider and schedule, naming its schedule; a new stored copy or a changed registration opens a new one', () => {
  expect(cohort).toContain("schedule_scope_key:=item.id::text||'/'||reporting_year||'/'||item.schedule_key||'/'||md5(item.source_marker)")
  expect(cohort).toContain("'schedule_key',item.schedule_key")
  expect(cohort).toContain("reg.schedule_key||':'||reg.updated_at::text||':'||coalesce(last_hash.content_hash,'')")
  expect(cohort).toContain("g.opened_by='d74-fee-schedule-cohort'")
})

test('the chain: the worker reads the v2 register; both apply routes choose the source by provider and the registration address', () => {
  expect(ETL).toContain('await c.rpc("svc_fee_schedule_registrations_v2", { p_include_held: mode === "dry_run" })')
  expect(ETL).not.toContain('c.rpc("svc_fee_schedule_registrations_v1"')
  expect(A5).toContain('$n$(public.svc_fee_schedule_registrations_v2(false)->p_schedule) is distinct from p_config$n$')
  expect(A5).toContain("where s.source_type='provider_fee_schedule' and s.url=reg.url")
  expect(A5).toContain("where s.source_type='provider_fee_schedule' and s.status='active' and s.url=coalesce(v_reg.url,p_url)")
  // the retained route reads the stored copy only, so the worker's written-in host list (PR-B B1) is not on the A9 path
  expect(ETL).toContain('const routes: string[] = registerSource || retainedOnly ? ["stored_capture"]')
})

test('the live body is checked before it is replaced, and nothing is scheduled or dropped', () => {
  expect(A9).toContain("'fbb7a3ac5b3e5d22f63536d5eedb00f8'")
  expect(A9).toMatch(/^-- live md5 before: /m)
  expect(A9).toMatch(/^-- Replaces: security\.brain_fee_schedule_cohort_v1\(\)/m)
  expect(A9).toMatch(/^-- Retires: /m)
  expect(A9).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  expect(A9).not.toMatch(/\bdrop\s+(function|table)\b/i)
})
