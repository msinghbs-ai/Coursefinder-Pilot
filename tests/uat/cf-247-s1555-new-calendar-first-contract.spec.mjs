// Guards: Platform Admin 3 Dec 2026 09:43 (MT-20261203-0840-calendar-recovery FAIL): Rule B qualification is asked in the same flow as a calendar approval (no person step), intake-dates-apply takes every newly approved university in its next run, focus countries (AU) first, and reports examined / produced / held by reason per university
// CF-247 S1555. supabase/migrations/20261212090000_cf247_s1555_new_calendar_first_and_rule_b_on_approval.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212090000_cf247_s1555_new_calendar_first_and_rule_b_on_approval.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('an approved intake calendar asks for Rule B at once, by any route, and earlier approvals are caught up', () => {
  expect(code).toContain('create or replace trigger provider_policy_proposals_calendar_rule_b after insert or update of status on pipeline.provider_policy_proposals')
  expect(code).toContain("if new.kind = 'intake_calendar' and new.status = 'approved' and (tg_op = 'INSERT' or old.status is distinct from 'approved') then")
  expect(code).toContain('on conflict (provider_id) do update set requested_at = now(), updated_at = now();')
  expect(code).toContain('where x.provider_id is null or x.checked_at is null or x.checked_at < a.decided_at')
})

test('focus countries come from the setting, never a code list', () => {
  expect(code).toContain("s.key = 'enrich.focus_countries'")
  expect(code).not.toMatch(/'AU'/)
  expect(code).toContain('order by (q.requested_at is null), not security.provider_in_focus_country_v1(q.provider_id), q.requested_at, q.checked_at nulls first')
})

test('the plan takes the first round of a newly approved university before anything else, focus countries first', () => {
  expect(code).toContain('(sets.served is null or sets.served < sets.approved_at) fresh, sets.focus_cc')
  expect(code).toContain('order by case when q.fresh and q.rnd = 1 then 0 when q.pdready then 1')
  expect(code).toContain('case when q.fresh and q.rnd = 1 and not q.focus_cc then 1 else 0 end,')
})

test('the apply reports per university and the rule keeps its result as one statement', () => {
  expect(code).toContain("'by_next_action', v_by, 'by_provider', v_pp);")
  expect(code).toContain("'examined', s.examined,")
  expect(code).toContain("'produced', s.produced, 'held_by_reason', s.held)")
  expect(code).toContain("set call_sql = $c$select security.intake_dates_apply_run_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int)$c$")
})

test('every edit is md5-guarded; nothing is dropped or deleted; no new cron', () => {
  for (const h of ['d271939e92325dffebc5bb192d5b99bd', '4370ca67e72952aa7bc44eae6c0090f9', 'f7878a421123db2d0f30477a836c8f0d']) expect(code).toContain(`'${h}'`)
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
  expect(code).not.toMatch(/cron\.schedule/)
})
