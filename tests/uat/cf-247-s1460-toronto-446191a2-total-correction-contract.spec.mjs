// Guards: PC-20261130-1235-ALL-LANES (CA Toronto 446191a2 CAD 12,500 per term versus CAD 100,000 to 225,000 total, exact protected correction); CLAUDE.md no drop or delete by an applied migration; manual locks immutable; G3 consumer API frozen (75/48)
// CF-247 s1460. supabase/migrations/20261202080000_cf247_s1460_toronto_international_scholar_total_correction.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261202080000_cf247_s1460_toronto_international_scholar_total_correction.sql', 'utf8')

test('it changes only 446191a2 from its exact wrong state; a corrected award is skipped; anything else stops', () => {
  expect(sql).toContain("'446191a2-aef3-5e13-ab48-c812631ed6ac'")
  expect(sql).toContain('v_s.award_amount = 12500')
  expect(sql).toContain("like '%$225,000 (25.0 credit direct-entry program) 10 $22,500%'")
  expect(sql).toContain("raise exception 's1460: unexpected state")
  expect(sql).toContain("v_state := 'already_correct'")
  expect((sql.match(/update scholarship\.scholarships/g) || []).length).toBe(1)
})

test('it records the largest stated total as a maximum with the four stated totals as tiers and never edits the value text', () => {
  for (const s of ['award_amount = 225000', 'award_value_is_maximum = true', "award_duration_basis = 'program_duration'", 'published_award_1', 'published_award_4']) expect(sql).toContain(s)
  expect(sql).not.toMatch(/award_value_text\s*=/)
})

test('it deletes nothing, stops on a manual lock, and checks lifecycle, publication and audience unchanged', () => {
  expect(sql).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function|view|column|index)\b|\btruncate\s+/i)
  expect(sql).toContain('manual lock(s) on this award; nothing changed')
  expect(sql).toContain('a lifecycle, publication or audience status changed')
})

test('savings refreshed, one audit row, frozen surface, cron and locks checked, housekeeping lines present', () => {
  expect(sql).toContain('perform scholarship.refresh_course_financial_calculations(null, v_id)')
  expect(sql).toContain("'s1460_toronto_international_scholar_total_correction'")
  expect(sql).toContain("(v->>'functions')::int <> 75 or (v->>'relations')::int <> 48")
  expect(sql).toMatch(/-- Replaces: nothing\.\n-- Retires: nothing\./)
})
