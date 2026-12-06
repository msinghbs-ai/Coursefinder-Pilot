// Guards: CF-247 s1764 (COORD-20261207-342, Platform Admin 07 Dec 09:32, P0): a fee or intake of an earlier year is never current beside an active row of the reporting year (fees: same course, type and audience); it is superseded (fees) or made inactive (intakes), kept as history, never deleted, with locks and the write fence holding; triggers apply the rule whenever a reporting-year row becomes active; the reporting year is the setting-driven D74 year, never written; where no reporting-year row exists the Admin and v3 label the earlier year ("<year> fee, <reporting year> not yet published"); Website v2, Zoho v2 and the api schema unchanged (G3)
// CF-247 s1764. supabase/migrations/20261213180000_cf247_s1764_previous_year_fees.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213180000_cf247_s1764_previous_year_fees.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/d74_s1764_previous_year_fees.sql', 'utf8')
const UI = fs.readFileSync('src/CourseDetailPolish.jsx', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: Replaces and Retires lines; nothing dropped or deleted; no job or schedule; v2 and api untouched', () => {
  expect(M).toMatch(/^-- Replaces: security\.admin_course_fee_summary/m)
  expect(M).toMatch(/^-- Retires: two fee years active at once for one course, fee type and audience/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/cron\.schedule|website_v2_|zoho_v2_|zoho_edge_|website_edge_|\bapi\.[a-z_]+\(/i)
})

test('the reporting year comes from the clock and the D74 setting; no year is written', () => {
  expect(body).toContain("select extract(year from (now() at time zone 'Australia/Melbourne'))::integer\n         + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::integer")
  expect(body).not.toMatch(/\b20(2[5-9]|3\d)\b/)
})

test('the rule: earlier year superseded only beside an active reporting-year row of the same course, type and audience; kept as history', () => {
  expect(body).toContain("update catalogue.course_fees f set status = 'superseded', updated_at = now(),")
  expect(body).toContain("and exists (select from catalogue.course_fees n where n.course_id = f.course_id and n.fee_type = f.fee_type and n.audience is not distinct from f.audience\n                     and n.status = 'active' and n.fee_year = v_year)")
  expect(body).toContain("update catalogue.course_intakes i set status = 'inactive'")
  expect(body).toContain("'fees_held', v_fee_due - v_fee_done")
  expect(body).toContain("for each row when (new.status = 'active' and new.fee_year is not null) execute function security.course_previous_year_supersede_tg_v1();")
  expect(body).toContain("for each row when (new.status = 'active' and new.intake_year is not null) execute function security.course_previous_year_supersede_tg_v1();")
  expect(body).toContain('r := security.course_previous_year_supersede_v1(null);')
})

test('labels: Admin summary and v3 items carry year status and label; the course detail shows the label', () => {
  expect(body).toContain("'year_label', p_year || ' ' || coalesce(nullif(btrim(p_kind), ''), 'fee') || ', ' || security.d74_reporting_year_v1() || ' not yet published',")
  expect(body).toContain("'reporting_year',security.d74_reporting_year_v1(),  -- s1764 (COORD-342)")
  expect(body).toContain("return security.course_v3_year_status_v1(security.course_v3_fields_v1(p_item, v_course)); end if;  -- s1764")
  expect(UI).toContain("x.year_status==='previous_year'&&x.year_label?x.year_label:'Current Provider tuition'")
  expect(UI).toContain('<FeeUsed u={f.fee_used} ry={f.reporting_year}/>')
  expect(UI).toContain('`${u.year} fee, ${ry} not yet published`')
})

test('the integration fixture proves the rule, the trigger, the labels and v2 unchanged', () => {
  expect(T).toContain('T1.1 % earlier-year fees still active beside a % fee')
  expect(T).toContain('T3.2 the trigger did not supersede the earlier-year fee')
  expect(T).toContain("' fee, ' || v_ry || ' not yet published'")
  expect(T).toContain('T5.3 Website v2 changed shape')
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1764/)
})
