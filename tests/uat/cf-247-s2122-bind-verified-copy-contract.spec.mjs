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
  expect(code).toContain("if not (e.entity_id = c.id or (e.entity_id is null and e.metadata ->> 'provider_id' = c.provider_id::text)) then v_why := 'other_owner';")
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
})

test('locks, blocks and pending Layer 4 link items are respected and never changed', () => {
  expect(code).toContain("l.field in ('official_url', 'course_url')) then")
  expect(code).toContain("v_why := 'layer4_pending';")
  expect(code).not.toMatch(/(insert into|update|delete from) pipeline\.(manual_locks|layer4_)/)
})

test('every answer is logged; a binding keeps what it replaced and is reversible once', () => {
  expect(code).toContain("values ('coverage', 'bind_copy_refused', 'course: ' || p_course,")
  expect(code).toContain("values ('coverage', 'bind_copy', 'course: ' || c.id,")
  expect(code).toContain("'old', jsonb_build_object('evidence_id', g.evidence_id, 'identity_basis', g.identity_basis, 'read_status', g.read_status, 'read_at', g.read_at)")
  expect(code).toContain("'refused', 'binding_changed_since'")
  expect(code).toContain("values ('coverage', 'bind_copy_reverted', 'course: ' || g.course_id,")
})

test('the rolled-back test: refusals, the move to the international copy, admission by the governed writer, the revert', () => {
  for (const k of ["'(1) a copy of another address was not refused: %'", "'(1) a copy printing only another code was not refused: %'",
    "'(1) a locked link was not refused: %'", "'(1) a pending Layer 4 link item was not respected: %'", "'(1) a refusal was not logged'",
    "'(2) the verified international copy was not bound: %'", "'(2) the binding is not the copy on the same address'",
    "security.reader_job_admit_intakes_governed_v1(jb, 's2122 rolled-back test')", "'(3) the governed writer did not admit % from the bound copy: %'",
    "'(4) the binding was not reverted: %'", "'(4) a second revert was not refused: %'", 'CF-DBTEST-PASSED s2122'])
    expect(DBT).toContain(k)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
