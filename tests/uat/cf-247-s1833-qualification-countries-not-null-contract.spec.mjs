// Guards: CF-247 s1833 (fault in s1803; COORD-20261208-450 item 6 re-reads): svc_entry_matrix_record writes an empty country list, never NULL, for a global or unresolved qualification row, so a page with such a row records (CSU 88c2408d, Federation 39d64629 failed before); rows with printed countries are unchanged; no consumer API change
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213290100_cf247_s1833_qualification_countries_not_null.sql', 'utf8')

test('the country list of a global or unresolved row is empty, not NULL', () => {
  expect(M).toContain("raise exception 's1833 pre-check: svc_entry_matrix_record'")
  expect(M).toContain("coalesce(case when v_qx->>'applicability' = 'countries' and jsonb_typeof(v_qx->'applicable_countries') = 'array'")
  expect(M).toContain("where upper(c) ~ '^[A-Z]{2}$') end, '{}'::text[]),")
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(fs.readFileSync('tests/fixtures/s1833/s1833-tests.sql', 'utf8')).toContain('88c2408d-b702-4b1a-9abe-b31044092559')
})
