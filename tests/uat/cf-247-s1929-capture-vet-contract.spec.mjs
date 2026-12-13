// Guards: design change part H step 5: every fresh capture of the course page cycle is vetted on its page text before it is read (empty frame, the course's own code, the international marker unless no special view is declared, domestic words, field sections); a whole-page failure is held in the field check ledger, captured again once and never sent to extraction (Platform Admin approval by name 12 Dec 2026 07:59)
// CF-247 s1929. supabase/migrations/20261216150000_cf247_s1929_capture_vet_before_read.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216150000_cf247_s1929_capture_vet_before_read.sql', 'utf8')

test('the vet checks and their configuration', () => {
  for (const r of ["'EMPTY_FRAME'", "'VARIANT_MISMATCH'", "'INTL_MARKER_MISSING'", "'DOMESTIC_VIEW'"]) expect(s).toContain(r)
  expect(s).toContain("v_type not in ('none', 'not_found')")
  expect(s).toContain("security.reader_rule_v1(v_provider, 'all', 'capture_domestic_patterns', '[]'::jsonb)")
  expect(s).toContain("security.toolset_setting('pipeline', 'uniscout.expected_sections')")
  expect(s).toContain('security.uniscout_own_code_kind_v1(p_course, p_text) is null')
})

test('held, captured again once, never read; vetted captures read; switch to turn it off', () => {
  expect(s).toContain("'held_reason', 'CAPTURE_' || (h->>'r')")
  expect(s).toContain('if vt.vet_failures < v_retries then')
  expect(s).toContain("t2.vet_reason = ''ok''")
  expect(s).toContain("security.pipeline_num_v1('capture_vet.enabled', 1) >= 1")
  expect(s).toContain("<> '996da6084b019e8fa18d7d10a08bd97a'")
})

test('no D74 function; header lines; nothing dropped', () => {
  expect(s).not.toMatch(/create\s+or\s+replace\s+function\s+security\.d74_/i)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
