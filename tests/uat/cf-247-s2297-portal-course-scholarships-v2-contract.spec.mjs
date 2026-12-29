// Guards: CF-247 s2297 Portal-StudentCountryScholarships (Platform Admin 27 Dec 2026 10:17; COORD-S1 release 472 section 2): the server read portal_course_scholarships_v2 beside v1.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2297_portal_course_scholarships_v2.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2297_'))}`, 'utf8')
const T = fs.readFileSync('supabase/tests/s2297_portal_course_scholarships_v2.sql', 'utf8')
const code = M.replace(/^\s*--.*$/gm, '').replace(/--.*$/gm, '')

test('v2 sits beside v1: v1 is checked live and called first, so its sign-in, course check, intake years and totals hold; no country is v1 as it is', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m); expect(M).toMatch(/^-- Retires: nothing$/m)
  expect(code).toContain("oid = 'public.portal_course_scholarships_v1(uuid)'::regprocedure) is distinct from '")
  expect(code).not.toMatch(/create\s+or\s+replace\s+function\s+public\.portal_course_scholarships_v1\b/i)
  const body = code.slice(code.indexOf('as $function$'))
  expect(body.indexOf('public.portal_course_scholarships_v1(p_course_id)')).toBeLessThan(body.indexOf('with fit as'))
  expect(body).toContain("if v_country is null then return v_base || jsonb_build_object('country', null); end if;")
})

test('the country rule is read from both places, regions only from the reference tables; an unknown country is refused', () => {
  for (const s of ['unnest(f.nationalities)', "k.criterion_type = 'nationality' and k.status = 'active'", 'join ref.regions r on r.code = q', "raise exception 'country not found' using errcode = '22023'"]) expect(code).toContain(s)
  expect(code).toContain("array['named','open','check','other']")
})

test('sizes come from settings; grants are authenticated and the service role; nothing written, dropped or scheduled; no catalogue value; G3 untouched', () => {
  expect(code).toContain("security.portal_setting_v1('course_scholarships_max')")
  expect(code).toMatch(/revoke all on function public\.portal_course_scholarships_v2\(uuid, text\) from public, anon;/)
  expect(code).toMatch(/grant execute on function public\.portal_course_scholarships_v2\(uuid, text\) to authenticated, service_role;/)
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|insert\s+into|\bupdate\s+[a-z_]+\.|cron\.schedule/i)
  expect(code).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|\.edu\b|website_|zoho_|\bapi\./i)
  expect(code).not.toMatch(/'(IN|NP|AU|CN)'/)
})

test('the rolled-back test holds the order\'s cases and rolls back', () => {
  for (const s of ["'080229E', 'IN'", "'080229E', 'NP'", "'117557B', 'IN'", "'080729G', 'IN'", 'CF-DBTEST-PASSED s2297', 'insufficient_privilege', 'invalid_parameter_value']) expect(T).toContain(s)
  expect(T).toMatch(/^-- Guards: /)
  expect(T).not.toMatch(/create\s+temp|insert\s+into|\bupdate\s+[a-z_]+\./i)
})
