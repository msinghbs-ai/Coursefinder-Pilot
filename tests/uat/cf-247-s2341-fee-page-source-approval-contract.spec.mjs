// Guards: COORD-S1 release 575 section 2 (FeePage-SourceApprovedByQualifiedVersion, 31 Dec 2026): the tuition approval of a university's course-page source is recorded only by an explicit call, on the
// Platform Admin's reference and the acceptance lane's PASS, for a fees version qualified on cases and switched on by a person or COORD-S1; never over a blocked row; never by a switch-on itself.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217231071_cf247_s2341_fee_page_source_approval.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2341_fee_page_source_approval.sql', 'utf8')
const part = (from) => { const i = code.indexOf(from); expect(i).toBeGreaterThan(-1); return code.slice(i, code.indexOf('$function$;', i)) }
const approve = part('create function security.fee_page_source_approve_v1')
const reverse = part('create function security.fee_page_source_approval_reverse_v1')

test('a preview unless asked; both references, a reason and a name are required', () => {
  expect(approve).toContain('p_apply boolean default false')
  expect(approve).toContain("if p_apply is distinct from true then return v_out || jsonb_build_object('applied', false, 'would_approve', true); end if;")
  expect(approve.indexOf('p_apply is distinct from true')).toBeLessThan(approve.indexOf('insert into'))
  expect(approve.match(/raise exception 'INVALID_INPUT/g)).toHaveLength(5)
})

test('each refusal has its own name, and stands before any write', () => {
  const write = approve.indexOf('insert into search.enrichment_source_gates')
  for (const k of ['UNIVERSITY_NOT_ACTIVE', 'FEES_NOT_SWITCHED_ON', 'NOT_SWITCHED_ON_BY_A_PERSON', 'NOT_QUALIFIED_ON_CASES', 'QUALIFICATION_BUILD_NOT_CONFIRMED', 'QUALIFICATION_NO_LONGER_HOLDS',
    'NO_COURSE_PAGE_SOURCE', 'SOURCE_BLOCKED', 'LIVE_FEES_NOT_NAMED']) {
    expect(approve.indexOf(`'${k}'`)).toBeGreaterThan(-1)
    expect(approve.indexOf(`'${k}'`)).toBeLessThan(write)
  }
  expect(approve).toContain("security.mapping_case_switch_v1(p_provider, 'fees', v_ver, q.reader_build, v_conf)")
  expect(approve).toContain('on conflict (projection_code, domain_code, source_id) do nothing')
  expect(approve).not.toMatch(/update search\.enrichment_source_gates|do update/i)
})

test('the way back blocks the row by receipt and deletes nothing', () => {
  expect(reverse).toContain("x.area = 'fees' and x.action = 'page_source_approve'")
  expect(reverse).toContain("g.approval_ref is distinct from e.detail #>> '{after,approval_ref}'")
  expect(reverse).toContain("set gate_status = 'blocked'")
  expect(code).not.toMatch(/\bdelete from\b/i)
})

test('nothing calls it by itself: no role may run it, no trigger, no job; both are registered', () => {
  expect(code.match(/from public, anon, authenticated, service_role;/g)).toHaveLength(2)
  expect(code).not.toMatch(/create trigger|cron\.|create or replace function/i)
  expect(code.match(/'active', '\{\}'::text\[\], 's2341'/g)).toHaveLength(2)
})

test('housekeeping: no catalogue value, nothing dropped, G3 untouched, Decision 260 lines; the rolled-back test covers each case', () => {
  expect(code).not.toMatch(/https?:\/\/[a-z]|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b20[0-9]{2}\b/i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate|alter)\b/im)
  expect(code).not.toMatch(/create (or replace )?function (public|api)\.|website_v2_|zoho_edge|website_edge|website_api_v2|temp(orary)? table/i)
  expect(MIG).toMatch(/^-- Replaces: nothing$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  for (const k of ['if n_ref <> 12 then', "'source_not_approved'", 'fee_readback_v2(v_fee)', 'the receipt is not complete', "'SOURCE_ROW_CHANGED_SINCE'", 'CF-DBTEST-PASSED s2341']) expect(DBT).toContain(k)
})
