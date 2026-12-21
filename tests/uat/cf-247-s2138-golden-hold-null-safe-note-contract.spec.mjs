// Guards: S3-Build QA HOLD on merged #2473 at fd1e4a34 (22 Dec 2026 01:24:33; Engine-ReaderGateMaintenance; COORD-S1 release 117 item 2(a)):
// while a fees specimen is held, a roll-over that clears a fee's note to NULL is refused GOLDEN_PAGE_HOLD; the held-specimen exemption counts only
// when it is explicitly true, so a NULL inside it never lets a write through.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217198900_cf247_s2138_golden_hold_null_safe_note.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2129_golden_hold_first_fill.sql', 'utf8')

test('the exemption is null-safe and the note comparison coalesced (edited against the definition read)', () => {
  expect(code).toContain("'security.mdg_write_fence_trg_v1()'::regprocedure, 'b06ff74fa1b6b87ef0c7ffa5802d264d'")
  expect(code).toContain("any NULL inside it refuses\n    if g.held and (v_governed and tg_table_name = 'course_fees' and ($na$")
  expect(code).toContain("$nb$                  or coalesce(new.notes = coalesce(old.notes || ' | ', '') || 'superseded by the ' || security.d74_reporting_year_v1()")
  expect(code).toContain("'YYYY-MM-DD'), false))$nb$")
  expect(code).toContain("$nc$f.fee_year > old.fee_year)))) is not true then\n      raise exception 'GOLDEN_PAGE_HOLD$nc$")
  expect(code).toContain("if strpos(d, 'if g.held and not (v_governed') > 0")
})

test('the rolled-back s2129 test clears the note to NULL on old2 and requires the refusal with the row intact', () => {
  for (const k of ["notes = null where id = %L', 'superseded', old2));",
    "'(2b) a roll-over that clears the note passed a held specimen: %'",
    "or (select notes from catalogue.course_fees where id = old2) is distinct from 's2129 other-family row' then",
    'CF-DBTEST-PASSED s2129'])
    expect(DBT).toContain(k)
  expect(DBT.indexOf('notes = null where id')).toBeLessThan(DBT.indexOf("(2b) the roll-over''s own note was refused"))
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
