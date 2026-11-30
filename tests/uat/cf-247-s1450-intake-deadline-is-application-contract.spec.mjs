// Guards: CF-247 s1450 (S2-Intakes, PC-20261130-1235-ALL-LANES): a calendar date becomes an intake's application deadline only when its own quote names an application close for admission; enrolment closes for continuing students, enrolment openings, census, fee, exchange, graduation and named-course deadlines are not admitted, and the deadlines already admitted that way are taken back by a deadline-only writer that keeps start dates, years and locks
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261202070000_cf247_s1450_intake_deadline_is_application.sql', 'utf8')

// the rule, reproduced from the migration so its decisions are checked on real quotes from approved calendars
const body = m.match(/create function security\.intake_deadline_is_application_v1[\s\S]*?\$function\$([\s\S]*?)\$function\$/)[1]
const res = [...body.matchAll(/(!?)~(\*?) '((?:[^']|'')*)'/g)].map(([, neg, ci, src]) => ({ neg: neg === '!', re: new RegExp(src.replace(/''/g, "'").replace(/\\m/g, '\\b').replace(/\\M/g, '\\b'), ci ? 'i' : '') }))
const isApplication = (q) => res.every(({ neg, re }) => re.test(q) !== neg)

test('the live definition is guarded and the new functions are created once', () => {
  expect(m).toContain("'3a811a4a2e5f710ce6194bee2b3a5fa2'")
  expect(m).toContain("to_regprocedure('security.intake_deadline_is_application_v1(text)') is not null")
  expect(m).toMatch(/^-- Replaces: security\.calendar_dated_periods_v2/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
  expect(res.length).toBe(5)
})

test('only quotes that name an application close for admission are deadlines', () => {
  for (const q of [
    'Applications close | 24 July 2026',
    'Sunday 21 February 2027 Applications close',
    '22 | Applications close for August Session, Short Session Calendar 2026',
    'ADMISSION KEY DATES - Direct applications close Friday, 27th February 2026',
    'Application Deadline | Aug 22',
    'For Semester 2, you’ll need to send in your application by the 11th of May.',
  ]) expect(isApplication(q), q).toBe(true)
  for (const q of [
    'On-time course enrolment closes | Sunday 25 April 2027 | For continuing students only',  // UniSC, 26 rows corrected
    'Enrolment opens | 9 November 2026',                                                       // SCU, 10 rows corrected
    'Census | 26 February 2026',
    'Last day to add units | 13 November 2026',
    'Last Day To Enrol: 5/2/2026',
    '13<br>Mar<br>Due date for payment of tuition fees and up-front HECS for Semester 1',
    '1 May | Last date to apply for alternative arrangements',
    '1 April | Exchange student application submission deadline for study in Semester two, 2027',
    'Application Deadline (Master of Teaching) | Dec 13 2026',
    'RPL Application Deadline (for new intake students) | Friday 26 February 2027',
    'Sept. 15, 2026 - Deadline to apply for Fall Graduation',
    'Early Bird Applications | 30 September 2026 | Submit and pay for your UAC application by this date to avoid the higher standard processing charge.',
    'Applications close for continuing students | 1 March 2027',
  ]) expect(isApplication(q), q).toBe(false)
})

test('the calendar periods keep a deadline row only when the rule holds; starts are unchanged', () => {
  expect(m).toContain("and (d.kind is distinct from 'deadline' or security.intake_deadline_is_application_v1(d.quote))")
  expect(m).toContain('where s.used')
})

test('the correction takes back only the planner-admitted deadline, with no lock, and does not look like a start withdrawal', () => {
  const w = m.match(/create function security\.intake_deadline_withdraw_v1[\s\S]*?end \$function\$;/)[0]
  expect(w).toContain('update catalogue.course_intakes set application_deadline = null where id = p_intake;')
  expect(w).not.toMatch(/insert into pipeline\.manual_locks/)
  expect(w).not.toMatch(/set intake_year|start_date = null/)
  expect(w).toContain("'deadline-withdrawal', 'deadline_withdrawn'")
  expect(w).toContain("'the catalogue no longer holds the deadline this process admitted'")
  expect(w).toContain("'the intakes are locked by hand'")
  expect(w).toContain('perform search.refresh_course_enrichment_scoped_v1(array[d.course_id], true);')
})

test('the one-off correction is exact, keeps the locks and is audited', () => {
  expect(m).toMatch(/if coalesce\(cardinality\(v_ids\), 0\) <> 36 then/)
  expect(m).toMatch(/if v_n <> 36 then/)
  expect(m).toContain("if (select count(*) from pipeline.manual_locks) <> v_locks then raise exception 'CF-247 s1450: manual locks changed'; end if;")
  expect(m).toContain("'intake_deadline_withdraw'")
  expect(m).not.toMatch(/\bdelete\b|\bdrop\b/i)
})
