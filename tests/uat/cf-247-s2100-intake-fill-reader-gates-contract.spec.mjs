// Guards: COORD-S1 release 90 items 1 (P0) and 2 (Engine-ReaderGateMaintenance; MANDATE-V743 rules 4 and 5): the calendar intake fill applies the
// reader's own variant, binding, international-view, exclusion-word and target-year checks before it dates an intake; case qualification refuses a
// job whose manifest mapping digest is not the version's own digest.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217193500_cf247_s2100_intake_fill_reader_gates.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2100_intake_fill_reader_gates.sql', 'utf8')

test('the fill gate applies the reader path\'s variant, binding, audience and target-year checks', () => {
  expect(code).toContain("return jsonb_build_object('hold', 'VARIANT_MISMATCH');")
  expect(code).toContain("return jsonb_build_object('hold', 'OFFICIAL_COURSE_BINDING_MISSING');")
  expect(code).toContain("if v_out->'international_view' is distinct from 'true'::jsonb then return jsonb_build_object('hold', 'INTERNATIONAL_VIEW_UNPROVED'); end if;")
  expect(code).toContain("security.reader_rule_v1(i.provider_id, 'all', 'capture_domestic_patterns', '[]'::jsonb)")
  expect(code).toContain("return jsonb_build_object('hold', 'AUDIENCE_INTERNATIONAL_EXCLUDED')")
  expect(code).toContain("if jsonb_array_length(v_years) > 0 and not (v_years @> to_jsonb(v_year)) then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;")
  expect(code).toContain('elsif security.d74_quote_other_year_only_v1(v_text, v_year) then')
  expect(code).toContain("security.reader_rule_v1(i.provider_id, 'intakes', 'companion_pages', '[]'::jsonb)")
  expect(code).toContain("revoke all on function security.intake_fill_gate_v2(uuid, text[], text, text, boolean, text[], integer) from public, anon, authenticated;")
})

test('the s2094 checks keep their order, v1 delegates to v2 and the fill passes the year it writes (definitions pinned)', () => {
  const order = ["'INTAKE_EVIDENCE_NOT_READ'", "'COURSE_IDENTITY_UNRESOLVED'", "'VARIANT_MISMATCH'", "'OFFICIAL_COURSE_BINDING_MISSING'", "'AUDIENCE_DOMESTIC_VIEW'",
    "'INTERNATIONAL_VIEW_UNPROVED'", "'AUDIENCE_INTERNATIONAL_EXCLUDED'", "'TARGET_YEAR_UNPROVED'", "'TERM_FAMILY_NOT_BOUND'", "'DEADLINE_HEDGE_RULE_NOT_SET'"]
  const at = order.map((k) => code.indexOf(k))
  expect(at.every((x) => x > 0)).toBe(true)
  expect([...at].sort((a, b) => a - b)).toEqual(at)
  expect(code).toContain("'172d9ef7e7b3614442d2d8b7fc4e1821'")
  expect(code).toContain("'f4c00f1015d897fdfe2d4cadd7f0c7ef'")
  expect(code).toContain('select security.intake_fill_gate_v2(p_intake, p_periods, p_page_text, p_deadline_quote, p_takes_deadline, p_families, null)')
  expect(code).toContain('coalesce(p.new_year, extract(year from p.new_start)::int));')
})

test('case qualification refuses a job whose manifest digest is not the version\'s, before any case (definition pinned)', () => {
  expect(code).toContain("'9378ebc13ae682dcde66b1d7f3f7b870'")
  expect(code).toContain("if v_manifest_sha is null or v_manifest_sha is distinct from encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') then")
  expect(code).toContain("raise exception 'INVALID_INPUT: the job''s manifest mapping digest % is not the digest of mapping version %'")
})

test('the rolled-back database test covers each control', () => {
  for (const k of ["'the current positive was held: % / %'", "'an unproved international view was not held: % / %'",
    "'a page excluding international students was not held: %'", "'changing the configured exclusion words did not change the outcome: %'",
    "'a prior-year-only page was not held: %'", "'a wrong explicit year was not held: %'", "'a page printing no year did not keep the calendar year: %'",
    "'a different variant was not held: %'", "'an unbound page was not held: %'", "'a hedged companion sentence was not held: %'",
    "'a course-specific closing sentence was held: %'", "'a job with a different manifest mapping digest was accepted'", "'a refused digest saved a successor'",
    "'an unrelated finished job was accepted'", "'a wrong explicit year passed: %'", "'a wrong explicit period passed: %'", "'the bound draft did not qualify: %'",
    'CF-DBTEST-PASSED s2100']) expect(DBT).toContain(k)
})

test('no university value, phrase or literal word list, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/most courses|semester|trimester|international students only|domestic students/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
