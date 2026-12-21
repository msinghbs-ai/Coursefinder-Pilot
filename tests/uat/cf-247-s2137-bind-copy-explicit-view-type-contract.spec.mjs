// Guards: S3-Build QA HOLDs on merged #2474 at 1c1b68a0 (22 Dec 2026 01:24:33; COORD-S1 release 115 §2; Engine-EvidenceRefresh): a declared page
// view needs an explicit JSON string type (a marker with no type or a JSON null type is no declared view), and a none view binds only when the
// own-code proof on the newest signed read is explicitly true (both code keys absent never skips the refusal).
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217199000_cf247_s2137_bind_copy_explicit_view_type.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2128_bind_copy_none_marker.sql', 'utf8')

test('the classifier needs an explicit string type, with no coalesce to none', () => {
  expect(code).toContain("md5(replace(pg_get_functiondef('security.page_view_kind_v1(jsonb)'::regprocedure), chr(13), '')) <> '9a57a058e168865b0ab72479933b01c2'")
  expect(code).toContain("when jsonb_typeof(p_pv) is distinct from 'object' or jsonb_typeof(p_pv -> 'type') is distinct from 'string' then null")
  expect(code).toContain("when p_pv ->> 'type' = 'none'\n")
  const fn = code.slice(code.indexOf('create or replace function security.page_view_kind_v1'), code.indexOf('revoke all on function security.page_view_kind_v1'))
  expect(fn).not.toContain("coalesce(p_pv ->> 'type'")
  expect(fn.indexOf("then 'query'")).toBeLessThan(fn.indexOf("then 'marker'"))
})

test('the none-view refusal is entered unless the own-code proof is explicitly true (edited against the definition read)', () => {
  expect(code).toContain("'security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure, '231dc5bfb17ceb401ae463bc34aa49ec'")
  expect(code).toContain("both code keys absent is NULL)\n    if v_kind = 'none'\n       and (v_code is not null$na$")
  expect(code).toContain("$nb$= v_code)) is not true then\n      v_why := 'identity_not_on_read';$nb$")
  expect(code).toContain("if strpos(d, 'and not (v_code is not null') > 0 or strpos(d, '= v_code)) is not true then') = 0 then")
})

test('the rolled-back test carries the three HOLD cases', () => {
  for (const k of ["'none_fallback_omitted', 'none_marker_no_type', 'none_marker_null_type', 'saved_copy_none']) loop",
    `when k = 'none_marker_no_type' then '{"marker":"s2128 international line"}'::jsonb`,
    `when k = 'none_marker_null_type' then '{"type":null,"marker":"s2128 international line"}'::jsonb`,
    "then x.output - 'cricos' - 'cricos_codes'", "'s2128-setup: (none_fallback_omitted) a code key is still on the read'",
    "if k in ('none_marker', 'none_marker_no_type', 'none_marker_null_type') then",
    "'none_marker_no_type', 'none_marker_null_type') then 'no_declared_view'",
    "if n is distinct from 30 then raise exception 's2128: % of 30 cases ran', n; end if;", 'CF-DBTEST-PASSED s2128'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(code).toContain('comment on function security.page_view_kind_v1(jsonb) is')
})
