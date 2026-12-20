// Guards: COORD-S1 release 97 §3(b)-(c) and release 99 §4 (AdmitNow-Field-AcademicEntry, AdmitNow-Field-English; QA 08:15 on #2448): the case
// verdict refuses a wrong type in the reader's output before any default, and the rolled-back tests assert matched false with a reason.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217196700_cf247_s2117_case_verdict_types.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2117_case_verdict_types.sql', 'utf8')
const S2110 = fs.readFileSync('supabase/tests/s2110_entry_english_case_route.sql', 'utf8')

test('the live verdict is edited where it was read', () => {
  expect(code).toContain("'security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure, '4d6a4523221449983505a0b8433f5bef',")
  expect(code).toContain('fragment % must occur exactly once')
})

test('a wrong type is refused before any default', () => {
  expect(code).toContain("when jsonb_typeof(o -> 'd74_proof' -> 'rows') = 'array' then o -> 'd74_proof' -> 'rows' else '[]'::jsonb end")
  expect(code).toContain("why := 'malformed reader output: d74_proof is not an object with a rows array'")
  expect(code).toContain("elsif m = 'english' and (not o ? 'ielts' or jsonb_typeof(o -> 'ielts') not in ('object', 'null')) then")
  expect(code).toContain("why := 'malformed entry read: proven is not a JSON boolean'")
  expect(code).toContain("why := 'malformed entry read: result is not an object'")
  expect(code).toContain("why := 'malformed entry read: result.rows is not an array'")
  expect(code).toContain("why := 'malformed entry read: result.qualification_rows is not an array'")
  expect(code).toContain("why := 'malformed entry read: proven with no rows'")
  expect(code).toContain("and (o -> 'proven' is distinct from 'false'::jsonb or nullif(btrim(o ->> 'reason'), '') is null) then")
  // the English must-be-empty case needs the reader's explicit empty answer
  expect(code).toContain("ok := pr is null and jsonb_typeof(o -> 'ielts') = 'null';")
  // the checks come straight after "no ok result", before the module branches that default
  const at = (s) => code.indexOf(s)
  expect(at("if o is null then why := 'no ok result for this evidence in the job';")).toBeGreaterThan(0)
  expect(at("why := 'malformed entry read: result.rows is not an array'")).toBeGreaterThan(at("if o is null then why := 'no ok result for this evidence in the job';"))
})

test('the rolled-back database test covers the controls, every wrong type, the reason and the re-check', () => {
  for (const k of ["'(4) the refusal assertion does not reject a missing reason or a non-boolean matched'",
    "'(1) the entry valid empty form does not match: %'", "'(1) the entry no-match answer does not match: %'",
    "'(1) the English must-be-empty page with ielts null does not match: %'",
    `'{"ok": true, "proven": false, "result": {"rows": {"min_grade": "75"}}}'`, `'{"ok": true}'`,
    "array['[]', '[{\"overall\": 6.5}]', '\"6.5\"', 'missing']", "'(2) % of 5 English wrong types refused'", "'(3) % of 12 entry wrong types refused'",
    "'(4) a different row count was not refused with a reason: %'", "'(5) the English wrong type was not refused on re-check: %'",
    "'(5) the entry wrong type was not refused on re-check: %'", "coalesce(v ->> 'why', '') <> ''", 'CF-DBTEST-PASSED s2117'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
  // release 97 §3(c) in the s2110 test, and its empty fixture in the reader's own form
  expect(S2110).toContain("->'matched' is distinct from 'false'::jsonb")
  expect(S2110).toContain("or coalesce(security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev)->>'why', '') not like 'row count differs%' then")
  expect(S2110).toContain(`'{"ok": true, "proven": false, "result": {"rows": []}}'::jsonb`)
  expect(S2110).not.toContain(`'{"ok": true, "proven": true, "result": {"rows": []}}'::jsonb`)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
