// Guards: CF-247 s2364 Outcome-RecordWithRead (COORD-S1 release 650; S1-Acceptance HOLD 19:13): the reader finish records one outcome per course and field it read; "not on this page" only where a working pattern looked with the switched-on version and the copy prints nothing of the field
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2364_outcome_record_with_read.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const at = sql.indexOf('create or replace function security.reader_job_outcomes_record_v1(p_job uuid)')
const body = sql.slice(at, sql.indexOf('end $function$;', at))
const dbtest = readFileSync('supabase/tests/s2364_outcome_record_with_read.sql', 'utf8')

test('it writes through the existing table and adds no table, schedule, image or word list', () => {
  expect(body).toContain('insert into pipeline.course_field_absence')
  expect(code).not.toMatch(/\bcreate table\b|cron\.schedule|\b(drop|truncate|delete from|create temp)\b/i)
  expect(code).not.toMatch(/website_v2_|zoho_edge_|website_edge_|schema api/i)
  expect(code).not.toMatch(/\[\s*'[^']*'\s*,\s*'[^']*'\s*,\s*'/)
})

test('(a) "no pattern" is a setting needed, never a negative', () => {
  expect(body).toContain("elsif coalesce(v_status, '') like 'no\\_%\\_pattern' then v_class := 'evidence_pending'; v_why := 'setting_needed:' || v_status;")
  expect(body).toContain("elsif v_status is distinct from 'no_match' then v_class := 'evidence_pending'")
  expect(body.indexOf("like 'no\\_%\\_pattern'")).toBeLessThan(body.indexOf("v_class := 'not_on_this_page'"))
})

test('(b) a negative needs the switched-on version the job read with', () => {
  expect(body).toContain("select (e ->> 'mapping_version')::int into v_job_ver from jsonb_array_elements(coalesce(m.mappings, '[]'::jsonb)) e")
  expect(body).toContain("elsif v_job_ver is distinct from v_mod then v_class := 'evidence_pending'")
})

test('(c) a negative needs the copy to print nothing of the field: no target year, and for fees no amount marker on the whole page text', () => {
  expect(body).toContain("elsif f = 'intakes' then\n            v_class := 'evidence_pending'; v_why := 'setting_needed:start_markers';")
  expect(body).toContain("elsif m.fee_year is distinct from security.d74_reporting_year_v1() then")
  expect(body).toContain("(r.output -> 'year_presence' ->> 'fees_absent') is distinct from 'true'")
  expect(body).toContain("t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from r.content_hash")
  expect(body).toContain("rr.rule_key = 'schedule_amount_marker_patterns' and rr.state = 'active'")
  expect(body).toContain("v_why := 'page_text_not_read_whole'")
  expect(body).toContain("exists (select 1 from unnest(v_markers) mk where v_text ~ mk) then v_class := 'evidence_pending'; v_why := 'amount_printed'")
  expect(body).toContain("elsif f = 'english' then v_class := 'evidence_pending'")
})

test('(d) the database test has a case for each, with placeholder text only', () => {
  for (const c of ['-- (a)', '-- (b)', '-- (c)', '-- (N)', '-- (Y)', '-- (S)', '-- (E)', '-- (D)', '-- (V)', '-- (F)']) expect(dbtest).toContain(c)
  expect(dbtest).toContain("raise exception 'CF-DBTEST-PASSED s2364")
})

test('rows of another kind stand; the re-check time is a setting; the finish step calls it by a guarded edit and never fails on it', () => {
  expect(body).toContain("not (a.absence_class = 'evidence_pending' or a.absence_class = 'identity_unresolved' or a.absence_class = 'not_on_this_page'")
  expect(body.indexOf('n_kept := n_kept + 1; continue;')).toBeLessThan(body.indexOf('if v_value then'))
  expect(body).toContain("security.pipeline_num_v1('absence.pending_recheck_hours', 24)")
  expect(sql).toContain("'public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure, '4018dde0abdbc560a46a0cbb48d3c7c4'")
  expect(sql).toMatch(/if j\.route = 'fields_v1' then\s+begin\s+v_outcomes := security\.reader_job_outcomes_record_v1\(p_job\);\s+exception when others then/)
  expect(sql).toContain('revoke all on function security.reader_job_outcomes_record_v1(uuid) from public, anon, authenticated;')
})
