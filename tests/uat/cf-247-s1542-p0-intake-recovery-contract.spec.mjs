// Guards: P0 intake recovery assignment (Platform Admin via SS-Pilot, 2 Dec 2026 23:20 AEDT; S3 audit INT-P0-03, 04, 06, 07, 08, 10): one change-gated calendar re-read route, an intake-calendar-only evidence selector that skips unchanged input, typed tier-policy versus day-budget holds released only on an input change, and a coverage read model with fixed-cohort arithmetic
// CF-247 S1542. supabase/migrations/20261212066000_cf247_s1542_p0_intake_recovery.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212066000_cf247_s1542_p0_intake_recovery.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('each replaced function is guarded by its live md5 and edited in place, fragment by fragment', () => {
  expect(code).toContain("<> 'e4edef8c2e7f1c5eda45eb47cd7e92d0' then")
  expect(code).toContain("<> 'b260c2356995e0b27b94d2fdd5f25a6a' then")
  expect(code).toContain("<> 'a80726604faaa697e9bfc90fb123812e' then")
  expect(code).toContain("raise exception 's1542: fragment % does not occur exactly once', i;")
})

test('INT-P0-03: the selector reads intake calendars only, verified edition first, and skips a document the same worker already read unchanged', () => {
  expect(code).toContain("where s.provider_id = p_provider_id and s.kind = 'intake_calendar' and a.storage_path is not null")
  const docs = code.slice(code.indexOf('create or replace function security.intake_evidence_docs_v1'), code.indexOf('revoke all on function security.intake_evidence_docs_v1'))
  expect(docs).not.toContain('english_policy')
  expect(code).toContain("row_number() over (order by case pp.status when 'approved' then 0 when 'proposed' then 1 else 2 end,")
  expect(code).toContain("and pg->>'url' = s.url and pg->>'sha256' = a.content_hash))")
  expect(code).toContain("v_docs := security.intake_evidence_docs_v1(c.o_provider_id, p_worker);")
  expect(code).toContain("'INT-P0-03: % non-calendar documents were selected'")
})

test('INT-P0-04: tier policy and day budget are typed apart; only an input change releases a tier-policy hold; existing rows keep their state', () => {
  expect(code).toContain("if v_tier in (0, 1) then v_outcome := 'resource_blocked'; v_reason := 'credits_refused';")
  expect(code).toContain("else v_outcome := 'HELD:TIER_POLICY'; v_reason := 'no_stored_source'; end if;")
  expect(code).toContain("where q.state = 'blocked' and q.outcome = 'HELD:TIER_POLICY'\n     and jsonb_array_length(security.intake_evidence_docs_v1(q.provider_id,")
  expect(code).toContain("'reclassified_from', 'HELD:BUDGET_GATE'")
  expect(code).toContain("'s1542 post-check: a reclassified hold changed state'")
  expect(code).toContain("'INT-P0-04: tier 2/3 result not held as tier policy: %'")
})

test('INT-P0-07: the re-read is one lane carrying the retiring cron command byte for byte; no cron is scheduled', () => {
  expect(code).toContain("select 'calendar-reread', 'worker_lane', 'calendar-reread', j.command, md5(j.command), '41 * * * *'")
  expect(code).not.toMatch(/cron\.schedule\(|cron\.alter_job\(/)
  expect(code).toContain("'INT-P0-07: the calendar re-read is not one lane with its cron row off'")
})

test('INT-P0-06 and INT-P0-08: Rule B stays provider-specific and a lost lease cannot write', () => {
  expect(code).toContain("security.pipeline_num_v1('intake_dates.month_unique_match', 0) <> 0")
  expect(code).toContain("'INT-P0-08: a stale claim was not refused: %'")
  expect(code).toContain("'s1542 post-check: the date planner changed'")
})

test('INT-P0-10: the coverage model counts distinct courses, gives N/A for N = 0 and starts the checkpoint cohort at zero change', () => {
  expect(code).toContain("'covered_pct', case when g.n > 0 then round(100.0 * g.dated_c / g.n, 2) end")
  expect(code).toContain("'INT-P0-10: coverage arithmetic fails for %: %'")
  expect(code).toContain("insert into pipeline.intake_coverage_checkpoints (checkpoint, course_id, country, intl_open, any_intake, dated, future_dated)")
  expect(code).toContain("comment on table pipeline.intake_coverage_checkpoints is")
  expect(code).toContain("if auth.uid() is null or security.current_role_rank() < 4 then raise exception 'Pipeline Operator role required'")
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
