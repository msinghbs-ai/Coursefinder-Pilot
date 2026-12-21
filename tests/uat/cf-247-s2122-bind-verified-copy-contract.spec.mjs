// Guards: COORD (S2-COORD) release 107 P0-b (Engine-EvidenceRefresh; the general form of release 104 §4): a course is bound to one verified stored
// copy of the address it is already bound to only when the copy is of the same address, proves the course's identity (own CRICOS printed, or
// the stored-copy identity), passes course_page_check_v1 and is read as the international view a switched-on module declares; everything else is
// refused with a reason; every answer is logged; a binding is reversible; locks, blocks and pending Layer 4 link items are respected, never changed.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217196900_cf247_s2122_bind_verified_copy.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2122_bind_verified_copy.sql', 'utf8')

test('the route and its revert exist, closed to signed-in users', () => {
  expect(code).toContain('create or replace function security.course_page_bind_copy_v1(p_course uuid, p_evidence uuid, p_reason text, p_lane text)')
  expect(code).toContain('create or replace function security.course_page_bind_copy_revert_v1(p_event bigint, p_reason text)')
  expect(code).toContain('revoke all on function security.course_page_bind_copy_v1(uuid, uuid, text, text) from public, anon, authenticated;')
  expect(code).toContain('revoke all on function security.course_page_bind_copy_revert_v1(bigint, text) from public, anon, authenticated;')
  expect(code).toContain("raise exception 'INVALID_INPUT: a reason and the lane are required'")
})

test('only a copy of the same address, owned by the course or its university, read on the same bytes', () => {
  expect(code).toContain("if e.source_url is distinct from g.url then v_why := 'other_address';")
  // QA HOLDs 15:31: open evidence only; ownership tested IS TRUE (an explicit university entity counts)
  expect(code).toContain("if e.valid_to is not null and e.valid_to <= now() then v_why := 'closed_copy';")
  expect(code).toContain("or (e.entity_id is null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = c.provider_id)) is not true then")
  expect(code).toContain("r.evidence_sha256 = e.content_hash")
  // the address is never changed
  expect(code).toContain('update pipeline.coverage_course_pages set evidence_id = e.id, identity_basis = v_basis, read_status = \'read\', read_at = now()')
  expect(code).not.toMatch(/update pipeline\.coverage_course_pages set[^;]*\burl\s*=/)
})

test('GOLD2 identity on the copy, another printed code refused, then course_page_check_v1 and the declared international view', () => {
  expect(code).toContain('security.cricos_code_ok_v1(c.provider_id, v_code)')
  expect(code).toContain('security.stored_copy_identity_v1(c.provider_id, e.id)')
  expect(code).toContain("v_why := 'other_code';")
  expect(code).toContain("v_chk := security.course_page_check_v1(c.id, g.url, null, v_basis);")
  expect(code).toContain("nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null")
  expect(code).toContain("if o -> 'international_view' is distinct from 'true'::jsonb then")
  // QA HOLD 15:31: the read is tied to the declared view and the intended build (fenced, manifest version and digest)
  // the newest signed reading is selected first, then judged on build and manifest (QA HOLD 16:22)
  expect(code).not.toContain("and r.reader_build is not distinct from v_bld")
  expect(code).toContain("if o is null or v_build is distinct from v_bld or not coalesce(v_mfst, false) then")
  expect(code).toContain("and i.result_reader_version = r.reader_version and i.fenced\n                     and i.job_id = r.job_id)")
  expect(code).toContain("a ->> 'mapping_version' = v_ver::text and a ->> 'mapping_sha256' = v_ver_sha)")
  expect(code).toContain("v_why := 'no_read_under_declared_view';")
})

test('locks, blocks and pending Layer 4 link items are respected and never changed', () => {
  expect(code).toContain("l.field in ('official_url', 'course_url', 'all')) then")
  expect(code).not.toContain("l.field in ('official_url', 'course_url')) then")
  expect(code).toContain("v_why := 'layer4_pending';")
  expect(code).not.toMatch(/(insert into|update|delete from) pipeline\.(manual_locks|layer4_)/)
})

test('every answer is logged; a binding keeps what it replaced and is reversible once', () => {
  expect(code).toContain("values ('coverage', 'bind_copy_refused', 'course: ' || p_course,")
  expect(code).toContain("values ('coverage', 'bind_copy', 'course: ' || c.id,")
  expect(code).toContain("'old', jsonb_build_object('evidence_id', g.evidence_id, 'identity_basis', g.identity_basis, 'read_status', g.read_status, 'read_at', g.read_at)")
  expect(code).toContain("v_why := 'binding_changed_since'; end if;")
  // QA HOLDs 15:31: only the newest, unconsumed bind_copy event; the same protections as a bind before any restore
  expect(code).toContain("v_why := 'a_later_bind'; end if;")
  expect(code).toContain("v_why := 'already_reverted'; end if;")
  expect(code).toContain("values ('coverage', 'bind_copy_revert_refused', 'course: ' || g.course_id,")
  expect(code).toContain("values ('coverage', 'bind_copy_reverted', 'course: ' || g.course_id,")
})

test('the rolled-back test: refusals with bound false and a matching event, the move, admission, the revert guards', () => {
  for (const k of ["array['other_address', 'other_code', 'no_owner', 'other_university', 'closed_copy', 'view_changed', 'locked', 'locked_all', 'newer_read', 'other_job_fence', 'layer4_pending']",
    "if r -> 'bound' is distinct from 'false'::jsonb or r ->> 'refused' is null", "'(1) % has no matching refusal event: %'", "'(1) % changed the binding'",
    "update pipeline.evidence_artifacts set entity_id = p where id = e1;", "'(2) the verified international copy was not bound: %'",
    "security.reader_job_admit_intakes_governed_v1(jb, 's2122 rolled-back test')", "'(3) the governed writer did not admit % from the bound copy: %'",
    "array['locked', 'locked_all', 'blocked', 'layer4_pending']", "'(4) a revert past a new % was not refused: %'", "'(4) event 1 undid event 2: %'",
    "'(4) event 2 was not reverted: %'", "'(4) a second revert of event 2 was not refused: %'", 'CF-DBTEST-PASSED s2122'])
    expect(DBT).toContain(k)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
