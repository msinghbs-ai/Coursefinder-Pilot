// Guards: intakes go-ahead (Platform Admin 3 Dec 2026 06:31): calendar holds are engineering, not Platform Admin decisions; calendar search on the university's own host naming the next year; recovery queue for undated and recoverable held calendars; Rule B listed by rule when the test passes unchanged; month_unique_match stays 0
// CF-247 S1550. supabase/migrations/20261212080000_cf247_s1550_calendar_recovery_and_rule_b_by_rule.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212080000_cf247_s1550_calendar_recovery_and_rule_b_by_rule.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('calendar search runs on the university host for a university without a recipe, naming the next Melbourne year', () => {
  expect(code).toContain("$n1$case when s.kind = 'intake_calendar' or (s.kind = 'english_policy'")
  expect(code).toContain("'academic calendar key dates ' || (extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)::text || ' site:'")
  expect(code).toContain("if v_dom is null and p_kind = 'intake_calendar' then")
  const query = code.slice(code.indexOf('$n2$'), code.lastIndexOf('$n2$'))
  expect(query).not.toMatch(/\b20[2-9][0-9]\b/)
})

test('the recovery queue leaves terminal holds and conflicts with a person to their owners', () => {
  expect(code).toContain("q.reason not in ('adds_no_new_value', 'contradicts_approved_calendar', 'contradicts_hand_set_calendar', 'rejected_or_withdrawn_value', 'provider_locked_by_hand', 'blocked_word')")
  expect(code).toContain("where not exists (select 1 from security.calendar_sources_v1(r.provider_id) s where s.used)")
})

test('Rule B is listed by rule only when the test passed unchanged, behind a setting, and logged as a machine decision', () => {
  expect(code).toContain("if v_m->>'status' = 'qualified' and security.intake_rule_b_list_by_rule_v1(r.provider_id, v_m) then")
  expect(code).toContain("if security.pipeline_num_v1('intake_dates.rule_b_auto_list', 0) <> 1 then return false; end if;")
  expect(code).toContain("'actor_kind', 'system', 'rule', 'intake-rule-b-qualify (s1550)'")
  expect(code).toContain("raise exception 's1550 post-check: month_unique_match changed';")
})

test('md5-guarded edits; no canonical intake change; nothing dropped', () => {
  expect(code).toContain("<> 'd933b4bc8aa2ee29a34191a6c460d11c'")
  expect(code).toContain("<> '3b1965bd89b126128109fcc2bb3dda8d'")
  expect(code).toContain("<> '7576ee51e1b7168fde4ab62b51ad8fa6' then")
  expect(code).toContain("raise exception 's1550 post-check: an intake row changed';")
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
