// Guards: v7.2 PR-A A6 (PR-A approved by name by the Platform Admin 9 Dec 2026 17:45; P5, P6): D74 intake candidates give every eligible reader job its turn (not only the newest job per provider); an approved calendar proposal without a decision row no longer blocks Rule B, which reads only its full-date starts (a day is never inferred from a month); a week-grid calendar is recordable with its heading line as period_quote.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261214012100_cf247_pra_a6_intake_jobs_calendar_decisions.sql', 'utf8')

test('every live body is md5-checked and each edit point must be found exactly once', () => {
  for (const md of ['e6e01727b760a746e2d20312e5ad73dc', '881a9df51fcde5e6932012c1fcab5c25', '5afd567d8d1e7619586f477ef49e066a']) expect(migration).toContain(`'${md}'`)
  expect(migration).toContain("raise exception 'A6: Rule B edit point % is not found exactly once', i;")
  expect(migration).toContain("raise exception 'A6: calendar record edit point % is not found exactly once', i;")
  expect(migration).toContain("raise exception 'A6: an edit was not applied';")
})

test('intake candidates: one job per provider a tick, every eligible job in turn (re-check, never judged, judged longest ago)', () => {
  const c = migration.slice(migration.indexOf('CREATE OR REPLACE FUNCTION security.d74_intake_candidates_v1'), migration.indexOf('$function$;'))
  expect(c).toContain("where (b.reporting_year,b.field,b.provider_id,b.job_id)=(p_year,'intakes',e.provider_id,e.job_id)) judged on true")
  expect(c).toMatch(/security\.d74_official_link_recheck_ready_v1\(e\.provider_id,e\.job_id,p_year,'intakes'\) desc,\s+judged\.last_job_batch_at nulls first,e\.finished_at desc,e\.job_id/)
  // eligibility is unchanged: qualified mapping, look-back setting, completion, read-back hold
  expect(c).toContain('security.d74_job_mapping_qualified_v1(p.id,j.id)')
  expect(c).toContain("security.pipeline_num_v1('d74.intake_lookback_days',7)")
  expect(c).toContain('from pipeline.d74_intake_job_completion completed')
  expect(c).toContain("security.pipeline_num_v1('d74.intake_jobs_per_tick',2)")
})

test('Rule B: an approved proposal without a decision row counts under approved_decision; only full-date starts with their quote', () => {
  const s = migration.slice(migration.indexOf('create or replace function security.calendar_approved_proposal_starts_v1'), migration.indexOf('revoke all on function security.calendar_approved_proposal_starts_v1'))
  expect(s).toContain("p.kind = 'intake_calendar' and p.status = 'approved' and p.decided_at is not null")
  expect(s).toContain('not exists (select from pipeline.calendar_qualify_decisions d where d.proposal_id = p.id)')
  expect(s).toContain("pg_input_is_valid(s->>'date', 'date') and (s->>'date') ~ '^\\d{4}-\\d{2}-\\d{2}$'")
  expect(s).toContain("coalesce(btrim(s->>'quote'), '') <> ''")
  expect(s).not.toContain('months')
  expect(migration).toContain("and not (v_sources ? 'approved_decision' and exists (select from security.calendar_approved_proposal_starts_v1(p_provider, p_year))) then")
  expect(migration).toContain("from security.calendar_approved_proposal_starts_v1(p_provider, p_year) a where v_sources ? 'approved_decision'),")
})

test('week-grid calendars: period_quote printed on the same stored page and printing the period; otherwise refused as before', () => {
  expect(migration).toContain("if v_ppos = 0 and btrim(coalesce(q ->> 'period_quote', '')) <> '' then")
  expect(migration).toContain('if not security.gdam_printed_v1(v_text, v_pq) then')
  expect(migration).toContain("raise exception 'INVALID_INPUT: % is not printed in its period_quote', v_period using errcode = '22023';")
  expect(migration).toContain("jsonb_build_object('period_quote', left(v_pq, 300))")
  // the full-date rule itself is untouched
  expect(migration).not.toContain('a day is never inferred from a month\', v_period')
})

test('no job, no number, no catalogue value, nothing dropped', () => {
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  expect(migration).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(migration).not.toMatch(/https?:\/\//)
  expect(migration).toMatch(/^-- Replaces: /m)
  expect(migration).toMatch(/^-- Retires: /m)
})
