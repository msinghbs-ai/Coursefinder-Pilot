// Guards: COORD-S1 release 149 item 2 and release 150 (P0 telemetry, 24 Dec 2026; Engine-CoverageFreshness): a provider written by a governed
// writer, an archive or a settled Admit now unit is marked and rebuilt first by the coverage build (the same hour); provider_tuition, intakes and
// deadline count only under the reporting-year rule of security.field_closure_admitted_v1; a value held outside it is other_year or undated,
// never admitted.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217201600_cf247_s2168_coverage_freshness.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '').replace(/(^|\s)--\s.*$/gm, '$1')
const DBT = fs.readFileSync('supabase/tests/s2168_coverage_freshness.sql', 'utf8')

test('marks: an append-only table, statement triggers on the four written tables, archives and settled Admit now units', () => {
  expect(code).toContain('create table pipeline.course_coverage_marks (')
  expect(MIG).toContain("comment on table pipeline.course_coverage_marks is")
  for (const t of ['catalogue.course_fees', 'catalogue.course_intakes', 'catalogue.course_links', 'catalogue.course_english_requirements']) {
    expect(code).toContain(`create trigger course_coverage_mark_ins after insert on ${t} referencing new table as new_rows for each statement`)
    expect(code).toContain(`create trigger course_coverage_mark_upd after update on ${t} referencing new table as new_rows for each statement`)
    expect(code).toContain(`create trigger course_coverage_mark_del after delete on ${t} referencing old table as old_rows for each statement`)
  }
  expect(code).toContain('create trigger course_coverage_mark after insert or update of restored_at on pipeline.course_archives for each row')
  expect(code).toContain('when (old.finished_at is null and new.finished_at is not null) execute function security.course_coverage_mark_row_v1();')
  expect(code).not.toMatch(/insert into pipeline\.course_coverage_marks[^;]*on conflict|update pipeline\.course_coverage_marks/i)
})

test('the build takes marked providers first and settles exactly the marks it read', () => {
  expect(code).toContain("'a22cbcb614edbb5f9eb70be520ac6ed3'")
  expect(code).toContain('exists (select 1 from pipeline.course_coverage_marks m where m.provider_id = pc.provider_id) dirty')
  expect(code).toContain('sum(q.n) over (order by q.dirty desc, q.last_at nulls first, q.provider_id) run_n')
  expect(code).toContain('v_marks := array(select m.id from pipeline.course_coverage_marks m')
  expect(code).toContain('delete from pipeline.course_coverage_marks where id = any (v_marks);')
})

test('the reporting-year rule: international tuition of the year, a dated start of the year, a deadline of the year; held values are their own state', () => {
  expect(code).toContain("'f8ec9495a56835e99bfba020e5922242'")
  expect(code).toContain('v_yr int := security.d74_reporting_year_v1();')
  expect(code).toContain("and f.audience='international' and f.fee_year=v_yr) tuition,")
  expect(code).toContain('and i.intake_year=v_yr and i.start_date is not null) intakes,')
  expect(code).toContain('and i.intake_year=v_yr) deadline,')
  expect(code).toContain("when a.has then 'admitted'\n      when a.held is not null then a.held")
  expect(code).toContain("('provider_tuition', v.tuition, false, case when v.tuition_any then 'other_year' end)")
  expect(code).toContain("('intakes', v.intakes, false, case when v.intakes_dated_any then 'other_year' when v.intakes_any then 'undated' end)")
  expect(code).toContain("when 'other_year' then 'stale'")
  expect(code).toContain("when 'undated' then 'ambiguous'")
  expect(code).toContain("raise exception 's2168 read-back:")
})

test('the rolled-back test covers marking, the order, the states and the map', () => {
  for (const k of ["'s2168-setup: courses A %, B %, C %'", "m.source = 'course_links:update'", "m.source = 'course_archives:insert'",
    "m.source = 'admit_now_units:update'", 'r := security.course_coverage_build_v1();', "(3) course A provider_tuition is % (expected other_year)",
    "(3) course B intakes is % (expected undated)", "(3) course C provider_tuition is % (expected admitted)",
    '(3) % admitted intakes rows without a dated reporting-year start', 'CF-DBTEST-PASSED s2168']) expect(DBT).toContain(k)
})

test('no catalogue value, nothing dropped, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/https?:\/\/[a-z]|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b20[0-9]{2}\b/i)
  expect(code).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(code).not.toMatch(/create or replace function (public|api)\.|website_v2_|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(code).not.toMatch(/pg_temp|create temporary|_tmp_/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
