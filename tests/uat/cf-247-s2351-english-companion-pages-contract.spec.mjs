// Guards: CF-247 s2351 English-CompanionPages (COORD-S1 releases 597 and 598): the migration's own promises, read from its text. What it does on live rows is in supabase/tests/s2351_english_companion_pages.sql
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

const MIG = readFileSync(new URL('../../supabase/migrations/20261217230891_cf247_s2351_english_companion_pages.sql', import.meta.url), 'utf8')
const CODE = MIG.replace(/--.*$/gm, '')

test('the bound page comes first; a companion page is asked only when it gives no score, and is proved by its heading and code', () => {
  const f = CODE.slice(CODE.indexOf('create or replace function security.admit_now_english_proofs_v1'), CODE.indexOf('create or replace function security.admit_now_replace_guard_v2'))
  expect(f.indexOf('admit_now_english_page_proofs_v1(array[v_course], null)')).toBeGreaterThan(0)
  expect(f.indexOf('entry_companion_copies_v1(v_provider, v_course)')).toBeGreaterThan(f.indexOf('v_silent) or z.value'))
  expect(f).toContain("string_to_array('NO_ENGLISH_ON_PAGE INTERNATIONAL_VIEW_UNPROVED DOMESTIC_VIEW_SELECTED', ' ')")
  for (const why of ['COMPANION_PAGES_DIFFER', 'COMPANION_NOT_PROVED']) expect(CODE).toContain(why)
  expect(CODE).toContain("when security.entry_companion_basis_v1(p_provider, v_course, p_evidence) is not null then v_course end")
})

test('the replacement takes a proved companion page, and a past edition is held whatever the address', () => {
  const g = CODE.slice(CODE.indexOf('create or replace function security.admit_now_replace_guard_v2'))
  expect(g).toContain('security.entry_companion_copies_v1(v_provider, p_course) k where k = p_new_evidence')
  expect(g.indexOf("'OWN_PAGE_OF_A_PAST_EDITION'")).toBeGreaterThan(g.indexOf("'OWN_PAGE_NOT_PROVED_BY_CODE'")); expect(g).toMatch(/end if;\s+if \(select max\(m\[1\]::integer\)/)
})

test('nothing is dropped, written to the catalogue, switched on, set or opened, and no address or word of a university stands here', () => {
  expect(CODE).not.toMatch(/\b(drop|delete|truncate)\b/i); expect(CODE).not.toMatch(/(update|insert into)\s+(catalogue|ref|cron|pipeline\.(reader_rules|platform_toolset_settings))/i); expect(MIG).not.toMatch(/https?:\/\//)
  expect(CODE.match(/insert into [a-z_.]+/g)).toEqual(['insert into pipeline.component_register']); expect(CODE).not.toMatch(/grant /i); expect(CODE).toMatch(/from public, anon, authenticated, service_role;/)
  for (const h of ['-- Replaces:', '-- Retires:', '-- Guards:']) expect(MIG).toContain(h)
})
