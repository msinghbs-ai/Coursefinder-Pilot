// Guards: CF-247 s2379 AdmitNow-WholeUniversity (S2-BUILD-FINISH-V743 §8c item 5): one Admit now call for a whole university with every field, through the existing route, one report at the end
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2379_admit_now_whole_university.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const call = sql.slice(sql.indexOf('create or replace function public.svc_admit_now_university_v1'), sql.indexOf('end $function$;', sql.indexOf('create or replace function public.svc_admit_now_university_v1')))

test('a further step of the same run: the existing route, no queue, job or schedule of its own', () => {
  expect(call).toContain('public.svc_basic_admit_now_v1(p_lane, jsonb_build_object(\'universities\'')
  expect(call).toContain('public.svc_basic_admit_now_v1(p_lane, jsonb_build_object(\'courses\'')
  expect(code).not.toMatch(/cron\.schedule|automation_catalogue|admin_job_kinds|\b(drop|truncate|delete from)\b/i)
  expect(code).not.toMatch(/insert into pipeline\.admit_now_(units|requests)/)
})

test('the fields are two settings; a field whose module is off is skipped by name; preview asks nothing', () => {
  expect(call).toContain("security.pipeline_list_v1('admit_now.university_fields', '[]'::jsonb)")
  expect(call).toContain("security.pipeline_list_v1('admit_now.named_course_fields', '[]'::jsonb)")
  expect(call).toContain("jsonb_build_object('field', f, 'why', 'module_not_switched_on')")
  // entry text is not asked by default: a held one would be asked too (S2-Acceptance, 1 Jan 2027 07:11)
  expect(code).toContain("jsonb_build_array('english', 'description')")
  expect(code).not.toMatch(/jsonb_build_array\([^)]*'entry_wording'/)
  expect(call).toMatch(/p_preview boolean default true/)
  expect(call.indexOf('if p_preview then')).toBeLessThan(call.indexOf('public.svc_basic_admit_now_v1('))
  expect(code).not.toMatch(/\[\s*'[^']*'\s*,\s*'[^']*'\s*,\s*'/)
})

test('one report per field, settled only when every request is; callers closed', () => {
  expect(sql).toContain("'settled', coalesce(v_running, 0) = 0")
  expect(sql).toContain("'not_on_this_page', coalesce((select a.k from a where a.field = f.field), 0)")
  expect(sql).toContain('revoke all on function public.svc_admit_now_university_v1(text, uuid, boolean) from public, anon, authenticated;')
  expect(sql).toContain('comment on table pipeline.admit_now_bundles is')
})
