// Guards: CF-247 s1507 (native course-page read timed out on its held-copy lookup, 1 Dec 2026): the lookup goes through the lower(source_url) index and
// keeps the same exact addresses as s1503.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210100000_cf247_s1507_native_course_stored_lookup_index.sql', 'utf8')

test('s1507: indexed lookup, same exact addresses, same freshness', () => {
  expect(SQL).toContain("where lower(e.source_url) in (lower(p_url), lower(rtrim(p_url, '/')), lower(rtrim(p_url, '/') || '/'))")
  expect(SQL).toContain("and e.source_url in (p_url, rtrim(p_url, '/'), rtrim(p_url, '/') || '/')")
  expect(SQL).toContain("make_interval(days => security.pipeline_num_v1('aer.stale_source_days', 90)::int)")
  expect(SQL).toMatch(/-- Replaces: .+\n-- Retires: nothing/)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
