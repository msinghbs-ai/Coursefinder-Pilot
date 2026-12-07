// Guards: CF-247 s1816 (COORD-20261208-435 items 1 and 2, TESTSET-LINKS; s1801 reader rules; D41 English only): CRICOS forms are a reader rule (six digits and a letter, or seven digits) used by every database CRICOS test; a bare first path segment such as /he/ is a language only by the reader rule all.language_path_segments (by default only when the site shows /en/ segments); region segments and language query parameters still refuse.
// CF-247 s1816. supabase/migrations/20261213247500_cf247_s1816_links_cricos7_language_segment.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213247500_cf247_s1816_links_cricos7_language_segment.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: guarded edits, nothing dropped or deleted, register rows', () => {
  expect(M).toMatch(/^-- Replaces: security\.course_page_rebind_v1, security\.d74_official_link_recheck_identity_v1, public\.svc_ondemand_admit_v1,/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  for (const f of ['course_page_rebind_v1', 'd74_official_link_recheck_identity_v1', 'svc_ondemand_admit_v1', 'admin_course_page_fast', 'mapping_build_derive_v1', 'ondemand_page_capture_v2']) {
    expect(body).toContain(`raise exception 'pre-check: ${f} changed'`)
  }
  expect(body).toContain("raise exception 'post-check: an s1816 edit is not in the live body';")
  for (const n of ['security.cricos_code_ok_v1', 'security.cricos_code_alternation_v1', 'security.language_segment_counts_v1']) expect(body).toContain(`('function', '${n}', 'L4 admit', 'Admission',`)
})

test('CRICOS forms are one reader rule; no six-digit literal is left in the edits', () => {
  expect(body).toContain("('all', 'cricos_code_patterns', 'CRICOS code forms',")
  expect(body).toContain(`'["^[0-9]{6}[A-Za-z]$", "^[0-9]{7}$"]'::jsonb`)
  expect(body).toContain("where upper(btrim(p_code)) ~ x)")
  expect(body).toContain('if v_ev is not null and security.cricos_code_ok_v1(v_pid, v_code)')
  expect(body).toContain('and security.cricos_code_ok_v1(p_provider, cr.registration_code)')
  expect(body).toContain("where security.cricos_code_ok_v1(r.provider_id, x->>'page_code') and upper(x->>'page_code') = upper(c.course_code)")
  expect(body).toContain('elsif v_q is not null and security.cricos_code_ok_v1(null, v_q) then')
  expect(body).toContain("'CRICOS\\s+(?:course\\s+)?code[:\\s]+(' || security.cricos_code_alternation_v1(b.provider_id) || ')\\b'")
  expect(body).toContain("if not security.cricos_code_ok_v1(null, '0101340') or not security.cricos_code_ok_v1(null, '085260K') or security.cricos_code_ok_v1(null, '12345')")
})

test('a bare first segment is a language only by the rule; region segments still count; CQU /he/ passes', () => {
  expect(body).toContain("('all', 'language_path_segments', 'Language path segments',")
  expect(body).toContain(`'enum', '["when_site_uses_them", "always", "never"]'::jsonb`)
  expect(body).toContain("and (s.seg ~ '[-_]' or s.n = 1 and security.language_segment_counts_v1(p_provider, v_host))")
  expect(body).toContain("'/en([-_][a-z]{2})?/'")
  expect(body).toContain("if security.language_segment_counts_v1('f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6', 'handbook.cqu.edu.au') then")
})
