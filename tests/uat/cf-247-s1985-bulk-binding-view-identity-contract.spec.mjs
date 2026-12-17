// Guards: CF-247 s1985 Engine-BulkBindingView correction (Platform Admin approval by name 17 Dec 2026 15:11; SS-Programme-Control #3440 HOLD; Platform Admin P0 18:01 item 1): the configured international view never replaces or changes a query the bound page carries (major, campus, course, edition)
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175200_cf247_s1985_bulk_binding_view_keeps_identity.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1985: bound query kept exactly; the view only added beside it; view keys on the bound page hold; no catalogue value', () => {
  expect(CODE).toContain('if v_bq = v_sq then return true; end if;')
  expect(CODE).toContain("if v_bq = '' then return security.bulk_view_query_v1(v_q, v_sq); end if;")
  expect(CODE).toContain("where split_part(b.kv, '=', 1) = split_part(w.kv, '=', 1)) then return false; end if;")
  expect(CODE).toContain("left(v_sq, length(v_bq) + 1) = v_bq || '&'")
  expect(CODE).toContain("join pipeline.uni_adapter_mapping_versions m on (m.provider_id, m.version) = (s.provider_id, s.active_version)")
  expect(CODE).not.toMatch(/https?:\/\/[a-z]/i)
  expect(CODE).not.toMatch(/insert into|update pipeline|update catalogue|delete from|drop table|drop function|cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1985/bulk-binding-view-identity-sql-test.sql', 'utf8')
  for (let n = 1; n <= 13; n++) expect(fx).toContain(`'PASS ${n} `)
})
