// Guards: S3-Build QA HOLDs on merged #2466 at c82ec9e3 (21 Dec 2026 22:21:58; COORD-S1 release 115 §2, release 114 §2(b), release 107 P0-b;
// Engine-EvidenceRefresh): the selected-copy gate classifies the declared view by its type first (a query view with a marker is a query view), a
// marker or query counts only as a JSON string with a non-space character, and a none view binds only when the newest signed read itself prints
// the course's own code; the rolled-back test proves the governed writer admits the printed date from the chosen copy.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217198400_cf247_s2130_bind_copy_view_kind.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2128_bind_copy_none_marker.sql', 'utf8')

test('one classifier, by type first; a marker or query only as a non-blank string', () => {
  expect(code).toContain("when p_pv ->> 'type' = 'query' and jsonb_typeof(p_pv -> 'query') = 'string' and (p_pv ->> 'query') ~ '[^[:space:]]' then 'query'")
  expect(code).toContain("when coalesce(p_pv ->> 'type', 'none') not in ('none', 'not_found', 'query')")
  expect(code).toContain("and jsonb_typeof(p_pv -> 'marker') = 'string' and (p_pv ->> 'marker') ~ '[^[:space:]]' then 'none' end")
  // the classifier's query branch comes before its marker branch
  expect(code.indexOf("then 'query'")).toBeLessThan(code.indexOf("then 'marker'"))
})

test('the gate uses the classifier in all three places (edited against the definition read)', () => {
  expect(code).toContain("'security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure, '202e68336fe606934d78337054d610d1'")
  const repl = code.slice(code.indexOf('  array[\n$na$'))
  expect(repl.split("security.page_view_kind_v1(v.mapping -> 'page_view')").length - 1).toBe(3)
  expect(repl).not.toContain("nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null")
})

test('a none view needs the own code on the read itself; a stored-copy fallback never stands in', () => {
  expect(code).toContain("if v_kind = 'none'\n       and not (v_code is not null\n                and ((jsonb_typeof(o -> 'cricos_codes') = 'array' and (o -> 'cricos_codes') ? v_code) or upper(coalesce(o ->> 'cricos', '')) = v_code)) then")
  expect(code).toContain("v_why := 'identity_not_on_read';")
})

test('the rolled-back test carries the new cases and the writer proof', () => {
  for (const k of ["'none_false_marker', 'none_tab_marker', 'query_marker', 'query_marker_other', 'none_fallback',",
    "when k in ('none_fallback', 'none_fallback_omitted') then 'identity_not_on_read'", "when k in ('query_other', 'query_marker_other') then 'other_address'",
    "w := security.reader_job_admit_intakes_governed_v1(jb, 's2128 rolled-back test');",
    "'(none_marker) the governed writer did not admit % from the chosen copy % (set aside first %): course rows %, held now %'",
    "'s2128-setup: (%) the planted page text does not give the stored-copy fallback', k;",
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
