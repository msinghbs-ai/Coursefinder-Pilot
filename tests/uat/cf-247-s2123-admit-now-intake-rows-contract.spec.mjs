// Guards: COORD-S1 release 111 §1, rescoped by release 113 §2 (Engine-ReaderGateMaintenance; MANDATE-ONDEMAND §3 and §5): a chosen course with
// no active intake row takes the cycle writer's insert path in the Admit now intakes phase (newest signed read of its bound page, own printed
// code, no non-international view), with a receipt per row, before the calendar date fill; the governed intake writer inserts a month-only entry
// as a month-only row with no day (Rule B), outcome month_only, never counted as a dated intake.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/20261217197200_cf247_s2123_admit_now_intake_rows.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2123_admit_now_intake_rows.sql', 'utf8')
const code = MIG.split('\n').filter((l) => !l.trimStart().startsWith('--')).join('\n')

test('both functions are edited only where they were read', () => {
  expect(code).toContain("'security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure, 'a6ed3bcf113527ef546f1dcdf3c53a51'")
  expect(code).toContain("'security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '4e2ab5c8541c2d45e57d626fc7df55fa'")
  expect(code).toContain("if v_c <> 1 then raise exception 's2123 pre-check: %: fragment % must occur exactly once (found %)'")
})

test('the writer keeps a month-only entry as a month-only row, never a day', () => {
  expect(code).toContain("where lower(coalesce(r.period, '')) ~ ('\\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\\M') having count(*) = 1);")
  expect(code).toContain("elsif r.d is null and r.y is not null and v_mon is not null then")
  expect(code).toContain("values (r.course_id, r.y, coalesce(r.period, to_char(make_date(r.y, v_mon, 1), 'FMMonth YYYY')), null, v_campus,")
  expect(code).toContain("else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y);")
  // the dated path and the no_date hold of every other undated entry stay
  expect(code).toContain("    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');$nc$")
})

test('Admit now takes the writer\'s insert path for a course with no row, before the calendar fill', () => {
  expect(code).toContain("v_nr := array(select x from unnest(p_courses) x where not exists (select 1 from catalogue.course_intakes i where i.course_id = x and i.status = 'active'));")
  expect(code).toContain("where z.output->>'intake_status' = 'read' and upper(coalesce(z.output->>'cricos', '')) = upper(z.course_code)")
  expect(code).toContain("and z.output->>'international_view' is distinct from 'false'")
  expect(code).toContain("v_w := security.reader_job_admit_intakes_v1(nj.job_id, v_nf || jsonb_build_object('scope_courses', to_jsonb(v_nc)));")
  expect(code).toContain("values ('intakes', 'admit_now_intake_insert', w->>'intake_id',")
  expect(code).toContain("else v := security.admit_now_hold_v1(v, 'MONTH_ONLY_NO_DAY'); end if;")
  // the order is checked inside the replacement text only: the same anchor comment is also the old fragment it replaces
  const ne = MIG.slice(MIG.indexOf('$ne$'), MIG.lastIndexOf('$ne$'))
  const ins = ne.indexOf('v_nr := array(')
  expect(ins).toBeGreaterThan(-1)
  expect(ins).toBeLessThan(ne.indexOf('  -- then the empty dates the intake dates writer can fill (the course'))
})

test('no catalogue value, nothing written or dropped', () => {
  expect(code).not.toMatch(/\b[0-9]{6}[A-Z]\b/)
  expect(code).not.toMatch(/https?:\/\//)
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(code).not.toMatch(/\b(January|February|March|April|June|July|August|September|October|November|December)\b/)
  expect(code).toContain('security.d74_build_drift_v1()')
})

test('the rolled-back database test proves the fill, month-only, identity, audience, lock and repeat', () => {
  for (const k of ["'(1) the dated intake % was not inserted: %'", "'(1) the receipt check passed a duplicated receipt'", "'(1) the receipt check passed a missing receipt'",
    "'(1) an inserted row does not read back for the consumers: %'", "'(1) a repeat run inserted again: % -> %, receipts % -> %'",
    "'(2) the month-only entry was not inserted as a month-only row: %'", "'(2) a month-only row was not held MONTH_ONLY_NO_DAY: %'",
    "'(%) a row was inserted: % (%)'", "'(%) the course is not held NO_INTAKE_ROW: %'",
    "array['dated', 'month_only', 'wrong_identity', 'wrong_audience', 'lock']", 'CF-DBTEST-PASSED s2123'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
  expect(DBT).not.toMatch(/\b[0-9]{6}[A-Z]\b/)
})
