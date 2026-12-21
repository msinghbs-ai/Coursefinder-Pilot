// Guards: COORD-S1 release 115 item 1(a) and 1(b) (Engine-ReaderGateMaintenance; S3-FIELDCONFIG-2 19:16): a calendar date is written only for a
// course whose study level the calendar's declared scope names (the writer and the calendar fill gate), and a page-writer row dated from a
// calendar outside that scope is withdrawn only through the governed, reversible correction route with a receipt and both-consumer read-back.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

// s2127 is the second section of the release 115 §1 migration (one change, one dry run)
const FILE = fs.readFileSync('supabase/migrations/20261217197700_cf247_s2126_intake_rows_proofs.sql', 'utf8')
const MIG = FILE.slice(FILE.indexOf('-- CF-247 s2127 Engine-ReaderGateMaintenance'))
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2127_calendar_level_scope.sql', 'utf8')

test('the level-scope helper names the course\'s own study level code exactly; any other word cannot prove it', () => {
  expect(code).toContain('create or replace function security.calendar_level_in_scope_v1(p_course uuid, p_scope jsonb)')
  expect(code).toContain("where c.id = p_course and (p_scope -> 'levels') ? sl.code) then null")
  expect(code).toContain("then 'calendar_scope_level_unrecognised'")
  expect(code).toContain("else 'calendar_out_of_level_scope' end")
  expect(code).toContain("select v.mapping -> 'calendar' -> 'scope'")
  for (const f of ['calendar_level_in_scope_v1(uuid, jsonb)', 'intakes_calendar_scope_v1(uuid)', 'intake_row_correct_v1(uuid, text, text)'])
    expect(code).toContain(`revoke all on function security.${f} from public, anon, authenticated;`)
})

test('the writer drops an out-of-scope calendar date before any write (edited against the s2126 definition)', () => {
  expect(code).toContain("'92cd64f5fdf36d2a7024efeab2d8dda9'")
  expect(code).toContain("x.v->'calendar_scope' cscope,  -- CF-247 s2127")
  expect(code).toContain("v_cs := case when r.d is not null and r.kind in ('month', 'session') and jsonb_typeof(r.cscope) = 'object'")
  expect(code).toContain('      r.d := null;')
  expect(code).toContain("elsif v_cs is not null and (r.y is null or v_mon is null) then v_res := jsonb_build_object('outcome', 'held', 'reason', v_cs);")
  expect(code).toContain("jsonb_build_object('calendar_date_dropped', v_cs)")
  // the check sits before the writer's outcomes, inside the replacement text
  const nc = MIG.slice(MIG.indexOf('$nc$'), MIG.lastIndexOf('$nc$'))
  expect(nc.indexOf('security.calendar_level_in_scope_v1(r.course_id, r.cscope)')).toBeGreaterThan(0)
  expect(nc.indexOf('security.calendar_level_in_scope_v1(r.course_id, r.cscope)')).toBeLessThan(nc.indexOf('if not r.active then'))
})

test('the calendar fill gate holds a course outside the switched-on scope (edited against the definition read)', () => {
  expect(code).toContain("'457f5adddde1158dfcab2884839931ab'")
  expect(code).toContain('if security.calendar_level_in_scope_v1(i.course_id, security.intakes_calendar_scope_v1(i.provider_id)) is not null then')
})

test('the correction route: page-writer rows only, a proved fault, a fence, one reversible receipt, re-admit, publish, read-back', () => {
  expect(code).toContain('create or replace function security.intake_row_correct_v1(p_intake uuid, p_reason text, p_lane text)')
  expect(code).toContain("v_why := 'not_a_page_writer_row'")
  expect(code).toContain("v_why := 'use_intake_date_withdraw'")
  expect(code).toContain("v_why := 'locked'")
  expect(code).toContain("v_why := 'no_fault_proved'")
  expect(code).toContain('and it.result_reader_version = r.reader_version and it.fenced)')
  expect(code).toContain("v_f := security.mdg_governed_begin_v1('intake_correct:' || i.id, array[i.course_id], array['intakes'], null);")
  expect(code).toContain("update catalogue.course_intakes set status = 'withdrawn' where id = i.id;")
  expect(code).toContain("values ('intakes', 'intake_row_correct', i.id::text,")
  expect(code).toContain("'before', to_jsonb(i)")
  expect(code).toContain("'reverse', jsonb_build_object('reactivate', i.id)")
  expect(code).toContain("v_w := security.reader_job_admit_intakes_v1(v_job, v_f || jsonb_build_object('scope_courses', jsonb_build_array(i.course_id)));")
  expect(code).toContain("v_pub := security.gdam_publish_v1(array[i.course_id], 'courses', 'intakes');")
  expect(code).toContain("values ('intakes', 'intake_row_correct_refused', p_intake::text,")
})

test('the rolled-back test covers every case and fails on a missing prerequisite', () => {
  for (const k of ["array['in_scope', 'no_scope', 'out_of_scope', 'unrecognised', 'month_only', 'gate', 'correct', 'correct_no_fault', 'correct_not_page_row']",
    "'(%) a calendar date outside the scope was written: %'", "'(6) the gate did not hold the out-of-scope level: %'",
    "'(7) % reversible correction receipts keeping the previous row, not one'", "'(7) a second call was not refused not_active: %'",
    "'(%) a refused call wrote a correction receipt'", "'s2127-setup: ", 'CF-DBTEST-PASSED s2127'])
    expect(DBT).toContain(k)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(FILE.indexOf('-- CF-247 s2127 Engine-ReaderGateMaintenance')).toBeGreaterThan(FILE.indexOf('-- CF-247 s2126 Engine-ReaderGateMaintenance'))
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(code).not.toMatch(/'(bachelor|masters|diploma|undergraduate|postgraduate)[a-z_ ]*'/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
