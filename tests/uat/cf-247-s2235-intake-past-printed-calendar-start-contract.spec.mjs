// Guards: CF-247 s2235 Intake-PastPrintedCalendarStart (approved by name by COORD-S1 under item 2 of the Platform Admin's delegation list, release 396 §1, with 399 §5): a past date the course page prints for an intake's month that is exactly an approved main calendar start of one period P sends the row through the planner's existing named-period route with P; every other past date stays skipped; the plan reason names D, P, the calendar row and P's next start; two functions, no setting.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2235_intake_past_printed_calendar_start.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229970_cf247_s2235_intake_past_printed_calendar_start.sql', 'utf8')
const dbt = fs.readFileSync('supabase/tests/s2235_intake_past_printed_calendar_start.sql', 'utf8')

test('housekeeping, pre-flight on both live definitions, in-place patches with each anchor found once, read-back, grants kept; nothing dropped, deleted, scheduled or set', () => {
  expect(sql).toMatch(/^-- Replaces: security\.intake_page_date_v1 and security\.intake_dates_plan_v3 bodies, in place/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toContain("<> 'de956842ab53e842c7b4baaf578ff0f0' then")
  expect(sql).toContain("<> 'ebfbf7bf8e7c6a91aba91f04eab09559' then")
  expect(sql).toContain("raise exception 's2235: an anchor is not found exactly once in security.intake_page_date_v1'; end if;")
  expect(sql).toContain("raise exception 's2235: an anchor is not found exactly once in security.intake_dates_plan_v3'; end if;")
  expect((sql.match(/^  execute replace\(/gm) || []).length).toBe(2)
  expect(sql).toContain("<> '8f688eb3ecc8270ebdabd834ce42c9f0' then")
  expect(sql).toContain("<> 'd9b04ee820c1c05d579db93325e388aa' then")
  expect(sql).toMatch(/do \$rb\$[\s\S]*s2235 read-back: the grants moved[\s\S]*end \$rb\$/)
  const body = sql.replace(/^\s*--.*$/gm, '')
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|alter\s+table|create\s+table|insert\s+into|cron\.schedule/i)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\//i)
})

test('(1) the page date reader: a past date goes on to the label and P1; only one period\'s approved start names that period; every other past date keeps the old skip', () => {
  expect(sql).toContain("    if d < p_today then v_past := true;\n    else return jsonb_build_object('admit', false, 'skip', 'the course page prints ' || d || ', more than ' || p_ahead || ' months away (page date not admitted)'); end if;")
  expect(sql).toContain("  if not v_past then d := v_fut[1]; end if; v_y := extract(year from d)::int;")
  expect(sql).toContain("  if not v_past and exists (select 1 from pipeline.intake_date_rejections j")
  expect(sql).toContain("  if not v_past and exists (select 1 from pipeline.course_intake_date_events w")
  expect(sql).toContain("  if v_past and v_quote is null then\n    return jsonb_build_object('admit', false, 'skip', 'the course page prints ' || d || ', which is past (page date not admitted)');")
  expect(sql).toContain("    if v_p.proposal_id is not null and cardinality(v_p.periods) = 1 then\n      return jsonb_build_object('admit', false, 'next_of_period', v_p.periods[1], 'printed', d, 'quote', left(v_quote, 600), 'proposal_id', v_p.proposal_id,")
  // the corroboration is P1's own select, not a copy: the patch adds no calendar condition of its own
  expect(sql).not.toMatch(/\$r\d\$[^$]*pathway[^$]*\$r\d\$/)
})

test('(2) the planner: one elsif into the named-period route with P; the proof on the plan reason; nothing else in the route changes', () => {
  expect(sql).toContain("      elsif v_pd->>'next_of_period' is not null then")
  expect(sql).toContain("        v_named := array[v_pd->>'next_of_period']; rule := 'page-date-past-calendar-start';")
  expect(sql).toContain("    v_pp := null;\n    if v_page_admit and v_named is null and r.start_date is null and coalesce(v_raw, '') <> '' then")
  expect(sql).toContain("if v_pp is not null then reason := concat_ws('; ', v_pp || '; its next start ' || coalesce(v_start::text, v_year::text || ' (year only)'), reason); end if;")
})

test('the rolled-back test: the three shapes, the planner over every row skipped as past, the writer\'s own gate, the proof, no university named', () => {
  for (const s of ["'s2235 (c1): %'", "'s2235 (c2): %'", "'s2235 (c2b): %'", "'s2235 (a): the plan reason lacks the proof: %'", "'s2235 (b): a past start would be written: %'"]) expect(dbt).toContain(s)
  expect(dbt).toContain('v_gate := security.intake_fill_gate_v2(p.intake_id, p.periods, p.page_quote, p.deadline_quote, p.new_deadline is not null, v_fams,')
  expect(dbt).toMatch(/raise exception 'CF-DBTEST-PASSED s2235/)
  expect(dbt).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\//i)
})
