// Guards: CF-247 s1499 (Platform Admin 1 Dec 2026 10:45 AEDT, BL-1: Portal search v2 answers a typed course code with its course and puts an exactly typed title first; other answers unchanged; Portal stays on v1)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210030000_cf247_s1499_portal_search_v2_code_and_title.sql', 'utf8')
const fn = SQL.slice(SQL.indexOf('create or replace function catalogue.portal_course_search_v2('), SQL.indexOf('end $function$;', SQL.indexOf('create or replace function catalogue.portal_course_search_v2(')))

test('guarded on the live s1496 function; replaces it; nothing dropped outside its own temporary rows', () => {
  expect(SQL).toContain("md5(pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure)) <> 'aa61abe0a089c6e55e03dd42b04a99ba'")
  expect(SQL).toMatch(/-- Replaces: catalogue\.portal_course_search_v2 as created by 20261210010000 \(s1496\)/)
  expect(SQL.replace(fn, '')).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy)\b|\bdelete\s+from\b|cron\.schedule/i)
})

test('a word that is a course code (with a digit, through the lower-case code index) is a constraint, a chip, in the statement and in met[]', () => {
  expect(fn).toMatch(/v_codes := array\(select distinct w from unnest\(v_left\) w\s+where length\(w\) between 4 and 20 and w ~ '\[0-9\]'/)
  expect(fn).toContain('exists (select 1 from search.course_documents d where lower(d.course_code) = w and d.course_code is not null)')
  expect(fn.indexOf('-- 10a. s1499')).toBeLessThan(fn.indexOf('-- 11. spelling'))
  expect(fn).toContain("and (cardinality(v_codes) = 0 or lower(d.course_code) = any(v_codes))")
  expect(fn).toContain("'key', 'course_code', 'label', 'Course code '")
  expect(fn).toContain("if 'course_code' = any(v_removed) then v_codes := '{}'; end if;")
  expect(fn).toContain("case when cardinality(v_codes) > 0 then 'course_code' end], null))) card,")
})

test('an exactly typed title comes first in the ranking; the migration proves the rest answers as before', () => {
  expect(fn).toMatch(/row_number\(\) over \(order by \(v_qtitle is not null and security\.portal_fold_v1\(z\.title\) = v_qtitle\) desc, z\.score desc/)
  expect(SQL).toContain("if a is distinct from n then raise exception 'post-check:")
  expect(SQL).toContain("'q', '106623K'")
  expect(SQL).toContain("security.portal_fold_v1(r->'exact'->0->>'title') <> 'bachelor of business'")
  expect(SQL).toMatch(/key = 'search_function_version'\) is distinct from 'v1' then raise exception/)
})
