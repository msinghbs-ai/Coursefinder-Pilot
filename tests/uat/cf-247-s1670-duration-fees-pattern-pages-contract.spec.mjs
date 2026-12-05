// Guards: CF-247 s1670 (COORD-199, -201; C44, C77, C81, C84): qualify_v2 takes the course duration from the page's course (not evidence entity_id) so sub-year totals and annual rates agree by duration; sample_only reads on-demand captures that name the provider; security.mapping_qualify_pages_v2 lists stored HTML pages fitting a version's url_pattern and view; the mapping checker accepts year_context page_label with its quoted label
// CF-247 s1670. supabase/migrations/20261213104000_cf247_s1670_duration_fees_pattern_pages.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213104000_cf247_s1670_duration_fees_pattern_pages.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1670/fees-pages-tests.sql', 'utf8')

test('governance: pre-checks, exact replacements, service-only grants, nothing dropped', () => {
  expect(M).toContain("not like 'f7537ae5%'"); expect(M).toContain("not like 'f227865e%'")
  expect(M).toContain('grant execute on function security.mapping_qualify_pages_v2(uuid, integer) to service_role;')
  expect(M).toMatch(/^-- Retires: the course duration taken from evidence entity_id\./m)
  const code = M.replace(/\$(function|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('duration from the page course; sample pages from the provider captures', () => {
  expect(M).toContain("select res.evidence_id, res.output o, e.metadata->'parsed' pv, c.id course_id")
  expect(M).toContain("select res.evidence_id, res.output o, b.pv, k.cs[1] course_id")
  expect(M).toContain("from catalogue.courses co where co.id = x.course_id and co.duration_value > 0) fy")
  expect(M).toContain("and (e.entity_id = p_provider or exists (select 1 from catalogue.courses c where c.id = e.entity_id and c.provider_id = p_provider))),")
})

test('pattern pages and the page_label year source', () => {
  expect(M).toContain("and e.source_url ~* v_pat and (v_q is null or position(lower(v_q) in lower(e.source_url)) > 0)")
  expect(M).toContain("not in ('text', 'url', 'page_label') then v_err := v_err || 'year_context: source is text, url or page_label'::text;")
  expect(M).toContain("'year_context: page_label carries the quoted label (C84)'")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1670 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["(r->>'fee_basis_agree')::int > 0", "security.mapping_qualify_pages_v2(cqu, v_ver)", "'International Course Guide {year}'"]) expect(CASES).toContain(s)
})
