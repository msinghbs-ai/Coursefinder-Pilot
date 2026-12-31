// Guards: CF-247 s2364 Outcome-RecordWithRead (COORD-S1 release 650): the reader finish records one outcome per course and field it read; "not on this page" only for the proved, international, current own copy
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2364_outcome_record_with_read.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const at = sql.indexOf('create or replace function security.reader_job_outcomes_record_v1(p_job uuid)')
const body = sql.slice(at, sql.indexOf('end $function$;', at))

test('it writes through the existing table and adds no table, schedule or image', () => {
  expect(body).toContain('insert into pipeline.course_field_absence')
  expect(code).not.toMatch(/\bcreate table\b|cron\.schedule|\b(drop|truncate|delete from|create temp)\b/i)
  expect(code).not.toMatch(/website_v2_|zoho_edge_|website_edge_|schema api/i)
})

test('a negative needs the proved, current, international own copy with the module switched on', () => {
  expect(body).toContain("join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id and g.status = 'bound'")
  expect(body).toContain("if r.identity_basis is null then v_class := 'identity_unresolved'")
  expect(body).toContain('elsif r.evidence_sha256 is distinct from r.content_hash then')
  expect(body).toContain("elsif r.output -> 'international_view' is distinct from 'true'::jsonb then")
  expect(body).toContain("elsif v_mod is null then v_class := 'evidence_pending'; v_why := 'module_not_switched_on'")
  expect(body).toContain("v_neg := coalesce(v_status in ('no_fee_pattern', 'no_intake_pattern'), false)")
  expect(body).toContain("v_value := coalesce(v_status = 'read', false);")
  expect(body).not.toMatch(/v_neg := coalesce\(v_status in \([^)]*ielts/)
})

test("a failed read is pending, a value resolves, a person's decision is kept, the re-check time is a setting", () => {
  expect(body.indexOf("a.absence_class = any (v_keep)")).toBeLessThan(body.indexOf("if v_value then"))
  expect(body).toContain("v_class := 'evidence_pending'; v_why := 'read_failed:'")
  expect(body).toContain('update pipeline.course_field_absence set resolved_at = now()')
  expect(body).toMatch(/v_keep text\[\] := array\['not_offered_year', 'not_offered_pending', 'not_published_for_year', 'explicitly_not_stated', 'not_applicable'\]/)
  expect(body).toContain("security.pipeline_num_v1('absence.pending_recheck_hours', 24)")
})

test('the finish step calls it for fields_v1 by a guarded edit, and a fault never fails the finish', () => {
  expect(sql).toContain("'public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure, '4018dde0abdbc560a46a0cbb48d3c7c4'")
  expect(sql).toMatch(/if j\.route = 'fields_v1' then\s+begin\s+v_outcomes := security\.reader_job_outcomes_record_v1\(p_job\);\s+exception when others then/)
  expect(sql).toContain("revoke all on function security.reader_job_outcomes_record_v1(uuid) from public, anon, authenticated;")
})
