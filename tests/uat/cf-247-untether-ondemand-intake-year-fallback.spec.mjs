// Guards: release 403 §1 with release 407 §1 (s2236), on-demand intake calendar fills must respect conflicting signed start years even without the page-wide year list.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

// Source contract for the caller, separate from s2236 A1–A5 which call the pure helper.
// Integration fixture for S1: omit year_presence.intake_years, set the commencement
// pattern and use same-hash signed text. No signed term match. Target 2027.
// "Commencement 2026\nAbout\nContact\n© 2027" must hold TARGET_YEAR_UNPROVED.
// "Commencement\nAbout\nContact\n© 2026" must pass step 3c. Neither proves a year.
test('a missing list cannot send signed start words straight to the whole-page fallback', () => {
  const dir = 'supabase/migrations'
  const files = fs.readdirSync(dir).filter(name => name.endsWith('_s2236_intake_wording_signed_text.sql'))
  expect(files, 'integrate alongside s2236').toHaveLength(1)
  const source = fs.readFileSync(dir + '/' + files[0], 'utf8')
    .replace(/--[^\n]*/g, '').replace(/\s+/g, ' ').toLowerCase()
  const gate = source.split('create or replace function security.intake_fill_gate_v2(')[1]?.split('end $function$;')[0]
  expect(gate).toBeTruthy()
  const step = gate.split("if v_proof->>'basis' is distinct from 'signed_match' then")[1]?.split('v_named :=')[0]
  expect(step).toBeTruthy()
  expect(step).toContain('security.intake_page_years_refuse_v1(v_years, v_signed, v_ywords, v_year)')
  // This dispatch bypasses the contextual helper exactly when the list is absent.
  // Keep the old whole-page check for absent configuration or missing signed text.
  expect(step, 'use signed context independently of year list availability').not.toMatch(
    /^\s*if\s+jsonb_typeof\(v_years\)\s*=\s*'array'\s+then\s+if\s+security\.intake_page_years_refuse_v1\([^)]*\)\s+then\b.*?end if;\s*elsif\s+security\.d74_quote_other_year_only_v1\(v_text,\s*v_year\)/
  )
})
