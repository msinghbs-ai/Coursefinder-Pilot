// Guards: CF-247 s1597 and s1598 (Platform Admin 4 Dec 07:15: WP0.2b crawl spend settled at pages stored; WP0.6 rebind settles identity from
// stored evidence without the retired coverage-read; D34 write fences for the AER, scholarship and description writers).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const A = fs.readFileSync('supabase/migrations/20261213062000_cf247_s1597_crawl_settle_rebind_from_evidence.sql', 'utf8')
const B = fs.readFileSync('supabase/migrations/20261213063000_cf247_s1598_d34_write_fences_aer_scholarships_descriptions.sql', 'utf8')

test('WP0.2b: a crawl finish settles at the reported credits or else at pages stored; finished crawls settled', () => {
  expect(A).toContain("v_units := coalesce(p_credits, r.pages_stored::numeric)")
  expect(A).toContain("security.spend_settle_v1(c.reservation_key, c.pages_stored::numeric")
  expect(A).toContain("'71a367adbde3fe16fadd5197255203d6'")
})

test('WP0.6: rebind settles cricos_code from a stored copy\'s container reading and never waits on coverage-read', () => {
  expect(A).toContain("'d83bb31d74edd78bd933e555ed2ab87e'")
  expect(A).toContain("identity_basis = 'cricos_code', evidence_id = v_ev")
  expect(A).not.toMatch(/next_read_at = now\(\)/)
  expect(A).toContain("x.route = 'fields_v1'")
})

test('D34: six fence triggers on the AER, scholarship and description tables; stale, unfenced-governed and held writes handled', () => {
  for (const t of ['catalogue.course_entry_requirements', 'catalogue.provider_entry_matrix', 'catalogue.provider_qualification_requirements',
                   'scholarship.scholarships', 'catalogue.courses', 'catalogue.providers']) expect(B).toContain(`on ${t}`)
  expect(B).toContain("raise exception 'STALE_CLAIM")
  expect(B).toContain("raise exception 'UNFENCED_GOVERNED_WRITE")
  expect(B).toContain('new.description := old.description')
  expect(B).toContain("before update of description on catalogue.courses")
  expect(B).toContain("create or replace function security.mdg_governed_begin_v2")
})

test('D35: VU 02475D renamed by display name only; nothing deleted or merged', () => {
  const C = fs.readFileSync('supabase/migrations/20261213064000_cf247_s1599_d35_vu_02475d_display_name.sql', 'utf8')
  expect(C).toContain("display_name = 'Victoria University (Sydney and Brisbane)'")
  expect(C).not.toMatch(/canonical_name\s*=/)
  expect(C).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('neither migration drops, deletes, schedules or touches the consumer API', () => {
  for (const m of [A, B]) {
    expect(m).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
    expect(m).not.toMatch(/cron\.schedule|website_v[23]_|zoho_edge_|zoho_v3_/)
    expect(m).toMatch(/^-- Replaces: /m); expect(m).toMatch(/^-- Retires: /m)
  }
})
