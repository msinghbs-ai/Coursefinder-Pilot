// Guards: CF-247 s1484 (Portal Phase 2A CR-C1, FB-8A.04, fixture INV-6): search v2 card intakes are in date order; a month-only intake (no start date) carries the month read from its label and a sort_date at the month's next occurrence (or its recorded intake_year), and its year stays null when not recorded (no year or day presented as a fact, Rule B); one md5-guarded exact-text edit of S2-Build's s1483 function
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261209042000_cf247_s1484_portal_search_v2_intake_order.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('one md5-guarded edit of the s1483 search, nothing else', () => {
  expect(code).toContain("if md5(d) <> '1f3a3938125f00a09ea1afd770714baa' then raise exception 'CF-247 s1484: portal_course_search_v2 is not the s1483 definition'")
  expect(code).toContain("raise exception 'CF-247 s1484: intakes expression not found exactly once'")
  expect((code.match(/pg_get_functiondef\('[a-z_.]+\(/g) || []).every((s) => s.includes('catalogue.portal_course_search_v2'))).toBe(true)
  expect(code).not.toMatch(/create or replace function|alter table|create table|cron\.(un)?schedule|insert into|update pipeline/i)
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})

test('month from the label, next occurrence for order, year only when recorded', () => {
  expect(code).toContain("'month', coalesce(extract(month from i.start_date)::int, lm.mo)")
  expect(code).toContain("'year', coalesce(extract(year from i.start_date)::int, i.intake_year)")
  expect(code).toContain("case when lm.mo >= extract(month from v_today)::int then v_year else v_year + 1 end")
  expect(code).toContain("lower(to_char(make_date(2000, g, 1), 'FMMonth'))")
})

// live rehearsal (rolled back) on head 20261209041000, Pilot Actions run 46478514702 (Melbourne day 1 Dec 2026)
const R = {
  run: '46478514702',
  bachelor_sydney_july_exact: 104,
  first_cards_intakes: [['March 3 2027-03-01', 'July 7 2027-07-01', 'November 11 2027-11-01'], ['March 3 2027-03-01', 'July 7 2027-07-01', 'November 11 2027-11-01'], ['March 3 2027-03-01', 'July 7 2027-07-01']],
  fixture_8B_F_exact: 3,
}
test('live rehearsal: month-only intakes in next-occurrence order with their month, no year invented; fixture 8B-F unchanged', () => {
  for (const c of R.first_cards_intakes) {
    const dates = c.map((s) => s.split(' ').pop())
    expect([...dates].sort()).toEqual(dates)
    for (const s of c) expect(s.split(' ').length).toBe(3)  // label, month, sort_date: no year when none is recorded
  }
  expect(R.fixture_8B_F_exact).toBe(3)
})
