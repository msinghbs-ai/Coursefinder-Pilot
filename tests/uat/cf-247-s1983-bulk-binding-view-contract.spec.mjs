// Guards: CF-247 s1983 Engine-BulkBindingView (Platform Admin approval by name 17 Dec 2026 15:11 AEDT; COORD-S1 #3421): the bulk binding check accepts the bound page in its configured international view or with a trailing slash; a domestic view, a different major, another page and an unread page stay held
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175000_cf247_s1983_bulk_binding_view.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1983: one guarded edit of bulk_admit_v1; the view comes from the active adapter; no catalogue value', () => {
  expect(MIG).toContain("<> '2fc040c3e19eb706e9f4effe07f06c6b' then")
  expect(CODE).toContain("and (b.url = m.source_url or security.bulk_bound_page_v1(m.provider_id, b.url, m.source_url))) then 'BULK_NOT_BOUND_OFFICIAL_PAGE' end")
  expect(CODE).toContain("m.mapping#>>'{page_view,type}' = 'query'")
  expect(CODE).toContain("join pipeline.uni_adapter_mapping_versions m on (m.provider_id, m.version) = (s.provider_id, s.active_version)")
  expect(CODE).not.toMatch(/https?:\/\/(?!uni\.invalid)[a-z]/i)
  expect(CODE).not.toMatch(/insert into catalogue|update catalogue|delete from|drop table|drop function|cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1983/bulk-binding-view-sql-test.sql', 'utf8')
  for (const n of [1, 2, 3, 4, 5, 6, 7, 8]) expect(fx).toContain(`'PASS ${n} `)
})
