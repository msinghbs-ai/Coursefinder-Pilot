// Guards: COORD-S1 release 122 §1 to §4 (P0; Engine-EvidenceRefresh; UNSW 106117F, 22 Dec 2026): a none view binds from a read under a version
// that carries the switched-on version's own full digest (a qualify's saved copy under a new number); a read under another digest is still
// refused no_read_under_declared_view, and every other check of the bind gate stays. Rolled-back test: supabase/tests/s2141_bind_copy_saved_copy.sql.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217199300_cf247_s2141_none_read_saved_copy.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2141_bind_copy_saved_copy.sql', 'utf8')

test('the read counts by the switched-on version digest as well as its number (edited against the definition after s2137)', () => {
  expect(code).toContain("'security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure, 'b04b45ae88503b697f5f44c4be7d73ce'")
  expect(code).toContain("or v_mp ->> 'mapping_sha256' = (select encode(sha256(convert_to(av.mapping::text, 'UTF8')), 'hex')")
  expect(code).toContain('where av.provider_id = c.provider_id and av.version = v_ver)')
})

test('the rolled-back test: a saved copy binds, another digest stays refused', () => {
  for (const k of ["for k in select unnest(array['saved_copy_none', 'same_block_none']) loop",
    "|| case when k = 'saved_copy_none' then '{}'::jsonb else jsonb_build_object('s2128_note', 'same field block') end,",
    "is distinct from (k = 'saved_copy_none') then",
    "when k in ('same_block_none', 'same_block_other_view') then 'no_read_under_declared_view'",
    "if n is distinct from 2 then raise exception 's2141: % of 2 cases ran', n; end if;", 'CF-DBTEST-PASSED s2141'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
