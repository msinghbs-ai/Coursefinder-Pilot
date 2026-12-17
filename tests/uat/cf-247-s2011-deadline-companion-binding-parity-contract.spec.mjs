// Guards: CF-247 s2011 Engine-DeadlineCompanionBindingParity (Platform Admin approval by name, 18 Dec 2026 08:09): D74's own deadline proof accepts exactly the candidate route's configured application companion binding: the course keeps its active official link, the page matches intakes.companion_pages, and the stored copy names this one course by its printed CRICOS code (no title fallback, no wider pattern); every other check unchanged
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217181100_cf247_s2011_deadline_companion_binding_parity.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s2011: the binding is the candidate companion rule, printed code only', () => {
  expect(CODE).toContain("and l.link_type in ('official_course', 'official'))")
  expect(CODE).toContain("security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)")
  expect(CODE).toContain("s.course_id = p_course and s.basis = 'cricos_code')")
  expect(CODE).not.toMatch(/exact_title/)
})

test('s2011: one guarded edit of the deadline proof, read back', () => {
  expect(CODE).toContain("<> '986ed5c4cae14cf18e0005fb645933ce' then")
  expect(CODE).toContain("when t.bound is distinct from true and not security.d74_deadline_companion_bound_v1(p_provider, t.evidence_id, t.source_url, t.course_id) then 'OFFICIAL_COURSE_BINDING_MISSING'")
  expect(CODE).toContain("raise exception 's2011 read-back")
  expect(CODE).not.toMatch(/delete from|drop |cron\.schedule|\b\d{5,6}[A-Z]\b|https?:\/\//i)
})
