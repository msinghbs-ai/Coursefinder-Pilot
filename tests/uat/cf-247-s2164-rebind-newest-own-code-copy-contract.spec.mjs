// Guards: COORD-S1 release 144 (a) (22 Dec 2026 23:52, P0; Engine-CourseLinks): a course page rebind binds the newest of the university's stored
// copies of the address (filed under the course, under its university, or unfiled with the university in their metadata) whose latest
// reading prints the course's own CRICOS code, and names the copy in its answer and event; the stored-copy identity step is unchanged.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217201200_cf247_s2164_rebind_newest_own_code_copy.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2164_rebind_newest_own_code_copy.sql', 'utf8')

test('replaced only from the read definition', () => {
  expect(code).toContain("where oid = 'security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure)")
  expect(code).toContain("is distinct from 'b9b01ffa710614597b017212288acf45' then")
  expect(code).toContain('create or replace function security.course_page_rebind_v1(p_course_id uuid, p_url text, p_basis text, p_reason text)')
})

test('the university\'s copies are searched and the newest own-code copy is bound', () => {
  const noTrail = code.replace(/--[^\n]*$/gm, '')
  expect(noTrail).toContain("and (e.entity_id = p_course_id or e.entity_id = v_pid or e.entity_id is null and e.metadata->>'provider_id' = v_pid::text)")
  expect(noTrail).toContain("and (coalesce(r.output->'cricos_codes', '[]'::jsonb) ? v_code or upper(coalesce(r.output->>'cricos', '')) = v_code)")
  expect(noTrail).toContain('order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1;')
  expect(noTrail).toContain('if security.cricos_code_ok_v1(v_pid, v_code) then')
})

test('the answer and the event name the copy; the guards of the old body are kept', () => {
  expect(code).toContain("v_res := 'identity cricos_code from stored evidence (copy ' || v_ev || ', captured '")
  expect(code).toContain("'reason', p_reason, 'identity', v_res, 'evidence_id', v_ev, 'captured_at', v_at), null);")
  expect(code).toContain("raise exception 'INVALID_INPUT: a course page address is required (none or a blank one was given)' using errcode = '22023';")
  expect(code).toContain("l.field in ('official_url', 'course_url')) then return 'locked'; end if;")
  expect(code).toContain("then return 'blocked'; end if;")
  expect(code).toContain('cross join lateral security.stored_copy_identity_v1(v_pid, z.id) i where i.course_id = p_course_id')
  expect(code).toContain("return case when v_old is not distinct from p_url then 'read again: ' else 'relinked: ' end || v_res;")
})

test('no catalogue value, nothing dropped or deleted, no consumer API, no temporary table, Decision 260 lines', () => {
  expect(code).not.toMatch(/swinburne|flinders|melbourne\.edu|rmit|https?:\/\//i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(code).not.toMatch(/temporary table|create temp /i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the rolled-back test proves the newer copies, the rebinds, the controls and the own code', () => {
  for (const k of ["'(1) the s1988 search already chose the newest own-code copy for all % sampled courses'",
    "'(2) course % bound to % (% %), expected the newest own-code copy %: %'", "'(2) the answer does not name the copy: %'", "'(2) a kept binding moved: course % from % to % (% %): %'",
    "'(2) no rebind event names copy % for course %'", "'(3) control course % moved from % to %: %'",
    "'(4) a bound copy does not print the own code: %'", "raise exception 'CF-DBTEST-PASSED s2164"]) expect(DBT).toContain(k)
  expect(DBT.replace(/^\s*--.*$/gm, '')).not.toMatch(/temporary table|create temp /i)
})
