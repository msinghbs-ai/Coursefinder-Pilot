// Guards: CF-247 s2323 Fees-ShowYearInForce (COORD-S1 releases 520 section 2 and 522 section 2; UPDATE-CYCLE-V743.md section 4): the v3 feeds show the fee of the year a student would start, with the
// next year's fee beside it and never as current; the year comes from the course's own next start, not from the calendar's turn; a first-year fee is named and never made annual; an earlier year's fee or
// start is not taken off while that year is still in force; v2 stays frozen.
// Database half: supabase/tests/s2323_fees_show_year_in_force.sql (the live fee writer, both feeds, search, sync, export, the turn of the year).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
const DIR = 'supabase/migrations', FILE = fs.readdirSync(DIR).find((f) => f.includes('_s2323_')), M = fs.readFileSync(`${DIR}/${FILE}`, 'utf8')
const T = fs.readFileSync('supabase/tests/s2323_fees_show_year_in_force.sql', 'utf8')
const code = M.replace(/^\s*--.*$/gm, '')
const fn = (name) => { const i = code.indexOf(`function ${name}(`); expect(i, name).toBeGreaterThan(-1); return code.slice(i, code.indexOf('$function$;', i) + 1 || code.indexOf('$function$\n;', i)) }

test('the year in force is the course\'s own next start; the lead days are a setting; no year and no reporting year in it', () => {
  const f = fn('security.course_year_in_force_v1')
  expect(f).toContain("i.start_date >= o.d or (i.start_date is null and i.intake_year >= o.y)")
  expect(f).toContain("security.pipeline_num_v1('fees.year_in_force_lead_days', 120)")
  expect(f).toContain("at time zone 'Australia/Melbourne'")
  expect(f).not.toContain('reporting_year')
  expect(code).not.toMatch(/\b20(2[5-9]|3\d)\b/)
  expect(M).toMatch(/'fees\.year_in_force_lead_days', '[^']+',[\s\S]*?'number', '120'::jsonb, 0, 365, 'days'/)
})

test('the later fee stands beside the shown one, never as current; both are worked out by v2\'s own function', () => {
  const f = fn('security.course_v3_fee_in_force_v1')
  expect(f.match(/api\.website_v2_tuition\(o\)/g)).toHaveLength(2)
  expect(f).toContain("when v_year = v_yif then 'current' when v_year > v_yif then 'next_year' end")
  expect(f).toContain("e.y > v_yif and e.y = e.nearest")
  expect(f).toContain("jsonb_build_object('year_in_force', v_yif,")
  expect(f).toContain("'next_year', case when v_next is not null then")
})

test('a first-year fee is named; its annual amount is not filled', () => {
  const f = fn('security.course_v3_fee_in_force_v1')
  expect(f.match(/jsonb_build_object\('basis', 'first_year'\)/g)).toHaveLength(2)
  expect(f).not.toMatch(/jsonb_build_object\([^)]*'annual_amount'/)
  expect(T).toContain("t->>'basis' = 'first_year' and (t->>'annual_amount' is not null or t->>'amount' is null)")
})

test('every v3 course answer takes it, each edit guarded by the live definition; v2, the api schema and Zoho v2 are not redefined', () => {
  for (const s of ['public.website_v3_course_item_r28(jsonb)', 'public.website_v3_course_search_core(jsonb,integer,integer,text)', 'public.zoho_v3_sync(text,boolean,text[],integer)', 'public.zoho_v3_export_page(text,integer)',
    'security.course_previous_year_supersede_v1(uuid[])']) expect(M).toMatch(new RegExp(`\\('${s.replace(/[.()[\]]/g, '\\$&')}', '[0-9a-f]{32}'\\)`))
  expect(code).toContain("if (length(d) - length(replace(d, x.a, ''))) <> x.n * length(x.a) then raise exception")
  expect(code).not.toMatch(/create (or replace )?function (api\.|public\.(website_v2|zoho_v2|zoho_edge|website_edge))/i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('an earlier year\'s fee or start is taken off only when the course\'s own year in force has reached the reporting year', () => {
  expect(code).toContain("('security.course_previous_year_supersede_v1(uuid[])', 2, $a$where f.status = 'active' and f.fee_year < v_year and$a$")
  expect(code).toContain('and security.course_year_in_force_v1(f.course_id) >= v_year and$b$')
  expect(code).toContain('and security.course_year_in_force_v1(i.course_id) >= v_year and$b$')
})

test('the fee year gate does not call a year still in force older than the next year already held', () => {
  expect(code).toContain('$b$when v_held is not null and new.fee_year < v_held and new.fee_year < security.course_year_in_force_v1(new.course_id) then')
  expect(code).toContain("('security.gate_fee_year_tg()', 'bbfbb227fe2f390c6705435c04849bae')")
})

test('the target year setting may be 0; its value is not touched', () => {
  expect(code).toContain("set min_value = 0 where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead' and kind = 'number' and min_value = 1;")
  expect(code).not.toMatch(/update pipeline\.platform_toolset_settings set value/)
  expect(T).toContain('(523) target year % with 0, % with 1')
})

test('the database test goes through the live writer and proves the fee lines of section 7 and the turn of the year', () => {
  expect(T.match(/security\.native_fee_admit_v1\(/g).length).toBeGreaterThanOrEqual(5)
  for (const s of ['(1) website', '(1) the two feeds differ', '(1) Zoho sync', '(1) the export line', '(2) %', '(7) an unchanged reading wrote something', '(8) a refused value changed the feed', '(1b) after the turn', '(3) after the last start']) expect(T).toContain(s)
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s2323/)
})
