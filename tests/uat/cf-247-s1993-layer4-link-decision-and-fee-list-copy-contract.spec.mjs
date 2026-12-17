// Guards: CF-247 s1993 (Platform Admin, approved by name 17 Dec 2026 18:59 AEDT, item 4): Layer 4 official_course_link items are decided by the course page route; the fee-list route uses an untagged own-host stored copy of the registered list and prefers the registration's own form
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175900_cf247_s1993_layer4_link_decision_and_fee_list_copy.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1993: five guarded edits; no catalogue value; nothing deleted', () => {
  for (const md5 of ['4b0debf34c520b78f15a0393a23eaf0b', '35eab16ad77263465e08475763a5cd9d', 'f11885d54010178976a07224b1c3a7dd', '928dac7d79d591cd7970cb1262f234bb']) expect(MIG).toContain(`<> '${md5}' then`)
  expect(CODE).toContain("elsif v_item.field_code in ('official_course_url','official_course_link') then")
  expect(CODE).toContain("security.provider_page_host_v1(gap.provider_id,e.source_url)='own'")
  expect(CODE).not.toMatch(/https?:\/\/[a-z]/i)
  expect(CODE).not.toMatch(/delete from|drop table|drop function|cron\.schedule|update catalogue/i)
  const fx = fs.readFileSync('tests/fixtures/s1993/layer4-link-decision-and-fee-list-copy-sql-test.sql', 'utf8')
  for (let n = 1; n <= 4; n++) expect(fx).toContain(`'PASS ${n} `)
})
