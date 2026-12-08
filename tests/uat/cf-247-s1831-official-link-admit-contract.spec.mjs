// Guards: CF-247 s1831 (COORD-20261208-441 item 3; GOLD2): an official course link is admitted only from a stored page of the university's own site, by the reader rule's bases (printed CRICOS naming only this course, the university's own course code held by only this course, or an exact unique title), never a domestic view or a previously used address; a partial title goes to Layer 4; each link carries a pilot_write_v1 receipt; catalogued rollup target with a batch setting.
// CF-247 s1831. supabase/migrations/20261213291500_cf247_s1831_official_link_admit.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213291500_cf247_s1831_official_link_admit.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: setting, rule, catalogued rollup target, register; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("('pipeline','batch.official_link_admit',")
  expect(body).toContain("('all', 'official_link_bases', 'Official link proofs',")
  expect(body).toContain("values('official-link-admit',null,'select security.official_link_admit_v1()'")
  expect(body).toContain("values('official-link-admit','Platform upkeep',27,")
})

test('own site only, exact proofs, no domestic view, no reopened address, partial to Layer 4, receipt per link', () => {
  expect(body).toContain("join pages p on p.pid = n.provider_id and security.provider_page_host_v1(n.provider_id, p.source_url) = 'own'")
  expect(body).toContain("and not security.d74_domestic_course_url_v2(n.provider_id, p.source_url)")
  expect(body).toContain("where c2.provider_id = n.provider_id and c2.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = any (p.codes)) = 1")
  expect(body).toContain("values ('course', c.course_id, 'official_course_link', c.evidence_id, null, jsonb_build_object('url', c.source_url, 'basis', 'partial_title'),")
  expect(body).toContain("jsonb_build_object('contract', 'pilot_write_v1', 'by', 'S2-Dev-B official-link-admit', 'table', 'catalogue.course_links', 'field', 'official_course_url',")
})
