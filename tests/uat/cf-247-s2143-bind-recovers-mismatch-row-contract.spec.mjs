// Guards: COORD-S1 release 116 §5(b), restated in release 122 §5 (Engine-EvidenceRefresh; UNSW 110672M, 22 Dec 2026): the exact-copy bind
// recovers a course whose coverage row is mismatch on an older copy, by the same checks as a bound row; the row is set bound and the bind event
// keeps the old status; a copy printing another course's code stays refused and the row stays mismatch.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217199550_cf247_s2143_bind_recovers_mismatch_row.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2141_bind_copy_saved_copy.sql', 'utf8')

test('a mismatch row is accepted and set bound (edited against the definition after s2141)', () => {
  expect(code).toContain("'security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure, '3a40dad5bcd398bf1711e1a4fe950425'")
  expect(code).toContain("if g.course_id is null or g.status not in ('bound', 'mismatch') or nullif(btrim(g.url), '') is null then v_why := 'not_bound'; exit; end if;$na$")
  expect(code).toContain("read_at = now(), status = 'bound'\n   where course_id = c.id;$nb$")
  expect(code).toContain("'status', g.status),$nc$")
})

test('the rolled-back test: a mismatch row binds; another code stays refused and mismatch', () => {
  for (const k of ["'mismatch_none', 'mismatch_other_code']) loop", "update pipeline.coverage_course_pages set status = 'mismatch' where course_id = c;",
    "'(mismatch_none) the bind event does not keep the old status'", "'(mismatch_other_code) a refusal changed the row status'",
    "'(%) the row is not bound after the bind'", "if n is distinct from 4 then raise exception 's2141: % of 4 cases ran', n; end if;"])
    expect(DBT).toContain(k)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
