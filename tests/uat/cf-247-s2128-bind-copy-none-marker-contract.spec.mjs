// Guards: COORD-S1 release 115 §2 and release 116 item 2 (Engine-EvidenceRefresh; S3-Build QA HOLDs on #2462, 21 Dec 2026 20:18:47): the
// selected-copy gate (security.course_page_bind_copy_v1) counts page_view type none as a declared view only with a non-blank marker, needs the
// read's international_view as JSON true on every path (no audience-neutral exemption), and for none takes only a read under the switched-on
// version's own digest; the same-block equivalence stays for a marker or a declared query; every other check is unchanged.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217197600_cf247_s2128_bind_copy_none_marker.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2128_bind_copy_none_marker.sql', 'utf8')

test('replaces the s2124 definition it was written against, closed to signed-in users, read back', () => {
  expect(code).toContain("md5(pg_get_functiondef('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure)) <> '1357868045b70e4262709ed7b896af28'")
  expect(code).toContain('create or replace function security.course_page_bind_copy_v1(p_course uuid, p_evidence uuid, p_reason text, p_lane text)')
  expect(code).toContain('revoke all on function security.course_page_bind_copy_v1(uuid, uuid, text, text) from public, anon, authenticated;')
  expect(code).toContain("raise exception 's2128 read-back: the declared-view gate is not the new definition'")
  expect(code).toContain("if exists (select from security.d74_build_drift_v1()) then raise exception 's2128 read-back: build drift is not empty'")
})

test('none is a declared view only with a non-blank marker (QA HOLD 1)', () => {
  const none = "when coalesce(v.mapping -> 'page_view' ->> 'type', 'none') = 'none' and nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null then 'none' end"
  expect(code.split(none).length - 1).toBe(2)  // the selected kind and the filter
  expect(code).not.toContain("when coalesce(v.mapping -> 'page_view' ->> 'type', 'none') = 'none' then 'none' end")
  expect(code).toContain("if v_pv is null then v_why := 'no_declared_view'; exit; end if;")
})

test('no audience-neutral exemption: JSON true from the read on every path (QA HOLD 2)', () => {
  expect(code).not.toContain('v_neutral boolean')
  expect(code).not.toContain('v_neutral :=')
  expect(code).toContain("position('v_neutral' in d) > 0")  // the read-back refuses a definition that still has it
  expect(code).not.toContain("s2.module in ('fees', 'english')")
  expect(code).toContain("if o -> 'international_view' is distinct from 'true'::jsonb then")
})

test('none reads under the switched-on version only; the same-block equivalence stays for a marker or a query (QA HOLD 3)', () => {
  expect(code).toContain('and (mv.version = v_ver')
  expect(code).toContain("or (v_kind <> 'none' and v_act_dig is not null and security.workflow_requalify_block_v1(mv.mapping, v_mod) is not null")
  expect(code).toContain("v_mp ->> 'mapping_sha256' = encode(sha256(convert_to(mv.mapping::text, 'UTF8')), 'hex')")
  expect(code).toContain("and mv.mapping -> 'page_view' is not distinct from v_pv")
})

test('address, identity, page check, locks, blocks, Layer 4 and logging are kept', () => {
  for (const k of ["elsif v_qurl is not null and e.source_url = v_qurl then v_addr := 'declared_query';", "else v_why := 'other_address';",
    "v_why := 'other_code';", "v_why := 'identity_unproven';", 'security.course_page_check_v1(c.id, g.url, null, v_basis)',
    "l.field in ('official_url', 'course_url', 'all')) then", "v_why := 'blocked';", "v_why := 'layer4_pending';", 'and i.job_id = r.job_id)',
    "values ('coverage', 'bind_copy_refused', 'course: ' || p_course,", "values ('coverage', 'bind_copy', 'course: ' || c.id,"])
    expect(code).toContain(k)
  expect(code).not.toMatch(/update pipeline\.coverage_course_pages set[^;]*\burl\s*=/)
  expect(code).not.toMatch(/(insert into|update|delete from) pipeline\.(manual_locks|layer4_)/)
})

test('the rolled-back test: QA cases, explicit setup failures', () => {
  for (const k of ["'none_no_marker', 'none_blank_marker', 'none_marker', 'none_false', 'none_absent', 'none_null', 'none_string',",
    "'neutral_true', 'neutral_false', 'neutral_absent', 'neutral_null', 'neutral_string', 'query', 'query_same', 'query_other',",
    "'not_found', 'same_block_query', 'same_block_none', 'fresh_none', 'same_block_other_view', 'other_code'",
    "when k in ('same_block_none', 'same_block_other_view') then 'no_read_under_declared_view'",
    "'s2128-setup: (%) the newer version''s full digest is not as the case needs'", "if n is distinct from 30 then", "'(%) a refusal changed the binding'",
    "'(%) the binding is not the copy on the unchanged address'", 'CF-DBTEST-PASSED s2128'])
    expect(DBT).toContain(k)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
