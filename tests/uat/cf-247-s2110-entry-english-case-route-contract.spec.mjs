// Guards: COORD-S1 release 94 §4(a) (AdmitNow-Field-AcademicEntry, AdmitNow-Field-English): english and entry readers qualify on case sets
// (positives, must-be-empty cases, bound-job evidence, every required proof key) and a passed case qualification switches them on.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217195000_cf247_s2110_entry_english_case_route.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2110_entry_english_case_route.sql', 'utf8')

test('the live bodies are replaced only where they were read', () => {
  for (const s of ["('security.case_evidence_in_scope_v1(uuid,text,uuid)'::regprocedure, 'fd02c3547992c98041bbfd3db93848c8')",
    "('security.mapping_case_switch_v1(uuid,text,integer,text,timestamptz)'::regprocedure, '42eaf76d14d11c9f6d639f88f59f635a')",
    "('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure, 'f7d52c99ce818296b6f21b6a638e0c9e')",
    "('security.mapping_qualify_case_set_v1(uuid,integer,text,uuid,jsonb,boolean,text)'::regprocedure, '9bbcea22700261a09e543f0b44c82951')",
    "('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure, 'e75960c16f5a84523757e6edad549d33')",
    "('security.mapping_module_activate_service_v1(uuid,text,integer,text,text)'::regprocedure, '22979b9a546baac61bfc46ba2c893d60')"]) expect(code).toContain(s)
})

test('english and entry cases are kept beside fees and intakes cases and read together', () => {
  expect(code).toContain("module text not null check (module in ('english', 'entry'))")
  expect(code).toContain('check ((must_be_empty and expected is null) or (not must_be_empty and expected is not null))')
  expect(code).toContain('comment on table pipeline.mapping_qualify_field_cases is')
  expect(code).toContain('alter table pipeline.mapping_qualify_field_cases enable row level security;')
  expect(code).toContain('create or replace view pipeline.mapping_qualify_cases_all_v1 with (security_invoker = true) as')
  expect(code).toContain("if coalesce(p_module, '') not in ('fees', 'intakes', 'english', 'entry') then")
  expect(code).toContain('if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 5 then')
  expect(code).not.toContain("current_user <> 'postgres'")
})

test('an English positive needs the proof values and every check D74 reads, as JSON booleans', () => {
  expect(code).toContain("v_en_true text[] := array['international_view', 'source_allowed', 'quote_len', 'quote_on_page', 'band_range', 'overall_proved', 'minimum_proved'];")
  expect(code).toContain("v_en_false text[] := array['domestic_view', 'block_incomplete', 'excluded', 'bands_differ'];")
  expect(code).toContain("elsif (pr -> 'checks' -> 'reporting_year') is distinct from 'true'::jsonb and (pr -> 'checks' -> 'year_not_required') is distinct from 'true'::jsonb then")
  expect(code).toContain("elsif pr -> 'portable' is distinct from 'true'::jsonb then why := 'the English proof is not portable';")
  expect(code).toContain("ok := pr is null and jsonb_typeof(o -> 'ielts') is distinct from 'object';")
})

test('an entry positive needs a proven table, complete quoted rows, exact titles, its own rows and no absent row; no page text search', () => {
  expect(code).toContain("elsif o -> 'proven' is distinct from 'true'::jsonb then why := 'the entry table is not proven: '")
  expect(code).toContain("where not security.gdam_printed_v1(x ->> 'quote', x ->> 'min_grade') or not security.gdam_printed_v1(x ->> 'quote', x ->> 'qualification_name')) then")
  expect(code).toContain("elsif not security.jsonb_rows_contain_match_v1(c.expected -> 'rows', v_rows) then")
  expect(code).toContain("why := 'a row was read that the case says must be absent';")
  expect(code).toContain("ok := jsonb_array_length(v_rows) = 0; why := case when not ok then 'entry rows were read where none are expected' end;")
  expect(code).not.toMatch(/page_text_v1|output->>'text'/)
})

test('the qualifier judges the case modules of the job route and lists the rest as skipped', () => {
  expect(code).toContain("and replace((select r2.reader_route from pipeline.module_registry r2 where r2.module = c2.module), '-', '_') is not distinct from j.route")
  expect(code).toContain("'route', j.route, 'modules_skipped', to_jsonb(v_skipped));")
  expect(code).toContain('  for m in select x from unnest(v_on_route) x order by 1 loop')
  expect(code).not.toContain("j.route <> 'fields_v1'")
})

test('a registered, read entry source is in scope for entry; the switch-on sends english and entry cases to the case branch', () => {
  expect(code).toContain("if p_field = 'entry' and exists (select 1 from pipeline.entry_matrix_sources s where s.provider_id = p_provider and s.evidence_id = p_evidence and s.status = 'read') then")
  expect(code).toContain("r_case := case when p_module in ('fees', 'intakes', 'english', 'entry') then security.mapping_case_switch_v1(")
  expect(code).toContain("if p_module in ('english','entry','scholarships') and not coalesce((r_case ->> 'applies')::boolean, false) then")
  expect((code.match(/pipeline\.mapping_qualify_cases_all_v1 c where c\.provider_id = p_provider and c\.version = v_src/g) || []).length).toBe(1)
})

test('the rolled-back database test covers both modules, their refusals, scope, input and route', () => {
  for (const k of ["'(1) English did not pass: %'", "'(1) the English switch-on refused: %'", "'(2) % of 44 English flag mutations checked'",
    "'(2) the unproved reporting year was not refused: %'", "'(2) the changed result was not refused: %'", "'(2) the refused switch-on changed the active English version'",
    "'(3) entry did not pass: %'", "'(3) the English case was judged on the entry job: %'", "'(3) the entry switch-on refused: %'",
    "array['incomplete', 'grade_not_quoted', 'unproven', 'course_name']", "'(4) a read absent row was not refused'", "'(4) an unread expected row was not refused'",
    "'(5) an inactive registration is in scope for entry'", "'(5) % of 9 malformed expectations refused'",
    "'(5) a job whose route reads none of the case modules was judged: %'", 'CF-DBTEST-PASSED s2110']) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
