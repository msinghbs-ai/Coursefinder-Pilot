// Guards: CF-247 s1760 (COORD-20261207-332 and -346; Standing Charter 4, Rule B permanent, international courses inherit the official calendar): a D74 intake row for a named period or month is proven only against the university's approved, not-withdrawn calendar decisions of the reporting year: the period (or month) printed whole in the quote, exactly one matching approved start, and the same date from the calendar's own quote; no day inferred; otherwise held with a typed RULE_B_* reason; dated rows keep DATE_NOT_IN_QUOTE; held rows queued once on the recheck path; the receipt carries the calendar proof; nothing admitted by the migration
// CF-247 s1760. supabase/migrations/20261213200100_cf247_s1760_d74_rule_b_calendar.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213200100_cf247_s1760_d74_rule_b_calendar.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/d74_s1760_rule_b_calendar.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: Replaces and Retires lines; nothing dropped or deleted; no setting, job or schedule', () => {
  expect(M).toMatch(/^-- Replaces: the Rule B line of security\.d74_intake_proofs_v1/m)
  expect(M).toMatch(/^-- Retires: RULE_B_APPROVED_CALENDAR_REQUIRED holds at universities with an approved calendar/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate|update)\b/im)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings/i)
})

test('only approved, not-withdrawn decisions of the year; printed period or month; one start; same date; typed reasons', () => {
  expect(body).toContain("where d.provider_id = p_provider and d.verdict = 'approved' and d.withdrawn_at is null and d.edition_year = p_year")
  expect(body).toContain("if not v_printed then return jsonb_build_object('reason', 'RULE_B_PERIOD_NOT_IN_QUOTE'); end if;")
  expect(body).toContain("if coalesce(m.n, 0) = 0 then return jsonb_build_object('reason', 'RULE_B_NO_MATCHING_START'); end if;")
  expect(body).toContain("if m.n > 1 then return jsonb_build_object('reason', 'RULE_B_AMBIGUOUS_START'); end if;")
  expect(body).toContain("if m.dt is distinct from p_date then return jsonb_build_object('reason', 'RULE_B_DATE_CONFLICT', 'calendar_date', m.dt); end if;")
  expect(body).toContain("return jsonb_build_object('reason', 'RULE_B_APPROVED_CALENDAR_REQUIRED');")
})

test('the proof swaps only the Rule B line; dated rows keep their date check; the receipt carries the calendar proof', () => {
  expect(body).toContain("o text := $o$      when r.fact->>'kind' is distinct from 'dated' then 'RULE_B_APPROVED_CALENDAR_REQUIRED'$o$;")
  expect(body).toContain("security.d74_rule_b_v1(p_provider,p_year,r.fact->>'kind',r.fact->>'period',r.fact->>'quote',r.read_date)->>'reason',")
  expect(body).not.toContain('DATE_NOT_IN_QUOTE')
  expect(body).toContain("'rule_b',(select x from (select security.d74_rule_b_v1(p_provider,p_year,k,item.intake_label,item.quote,item.start_date) x")
  expect((body.match(/is not the expected one'; end if;/g) || []).length).toBe(2)
})

test('held rows are queued once on the recheck path, only where an approved calendar exists', () => {
  expect(body).toContain("where x.reason='RULE_B_APPROVED_CALENDAR_REQUIRED'")
  expect(body).toContain("and exists (select from pipeline.calendar_qualify_decisions c where c.provider_id=x.provider_id and c.verdict='approved'")
  expect(body).toContain('on conflict do nothing;')
})

test('the integration fixture proves the typed reasons, ambiguity, Wollongong rows and the queue', () => {
  expect(T).toContain("'RULE_B_DATE_CONFLICT'")
  expect(T).toContain("'RULE_B_AMBIGUOUS_START'")
  expect(T).toContain('T3.1 Wollongong job')
  expect(T).toContain('T4.1 no Wollongong Rule B row was queued')
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1760/)
})
