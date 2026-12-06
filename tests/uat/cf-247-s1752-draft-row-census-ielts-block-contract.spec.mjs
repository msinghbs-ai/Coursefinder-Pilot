// Guards: CF-247 s1752 (COORD-20261207-324, ENG-20261207-110): a draft's row check carries its evidence census (pages, international view, CRICOS, pattern hits, reader statuses, D74 reasons) and is re-checked when a stored answer has none; D74 English prefers the complete named IELTS block of the retained page and holds a cut or partly labelled block (IELTS_BLOCK_INCOMPLETE), never copying a default
// CF-247 s1752. supabase/migrations/20261213150100_cf247_s1752_draft_row_census_ielts_block.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213150100_cf247_s1752_draft_row_census_ielts_block.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1752/s1752-tests.sql', 'utf8')

test('the named IELTS block: complete or held, a component only from words naming it or a rule for every component', () => {
  expect(M).toContain('create or replace function security.ielts_named_block_v1(p_text text)')
  expect(M).toContain("'IELTS_BLOCK_INCOMPLETE'")
  expect(M).toContain("if (select count(*) from jsonb_object_keys(vals)) = 4 then")
  expect(M).toContain("if overall between 4 and 9 and lowest between 4 and overall then")
  expect(M).toContain("(?:Overall|Listening|Reading|Writing|Speaking)")
})

test('D74 English keeps every gate in order and the binding anchor other releases patch', () => {
  expect(M).toContain("not like 'a527c3a0%'")
  expect(M).toContain("      when e.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'")
  const order = ['RETAINED_HASH_MISMATCH', 'OFFICIAL_COURSE_BINDING_MISSING', 'INTERNATIONAL_VIEW_UNPROVED', 'REPORTING_YEAR_PAGE_UNPROVED', 'IELTS_BLOCK_INCOMPLETE',
    'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE', 'QUOTE_NOT_ON_PAGE', 'IELTS_PATHWAY_OR_NON_ACADEMIC', 'IELTS_BAND_OUT_OF_RANGE', 'IELTS_OVERALL_UNPROVED', 'IELTS_COMPONENT_MINIMUM_UNPROVED', 'FIELD_ALREADY_FILLED', 'ROW_VERIFIED']
  const at = order.map((k) => M.indexOf(`'${k}'`, M.indexOf('create or replace function security.d74_english_proofs_v1')))
  for (let i = 1; i < at.length; i++) expect(at[i]).toBeGreaterThan(at[i - 1])
})

test('the row check carries its census and a stored answer without one is checked again; nothing dropped', () => {
  expect(M).toContain("not like 'f7e73a82%'")
  expect(M).toContain("and (previous ? 'census' or previous->>'state'='stopped') then response:=previous;  -- s1752")
  expect(M).toContain('create or replace function security.mapping_build_census_v1(p_gap bigint)')
  expect(M).toContain('create or replace function security.mapping_build_module_census_v1(p_provider uuid, p_job uuid, p_year integer, p_module text)')
  const code = M.replace(/\$(function|pre|q|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(CASES).toMatch(/^-- CF-247 s1752 executed cases\. Runs only inside a rolled-back rehearsal/)
})
