// Guards: CF-247 s1817 (COORD-20261208-433, TESTSET-SCHOL; s1801 reader rules): a scholarship page's named courses add to its stated levels and fields (a named exclusion still removes; each link keeps its own basis); study level codes are a reader rule; VET-sector courses link by level only through reader rule all.scholarship_vet_levels (the HE and VET split); a VET or TAFE exclusion on the page keeps every VET-sector course out.
// CF-247 s1817. supabase/migrations/20261213248200_cf247_s1817_scholarship_named_plus_levels_vet.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213248200_cf247_s1817_scholarship_named_plus_levels_vet.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: guarded edits, the old map retiring, nothing dropped, register rows', () => {
  expect(M).toMatch(/^-- Replaces: security\.scholarship_sweep_apply_v1 as live on 8 Dec 2026 \(body md5 38dbd4ef84c4abb0cd27dfb38c5a9104\)/m)
  expect(M).toMatch(/^-- Retires: security\.scholarship_level_codes \(retiring; no other caller\)\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\s+(table|function|schema|view)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("raise exception 'pre-check: scholarship_sweep_apply_v1 changed';")
  expect(body).toContain("raise exception 'post-check: the s1817 edits are not in the live body';")
  expect(body).toContain("update pipeline.component_register set status = 'retiring', replaced_by = 'security.scholarship_level_codes_v2'")
  expect(body).toContain("('function', 'security.scholarship_level_codes_v2', 'Layer 2', 'Scholarships',")
  expect(body).toContain("('function', 'security.course_is_vet_v1', 'Layer 2', 'Scholarships',")
})

test('gap 1: named courses add to stated levels and fields; each link keeps its own basis; named exclusions still remove', () => {
  expect(body).toContain("and coalesce(jsonb_array_length(case when jsonb_typeof(f->'levels') = 'array' then f->'levels' end), 0) = 0")
  expect(body).toContain("and coalesce(jsonb_array_length(case when jsonb_typeof(f->'fields') = 'array' then f->'fields' end), 0) = 0 then")
  expect(body).toContain('on conflict (course_id) do nothing;  -- s1817: a named course keeps its own proof')
  expect(body).toContain("case when l.proof->>'kind' in ('course_code', 'course_title') then 'page_named_course' else coalesce(v_basis, 'page_named_course') end")
  expect(body).toContain("where c.provider_id = s.provider_id and c.lifecycle_status = 'active' and not (c.id = any(v_excl))")
})

test('gap 2: level codes and VET exclusion wording are reader rules; vet-only codes need a VET-sector course; an exclusion keeps VET out', () => {
  expect(body).toContain("('all', 'scholarship_level_codes', 'Scholarship study levels',")
  expect(body).toContain("('all', 'scholarship_vet_exclusion_patterns', 'Scholarship VET exclusion wording',")
  expect(body).toContain('"vet:diploma"')
  expect(body).toContain('"diploma:diploma"')
  expect(body).toContain("v_codes:=security.scholarship_level_codes_v2(s.provider_id, f->'levels');")
  expect(body).toContain("case when security.course_is_vet_v1(c.id) then sl.code=any(v_codes_vet) else sl.code=any(v_codes_other) end")
  expect(body).toContain("('all', 'scholarship_vet_levels', 'Scholarship levels that link VET courses',")
  expect(body).toContain("and not (v_vet_excluded and security.course_is_vet_v1(c.id))  -- s1817")
  expect(body).toContain("where o.course_id = p_course and o.status = 'current' and coalesce(btrim(o.vet_national_code), '') <> '')")
})

test('the sweep is run again for the three universities COORD named', () => {
  expect(body).toContain("and s.provider_id in ('bac82321-ded7-4e10-a71d-b18f3ae4d1c7', '0f5373c8-d724-4303-9267-739530a5ce53', '9cc8ef21-52ec-4c18-849a-598ba1072459')")
  expect(body).toContain('perform security.scholarship_sweep_apply_v1(r.scholarship_id);')
})
