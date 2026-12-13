// Guards: CF-247 RULE 0.1 approval "v7.2 close: reader gaps and self-recovery" (Platform Admin, by name, in writing, 10 Dec 2026 07:52 AEDT), item 1: the calendar recorder (security.calendar_decision_record_v1) reads the printed date forms a university's reader rule intakes.calendar_date_forms names (today's three forms when none is set) and proves the year from a whole heading line by intakes.calendar_year_heading_patterns; and (COORD addition v) intakes.year_sources may name mapping_year_context, read with the reader job (security.d74_year_source_v2); RULE 0.5 and 0.7: no university, address, year or phrase in the migration.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261214110000_cf247_v72close_calendar_date_forms.sql', 'utf8')
const APPROVAL = '"v7.2 close: reader gaps and self-recovery", approved by name, in writing, by the Platform Admin on 10 Dec 2026 07:52 AEDT'

test('the recorder reads the forms the rule names; with no rule row, today\'s three', () => {
  expect(M).toContain(APPROVAL)
  expect(M).toMatch(/^-- Replaces: security\.calendar_decision_record_v1 \(pg_get_functiondef md5 4aef317e3557822fcdc9f3fb57429c7a\)/m)
  expect(M).toMatch(/^-- Retires: nothing\.$/m)
  expect(M).toContain("if md5(pg_get_functiondef('security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure)) <> '4aef317e3557822fcdc9f3fb57429c7a' then")
  expect(M).toContain("('intakes', 'calendar_date_forms', 'Calendar date forms',")
  expect(M).toContain(`'enum_list', '["day_month", "month_day", "day_month_year_slash", "day_hyphen_month", "day_month_year_dot", "year_month_day"]'::jsonb, 1, 'forms',`)
  expect(M).toContain("array['day_month', 'month_day', 'day_month_year_slash'])  -- fixed: today's forms when no rule row is set")
  expect(M).toContain("when 'day_hyphen_month' then '(\\d{1,2})-(<mon>)(?:-(\\d{4}))?'")
  // the fixed pattern line is replaced by the provider's forms; the picked date is read by its own form
  expect(M).toContain("if regexp_count(v_def, '\\n  v_dm constant text := [^\\n]*\\n') <> 1 then")
  expect(M).toContain('  v_dm text := security.calendar_date_rx_v1(v_forms);')
  expect(M).toContain('    v_parts := security.calendar_date_parts_v1(v_best, v_forms);')
  expect(M).toContain("    if v_parts[3] is not null and v_parts[3] is distinct from extract(year from v_date)::int then")
  // the rolled-back read-back proves the hyphen form only when named
  expect(M).toContain("or regexp_substr('1-mar w10 7-mar semester 1 starts', security.calendar_date_rx_v1(array['day_month', 'month_day', 'day_month_year_slash'])) is not null")
  expect(M).toContain("security.calendar_date_parts_v1('01-march-2027', f) is distinct from array[1, 3, 2027]")
})

test('the year from a whole heading line the rule names, after the quote and a markdown heading, before the page title', () => {
  expect(M).toContain("('intakes', 'calendar_year_heading_patterns', 'Calendar year heading lines',")
  expect(M).toContain("btrim(l.line) ~* ('^(?:#{1,6}[[:space:]]*)?(?:' || replace(r.x, '{year}', p_year::text) || ')[[:space:]]*$')")
  const head = M.indexOf("elsif security.calendar_year_heading_v1(p_provider, v_text, p_edition) is not null then")
  const title = M.indexOf("      elsif coalesce(ev.ttl, '') ~ ('\\m' || p_edition || '\\M') then v_heading := ev.ttl; v_year_basis := 'page_title';  -- s1824 (item 2b)\n$n$")
  expect(head).toBeGreaterThan(0)
  expect(title).toBeGreaterThan(head)
  expect(M).toContain("v_year_basis := 'year_heading';")
  // the rule check refuses a heading pattern that does not name {year}
  expect(M).toContain("if p_field = 'intakes' and p_key = 'calendar_year_heading_patterns' and exists (select 1 from jsonb_array_elements_text(p_value) e where strpos(e, '{year}') = 0) then")
})

test('RULE 0.5 and 0.7: no university, address, year or phrase is written; no rule value is set by the migration', () => {
  const code = M.split('\n').filter((l) => !l.trim().startsWith('--')).join('\n')
  expect(code).not.toMatch(/https?:\/\//i)
  expect(code).not.toMatch(/la trobe|latrobe|academic year/i)
  expect(code).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v\d\(/)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('COORD addition (v): intakes.year_sources accepts mapping_year_context and the intake proof passes its reader job', () => {
  expect(M).toContain("   set allowed = allowed || '[\"mapping_year_context\"]'::jsonb,")
  expect(M).toContain("where field = 'intakes' and rule_key = 'year_sources' and not (allowed ? 'mapping_year_context');")
  expect(M).toContain("security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources-'quote',r.fact->>'quote',r.source_url,r.printed)")
  expect(M).toContain("'203e6f7cfe893e0898a6d0c994c8d016'")
})
