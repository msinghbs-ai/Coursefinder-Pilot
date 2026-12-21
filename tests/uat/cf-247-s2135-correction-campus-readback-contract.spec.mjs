// Guards: S3-Build QA HOLDs on merged #2464 at c2f3295b (21 Dec 2026 23:17:50; COORD-S1 queue 23:48, Engine-ReaderGateMaintenance): the intake
// correction matches "all campuses" only for an entry that names no campus (an unknown campus never falls through), and its both-consumer
// read-back counts a consumer as answered only with an intakes list.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217198200_cf247_s2135_correction_campus_readback_array.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2127_calendar_level_scope.sql', 'utf8')

test('the row\'s own entry: all campuses only for an entry naming no campus (edited against the definition read)', () => {
  expect(code).toContain("'security.intake_row_correct_v1(uuid,text,text)'::regprocedure, 'a8710822b36489fa14dcd85fd5e3b7bc'")
  expect(code).toContain("and case when nullif(btrim(x->>'campus'), '') is null then i.campus_id is null else cp.id is not null and cp.id = i.campus_id end;$na$")
})

test('a consumer has answered only with an intakes list (edited against the definition read)', () => {
  expect(code).toContain("'security.intake_correct_readback_v1(date,boolean,jsonb,jsonb)'::regprocedure, '79a38bc298882eeb08f57fa957ae498f'")
  expect(code).toContain("jsonb_typeof(p_web -> 'item') = 'object' and jsonb_typeof(p_web #> '{item,intakes}') = 'array' and not (p_web ? 'error') web_ok,")
  expect(code).toContain("jsonb_typeof(p_zoho -> 'item') = 'object' and jsonb_typeof(p_zoho #> '{item,intakes}') = 'array' and not (p_zoho ? 'error') zoho_ok,")
})

test('the rolled-back s2127 test carries both cases', () => {
  for (const k of ["'correct_campus', 'correct_newer_read', 'correct_unknown_campus', 'readback']) loop",
    "'(readback) ok with a malformed Website intakes value: %'", "'(readback) ok with a malformed Zoho intakes value: %'",
    "'(readback) ok with no Website intakes value: %'", "'(readback) ok with no Zoho intakes value: %'",
    "'(readback) not ok with two empty lists and no other row: %'",
    "'s2127-setup: (correct_unknown_campus) not exactly one entry of the date'", 'CF-DBTEST-PASSED s2127 (course %, job %, 18 cases)'])
    expect(DBT).toContain(k)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
