// Guards: COORD-S1 release 97 §3(b)-(c) and release 99 §4 (AdmitNow-Field-AcademicEntry, AdmitNow-Field-English; S3-Build QA 21 Dec 08:15 on
// #2448): the case verdict refuses a wrong english or entry reader-output type before any default, and only the reader's own empty forms (the
// entry empty table or documented no-match answer; ielts present and JSON null) stand for an empty read. The rolled-back test asserts matched
// explicitly false with a non-empty reason.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217196600_cf247_s2116_case_verdict_types.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2116_case_verdict_types.sql', 'utf8')

test('the live verdict is edited where it was read', () => {
  expect(code).toContain("'security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure, '4d6a4523221449983505a0b8433f5bef',")
})

test('entry: wrong types refuse before any default; with no result only the documented no-match answer is empty', () => {
  expect(code).toContain("elsif o ? 'result' and jsonb_typeof(o -> 'result') is distinct from 'object' then")
  expect(code).toContain("elsif o ? 'result' and jsonb_typeof(o #> '{result,rows}') is distinct from 'array' then")
  expect(code).toContain("elsif o ? 'result' and (o -> 'result') ? 'qualification_rows' and jsonb_typeof(o #> '{result,qualification_rows}') is distinct from 'array' then")
  expect(code).toContain("elsif not (o ? 'result') and (o -> 'proven' is distinct from 'false'::jsonb or jsonb_typeof(o -> 'reader') is distinct from 'string') then")
  // the type checks come before the must-be-empty test, so no malformed answer reaches the empty default
  const at = (s) => code.indexOf(s)
  expect(at("the entry read gave no result and no documented no-match answer")).toBeGreaterThan(at("then why := 'the entry read did not finish';"))
})

test('english: a must-be-empty case needs ielts present and JSON null; an array or an absent key refuses', () => {
  expect(code).toContain("if o is null or not (o ? 'ielts') then why := 'the English read gave no ielts answer (absent is not empty)';")
  expect(code).toContain("elsif jsonb_typeof(o -> 'ielts') not in ('null', 'object') then")
  expect(code).toContain("ok := pr is null and jsonb_typeof(o -> 'ielts') = 'null';")
})

test('the rolled-back test: matched explicitly false with a reason; QA\'s mutation set; the valid empty controls kept', () => {
  expect(DBT).toContain("if r->'matched' is distinct from 'false'::jsonb or coalesce(r->>'why', '') not like 'row count differs%' then")
  for (const k of ["'rows_object', 'qualification_rows_object', 'result_removed', 'result_not_object'", "'(6) % of 8 entry type mutations checked'",
    "'(6) the valid entry empty form % was refused: %'", "'(6) an undocumented no-match answer was taken as empty: %'",
    "'(6) the English page whose ielts is null was refused: %'", "'ielts_array', 'ielts_removed'", "'(6) a verdict changed the active entry version'",
    'CF-DBTEST-PASSED s2116'])
    expect(DBT).toContain(k)
  // every refusal assertion requires an explicit false and a non-empty reason (no NULL NOT LIKE pass)
  expect(DBT.match(/r->'matched' is distinct from 'false'::jsonb or coalesce\(r->>'why', ''\)/g).length).toBeGreaterThanOrEqual(4)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
