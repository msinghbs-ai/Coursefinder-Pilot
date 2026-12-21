// Guards: COORD-S1 release 114 §2 and release 113 addendum §3 (Engine-EvidenceRefresh, a defect in the #2460 item): the selected-copy gate
// (security.course_page_bind_copy_v1) accepts the view a switched-on module declares - a marker, a declared query (the bound address plus exactly
// that query) or none - and a read under an earlier version with the same field block and page view; it still needs the international view from
// the read (JSON true) except for an audience-neutral intakes module (declared none, no fees or English module switched on); every other s2122
// check is unchanged. QA HOLD #2460 17:23: the s2122 rolled-back test fails on a missing prerequisite.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217197300_cf247_s2124_bind_copy_declared_view.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2124_bind_copy_declared_view.sql', 'utf8')
const DBT22 = fs.readFileSync('supabase/tests/s2122_bind_verified_copy.sql', 'utf8')

test('replaces the s2122 definition it was written against, closed to signed-in users, read back', () => {
  expect(code).toContain("md5(pg_get_functiondef('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure)) <> '4f71adbb16756c99afcc907865062770'")
  expect(code).toContain('create or replace function security.course_page_bind_copy_v1(p_course uuid, p_evidence uuid, p_reason text, p_lane text)')
  expect(code).toContain('revoke all on function security.course_page_bind_copy_v1(uuid, uuid, text, text) from public, anon, authenticated;')
  expect(code).toContain("raise exception 's2124 read-back: the declared-view gate is not the new definition'")
  expect(code).not.toContain('course_page_bind_copy_revert_v1(p_event')  // the revert is unchanged
})

test('the declared view: a marker first, then a declared query, then none; not_found is no view', () => {
  expect(code).toContain("order by array_position(array['marker', 'query', 'none'],")
  expect(code).toContain("when v.mapping -> 'page_view' ->> 'type' = 'query' and nullif(btrim(v.mapping -> 'page_view' ->> 'query'), '') is not null then 'query'")
  expect(code).toContain("coalesce(v.mapping -> 'page_view' ->> 'type', 'none') not in ('none', 'not_found') then 'marker'")
  expect(code).toContain("if v_pv is null then v_why := 'no_declared_view'; exit; end if;")
})

test('the address: the bound address, or exactly the bound address plus the declared query; the bound address never changes', () => {
  expect(code).toContain("v_qurl := g.url || case when position('?' in g.url) > 0 then '&' else '?' end || v_q;")
  expect(code).toContain("elsif v_qurl is not null and e.source_url = v_qurl then v_addr := 'declared_query';")
  expect(code).toContain("else v_why := 'other_address';")
  expect(code).not.toMatch(/update pipeline\.coverage_course_pages set[^;]*\burl\s*=/)
})

test('the read: newest fenced signed read on the intended build, under the switched-on version or one with the same block and page view', () => {
  expect(code).toContain('and i.job_id = r.job_id)')
  expect(code).toContain("v_mp ->> 'mapping_sha256' = encode(sha256(convert_to(mv.mapping::text, 'UTF8')), 'hex')")
  expect(code).toContain('security.mapping_module_digest_v1(c.provider_id, mv.version, v_mod) = v_act_dig')
  expect(code).toContain("and mv.mapping -> 'page_view' is not distinct from v_pv")
  expect(code).toContain("if o is null or v_build is distinct from v_bld or not coalesce(v_mfst, false) then")
})

test('the view: JSON true from the read, except an audience-neutral intakes module', () => {
  expect(code).toContain("v_neutral := v_kind = 'none' and v_mod = 'intakes'")
  expect(code).toContain("s2.module in ('fees', 'english'));")
  expect(code).toContain("if not v_neutral and o -> 'international_view' is distinct from 'true'::jsonb then")
})

test('identity, page check, locks, blocks, Layer 4 and logging are kept', () => {
  for (const k of ["v_why := 'other_code';", "v_why := 'identity_unproven';", 'security.course_page_check_v1(c.id, g.url, null, v_basis)',
    "l.field in ('official_url', 'course_url', 'all')) then", "v_why := 'blocked';", "v_why := 'layer4_pending';",
    "values ('coverage', 'bind_copy_refused', 'course: ' || p_course,", "values ('coverage', 'bind_copy', 'course: ' || c.id,"])
    expect(code).toContain(k)
  expect(code).not.toMatch(/(insert into|update|delete from) pipeline\.(manual_locks|layer4_)/)
})

test('the rolled-back tests: every shape, explicit setup failures', () => {
  for (const k of ["'none_dual', 'none_marker', 'none_false', 'none_absent', 'none_null', 'none_string', 'neutral', 'query', 'query_same',",
    "'query_other', 'not_found', 'same_block', 'same_block_other_view', 'other_code'", "if n is distinct from 14 then", "'s2124-setup: ",
    "'(%) a refusal changed the binding'", "'(%) the binding is not the copy on the unchanged address'", 'CF-DBTEST-PASSED s2124'])
    expect(DBT).toContain(k)
  // QA HOLD #2460 17:23: a missing prerequisite fails s2122 instead of passing the case by
  expect(DBT22).toContain("raise exception 's2122-setup: no stored copy of another address for the course'")
  expect(DBT22).toContain("raise exception 's2122-setup: the course code is not of the form the other_code case shifts'")
  expect(DBT22).not.toMatch(/if (other_ev is null|not found) then raise exception 's2122-undo'/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
