// Guards: S3-Build QA HOLD on #2475 at ff37c63 (22 Dec 2026 03:18:20; COORD-S1 release 115 §2 / 107 P0-b; Engine-EvidenceRefresh): a page view
// whose type is blank or whitespace only is no declared view, so a marker with such a type never skips the bind gate's none-only own-code guard.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217199700_cf247_s2145_page_view_blank_type.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2141_bind_copy_saved_copy.sql', 'utf8')

test('a blank type is no declared view (edited against the definition read)', () => {
  expect(code).toContain("md5(replace(pg_get_functiondef('security.page_view_kind_v1(jsonb)'::regprocedure), chr(13), '')) <> '4c935b0b1eb710ac49d4ba4089775c41'")
  expect(code).toContain("or (p_pv ->> 'type') !~ '[^[:space:]]' then null")
  expect(code).toContain(`security.page_view_kind_v1('{"type": "", "marker": "m"}'::jsonb) is not null`)
  expect(code).toContain(`security.page_view_kind_v1('{"type": "click", "marker": "m"}'::jsonb) is distinct from 'marker'`)
  expect(code).toContain(`security.page_view_kind_v1('{"type": "none", "marker": "m"}'::jsonb) is distinct from 'none'`)
})

test('the rolled-back test carries the blank and tab type cases', () => {
  for (const k of ["'blank_type_marker', 'tab_type_marker']) loop", `when k = 'blank_type_marker' then '{"type":"","marker":"s2128 international line"}'::jsonb`,
    "when k = 'tab_type_marker' then jsonb_build_object('type', chr(9), 'marker', 's2128 international line')",
    "'blank_type_marker', 'tab_type_marker') then 'no_declared_view'", "if n is distinct from 6 then raise exception 's2141: % of 6 cases ran', n; end if;"])
    expect(DBT).toContain(k)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(code).toContain('comment on function security.page_view_kind_v1(jsonb) is')
})
