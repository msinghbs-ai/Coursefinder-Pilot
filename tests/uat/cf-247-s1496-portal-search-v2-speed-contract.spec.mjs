// Guards: CF-247 s1496 (Platform Admin 1 Dec 2026 07:29 and 08:02 AEDT, Task 1: Portal search v2 cold-call timeout 57014; results unchanged, Portal stays on v1)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210010000_cf247_s1496_portal_search_v2_speed.sql', 'utf8')
const S1495 = fs.readFileSync('supabase/migrations/20261209045500_cf247_s1495_portal_search_v2_safeupdate.sql', 'utf8')
const fnOf = (s) => s.slice(s.indexOf('create or replace function catalogue.portal_course_search_v2('), s.indexOf('end $function$;', s.indexOf('create or replace function catalogue.portal_course_search_v2(')))

test('guarded on the live s1495 function and the unchanged public entry; replaced, nothing retired or dropped', () => {
  expect(SQL).toContain("md5(pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure)) <> 'e221bb774a2e3876bbc5ec160bc34527'")
  expect(SQL).toContain("md5(pg_get_functiondef('public.portal_course_search_v2(jsonb)'::regprocedure)) <> '09bf8782edf7492dad4097237ec936cc'")
  expect(SQL).toMatch(/-- Replaces: catalogue\.portal_course_search_v2 as created by 20261209045500 \(s1495\)/)
  expect(SQL).toMatch(/-- Retires: nothing/)
  // outside the search function (whose own delete is on its call's temporary table), nothing is dropped or deleted
  expect(SQL.replace(fnOf(SQL), '')).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy)\b|\bdelete\s+from\b|cron\.schedule/i)
  expect(SQL).not.toMatch(/create or replace function public\./)
})

test('the replacement must answer exactly as the function it replaces, query by query, and the Portal stays on v1', () => {
  expect(SQL).toContain("'FUNCTION catalogue.portal_course_search_v2(', 'FUNCTION pg_temp.s1496_v2_before('")
  expect(SQL).toMatch(/foreach q in array array\['MBA in Sydney', 'Bachelor of Nursing in Melbourne under \$40,000 per year', 'MBA', 'University of Sydney nursing'/)
  expect(SQL).toContain('if a is distinct from n then')
  expect(SQL).toMatch(/key = 'search_function_version'\) is distinct from 'v1' then raise exception/)
})

test('three edits only: fee inline, provider names by an indexed first word, city by an indexed fold', () => {
  const now = fnOf(SQL), was = fnOf(S1495)
  expect(now).not.toMatch(/portal\.primary_fee_v1\(/)
  expect(was).toMatch(/portal\.primary_fee_v1\(/)
  expect(now).toMatch(/security\.portal_first_word_v1\(p\.display_name\)[\s\S]*security\.portal_first_word_v1\(p\.canonical_name\)[\s\S]*security\.portal_first_word_v1\(p\.short_name\)/)
  expect(now).toContain('where security.portal_fold_v1(p.primary_city) = any(v_cities));')
  expect(now).not.toMatch(/lower\(ca\.city\) like '%' \|\| replace\(vc/)
  // the rest of the function is unchanged: both UPDATEs keep their WHERE (s1495), the scrub comes first (S6c)
  expect((now.match(/update pg_temp\.portal_v2_pass set [^;]*where true;/g) || []).length).toBe(2)
  expect(now).toContain('security.portal_query_scrub_v1(')
  for (const ix of ['providers_portal_first_word_display_idx', 'providers_portal_first_word_canonical_idx', 'providers_portal_first_word_short_idx', 'providers_portal_fold_primary_city_idx', 'campuses_portal_fold_city_idx', 'campuses_postcode_idx']) {
    expect(SQL).toContain(`create index if not exists ${ix} on`)
    expect(SQL).toContain(`comment on index catalogue.${ix} is`)
  }
  // inlinable and index-matchable: immutable SQL with no SET clause
  expect(SQL).toMatch(/create or replace function security\.portal_first_word_v1\(p text\) returns text language sql immutable parallel safe as \$function\$/)
})
