// Guards: CF-247 s1818 (COORD-20261208-436; Platform Admin 8 Dec 2026 10:5x, charter 5(e) answered; G3): a course is held as not currently offered only by the service route, only with no active official link, no bound page and no mention on its university's stored current course list; it is suspended (never deleted), logged with the reverse, capped by a setting, released by the reverse route or automatically when its page is bound again on a reader-rule basis.
// CF-247 s1818. supabase/migrations/20261213248300_cf247_s1818_course_offering_hold.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213248300_cf247_s1818_course_offering_hold.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: new table with comment, setting and reader rule, register rows, nothing dropped or deleted, no consumer object', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).not.toMatch(/website_v2_|website_v3_|website_edge_|zoho_edge_|\bapi\./)
  expect(body).toContain('comment on table pipeline.course_offering_holds is')
  expect(body).toMatch(/\('pipeline','courses\.offering_hold_max','[^']+',\s*\n\s*'[^']+',\s*\n\s*'number','100',1,1000,'courses',\d+,'D74','security\.course_offering_hold_v1'/)
  expect(body).toContain("('all', 'offering_release_bases', 'Bases that bring a not-offered course back',")
  for (const n of ['pipeline.course_offering_holds', 'security.course_offering_hold_v1', 'security.course_offering_release_v1', 'security.course_offering_auto_release_tg_v1']) expect(body).toContain(`'${n}', 'L4 admit', 'Admission',`)
})

test('the hold: service role only, capped, active courses with no link, no bound page, not on the stored course list; suspended, logged, reversible', () => {
  expect(body).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;")
  expect(body).toContain("v_max integer := greatest(1, security.pipeline_num_v1('courses.offering_hold_max', 100)::integer);")
  expect(body).toContain("v_why := 'has an active official link'")
  expect(body).toContain("v_why := 'has a bound page'")
  expect(body).toContain("v_why := 'no listed course list of its university'")
  expect(body).toContain("v_why := 'its code is printed on its university''s course list'")
  expect(body).toContain("v_why := 'its title is printed on its university''s course list'")
  expect(body).toContain("update catalogue.courses set lifecycle_status = 'suspended', updated_at = now() where id = c.id and lifecycle_status = 'active';")
  expect(body).toContain("v_why := 'the lifecycle is locked by hand';")
  expect(body).toContain("values ('courses', 'course_offering_hold', c.id::text,")
  expect(body).toContain("'reverse', format('select security.course_offering_release_v1(array[%L]::uuid[], <reason>, <actor>)', c.id)")
  expect(body).toContain("perform search.course_refresh_request_v1(v_held, 'course_offering_hold');")
  expect(body).toContain('grant execute on function security.course_offering_hold_v1(uuid[], jsonb, text, text) to service_role;')
})

test('release puts back the kept lifecycle; the automatic release follows a bound page on a rule basis and never fails the binding write', () => {
  expect(body).toContain("update catalogue.courses set lifecycle_status = h.before_lifecycle, updated_at = now() where id = p_course;")
  expect(body).toContain("revoke all on function security.course_offering_release_internal_v1(uuid, text, text) from public, anon, authenticated, service_role;")
  expect(body).toContain("and coalesce(security.reader_rule_v1(null, 'all', 'offering_release_bases', null), '[]'::jsonb) ? coalesce(new.identity_basis, '') then")
  expect(body).toContain("values ('courses', 'course_offering_auto_release_failed', new.course_id::text,")
  expect(body).toContain('create trigger course_offering_auto_release after insert or update of status, identity_basis on pipeline.coverage_course_pages')
})
