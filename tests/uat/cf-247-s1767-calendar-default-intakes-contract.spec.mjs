// Guards: CF-247 s1767 (COORD-20261207-387 items 1, 2 and 4; Decision D80; engine defects 16 and 12): calendar.default_intakes gives one dated intake per calendar period of the reporting year when the course page prints none, each proven on the stored calendar evidence (quote on its page text, day and month printed, year) or held with a typed CALENDAR_* reason, and used by D74, its candidates, its receipt and the sample_only qualification; {year} in a url_pattern is the reporting year when picking qualification pages; a page_text_v1 result re-queues the page's held QUOTE_NOT_ON_PAGE rows; no reader build change; no year written; nothing dropped or deleted
// CF-247 s1767. supabase/migrations/20261213220000_cf247_s1767_calendar_default_intakes.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213220000_cf247_s1767_calendar_default_intakes.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/d74_s1767_calendar_default_intakes.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: Replaces and Retires lines; nothing dropped or deleted; no setting, job or schedule; no year written', () => {
  expect(M).toMatch(/^-- Replaces: the intake fact source and the quote line of security\.d74_intake_proofs_v1/m)
  expect(M).toMatch(/^-- Retires: course pages without printed intakes left empty/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate|update)\b/im)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings/i)
  expect(body).not.toMatch(/\b20(2[5-9]|3\d)\b/)
})

test('calendar facts only when the page prints none of the year and the mapping opts in', () => {
  expect(body).toContain("and exists (select from jsonb_array_elements(p_output->'intakes') i where i->>'year' = p_year::text) then p_output->'intakes'")
  expect(body).toContain("when coalesce(p_mapping->'calendar'->>'default_intakes', '') = 'true' and jsonb_typeof(p_mapping->'calendar'->'periods') = 'object' then")
  expect(body).toContain("'kind', 'calendar_default'")
})

test('the calendar proof is on the stored calendar evidence, with typed holds', () => {
  for (const r of ['CALENDAR_EVIDENCE_MISSING', 'CALENDAR_TEXT_MISSING', 'CALENDAR_QUOTE_NOT_ON_EVIDENCE', 'CALENDAR_DATE_NOT_IN_QUOTE']) expect(body).toContain(`'${r}'`)
  expect(body).toContain("where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.output->>'text' is not null order by r.recorded_at desc limit 1;")
  expect(body).toContain("and (a.entity_id = p_provider or exists (select from catalogue.courses c where c.id = a.entity_id and c.provider_id = p_provider));")
})

test('wired into D74 proof, candidates, receipt and qualification; {year} pages; quote recheck trigger', () => {
  expect(body).toContain("security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider,'intakes'),p_year,p.output)) with ordinality r(fact,ordinal)")
  expect(body).toContain("when r.fact->>'kind' = 'calendar_default' then coalesce(  -- s1767 (D80)")
  expect(body).toContain("or coalesce(security.d74_active_mapping_v1(p.id,'intakes')->'calendar'->>'default_intakes','')='true'))  -- s1767 (D80)")
  expect(body).toContain("'calendar',(select security.d74_calendar_default_v1(p_provider,p_year,f)")
  expect(body).toContain("jsonb_array_elements(security.d74_calendar_intakes_v1(v.mapping, v_year, sp.o)) z")
  expect(body).toContain("v_pat := replace(v_pat, '{year}', security.d74_reporting_year_v1()::text);")
  expect(body).toContain("after insert or update of status, output on pipeline.reader_job_results\n  for each row when (new.route = 'page_text_v1' and new.status = 'ok') execute function security.d74_quote_recheck_tg_v1();")
  expect((body.match(/is not the expected one'; end if;|are not the expected ones'; end if;/g) || []).length).toBe(7)
})

test('the integration fixture proves ANU calendar rows, typed holds, {year} pages and the recheck', () => {
  expect(T).toContain('T1.1')
  expect(T).toContain("'CALENDAR_DATE_NOT_IN_QUOTE'")
  expect(T).toContain('T3 ANU v8 {year} pattern still selects no page')
  expect(T).toContain('T4.2 % calendar rows still judged against the course page')
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1767/)
})
