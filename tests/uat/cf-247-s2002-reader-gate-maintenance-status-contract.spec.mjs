// Guards: CF-247 s2002 Engine-ReaderGateMaintenance part 1 (v7.4.3 MAINT-01, Platform Admin approval admin #3498): a maintenance cohort is configuration set with a reason (no code in the migration); each member resolves to exactly one active provider or is shown missing or not unique, never substituted; every course-level field of a member has a state; the first failed stage comes from the gap controller's own record, the most specific first, and an unknown combination is unclassified; the Admin read is server-checked; reads are indexed and bounded
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217180600_cf247_s2002_reader_gate_maintenance_status.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s2002: membership is configuration with a reason; no catalogue value in the migration', () => {
  expect(CODE).toContain('create table if not exists pipeline.maintenance_cohorts')
  expect(CODE).toContain("comment on table pipeline.maintenance_cohorts is")
  expect(CODE).toContain("raise exception 'INVALID_INPUT: a reason is required'")
  expect(CODE).toContain("update pipeline.maintenance_cohorts m set state = 'retired'")
  expect(CODE).not.toMatch(/\b\d{5}[A-Z]\b|https?:\/\/|delete from|drop table|drop function|cron\.schedule/i)
  expect(CODE).not.toMatch(/insert into pipeline\.maintenance_cohorts\s*\(cohort, scheme, code, state, reason, set_by\)\s*values/i)
})

test('s2002: one provider per member, never a substitute', () => {
  expect(CODE).toContain("case count(distinct p.id) when 0 then 'missing' when 1 then 'matched' else 'not_unique' end")
})

test('s2002: the most specific record classifies; unknown is unclassified; drafts only where configuration can help', () => {
  expect(CODE).toContain("order by case c.match_kind when 'd74_reason' then 1 when 'outcome_class' then 2 else 3 end")
  expect(CODE).toContain("coalesce(x.category, 'unclassified')")
  for (const c of ['missing_evidence', 'reader_interpretation', 'gate_interpretation', 'identity_conflict', 'unsupported_capability', 'protected_hold', 'publication_failure', 'technical_failure']) expect(CODE).toContain(`'${c}'`)
  expect(CODE).toContain("('d74_reason', 'DEADLINE_TOO_FAR_BEFORE_START', 'gate_interpretation', 'engine gate (interval setting)', false,")
  expect(CODE).toContain("('d74_reason', 'MANUAL_LOCK', 'protected_hold', 'Platform Admin', false, null)")
})

test('s2002: every course-level field has a state; the Admin read is server-checked; reads are indexed', () => {
  expect(CODE).toContain("from pipeline.field_register f where f.active and f.level = 'course'")
  expect(CODE).toContain("when a.keys is null then 'no_record'")
  expect(CODE).toContain("security.current_role_rank(), 0) < 4")
  expect(CODE).toContain('create or replace function public.admin_reader_gate_maintenance_members_v1(p_cohort text default null)')
  expect(CODE).toContain('create index if not exists gap_controller_state_provider_idx on pipeline.gap_controller_state (provider_id, attribute, reporting_year)')
  expect(CODE).toContain("security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)")
  const fx = fs.readFileSync('tests/fixtures/s2002/maintenance-status-sql-test.sql', 'utf8')
  for (let n = 1; n <= 5; n++) expect(fx).toContain(`'PASS ${n} `)
})
