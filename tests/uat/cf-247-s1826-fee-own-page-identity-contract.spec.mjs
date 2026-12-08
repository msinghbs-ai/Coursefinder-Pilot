// Guards: CF-247 s1826 (COORD-20261208-452 item 1): the fee identity gate accepts a row whose own evidence is the course's official link or bound page and on which a reader read the course's own CRICOS code (guarded edit); unverified rows are re-verified only through the gates, capped, logged with the reverse, and never deleted.
// CF-247 s1826. supabase/migrations/20261213290300_cf247_s1826_fee_own_page_identity.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213290300_cf247_s1826_fee_own_page_identity.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping and a guarded gate edit; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("<> '93a76ad536a8c4b755c6c83a18810c22' then")
  expect(body).toContain("('pipeline','fees.identity_reverify_max',")
})

test('own page proof: the official link or bound page, a CRICOS code, read by a reader; re-verify goes through the gates', () => {
  expect(body).toContain("select security.cricos_code_ok_v1(c.provider_id, c.code)")
  expect(body).toContain("where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active'")
  expect(body).toContain("r.output->'cricos_codes' ? c.code")
  expect(body).toContain("if new.evidence_id is not null and security.fee_own_page_identity_v1(new.course_id, new.evidence_id) then return new; end if;")
  expect(body).toContain("update catalogue.course_fees set status = 'active', updated_at = now() where id = f.id;  -- the identity and year gates decide")
})
