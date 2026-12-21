// Guards: COORD-S1 release 120 §3 (Engine-ReaderGateMaintenance; Sydney 083633B, 093857C, 105220D): the course page check reads what a page
// prints from the newest signed read of any open stored copy at the address owned by the course or its university, and a page printing this
// course's own code and no other passes printed_own_code before level, variant, sibling, name and campus.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217199600_cf247_s2144_check_printed_own_code.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2144_check_printed_own_code.sql', 'utf8')

test('the check reads the newest signed copy at the address and decides a printed own code first (edited against the definition read)', () => {
  expect(code).toContain("'security.course_page_check_v1(uuid,text,text,text)'::regprocedure, 'ac5b920deaf3537ef63c737a5f46dfc6'")
  expect(code).toContain('  pp as (')
  expect(code).toContain("join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash")
  expect(code).toContain("and not exists (select 1 from jsonb_array_elements_text(pp.printed_codes) x where not lower(btrim(x)) = any (k.own))) printed_own,")
  expect(code).toContain("when ev.printed_own then array['pass', 'printed_own_code',")
  const ne = code.slice(code.indexOf('$ne$'), code.lastIndexOf('$ne$'))
  expect(ne.indexOf("when ev.other_code then")).toBeLessThan(ne.indexOf("when ev.printed_own then"))
  expect(code).toContain("or strpos(d, 'when ev.printed_own then') > strpos(d, 'when ev.other_title is not null then') then")
})

test('the rolled-back test: passed with the sibling named; another printed code is decided as before', () => {
  for (const k of ["if r -> 'detail' ->> 'other_course' is not null and r ->> 'verdict' = 'refuse' then", "'(1) a page printing only this course''s own code was not passed printed_own_code: %'",
    "'(2) a page printing another code as well passed printed_own_code: %'", 'CF-DBTEST-PASSED s2144'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
