// Guards: D74's own proof has the page text to check each quote against: the course page cycle asks for page text before fields_v1, and a page text cut short by an older limit is read once more (fix to s1905 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07)
// CF-247 s1911. supabase/migrations/20261215210000_cf247_s1911_page_text_first.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261215210000_cf247_s1911_page_text_first.sql', 'utf8')

test('page text first, one re-read of a short truncated reading, live bodies md5-checked, each edit found once, nothing dropped', () => {
  expect(s).toContain("security.pipeline_num_v1('page_text.max_chars', 300000)")
  expect(s).toContain(') >= 2')
  expect(s).toContain("security.page_text_ensure_v1(s.provider_id, v_ids, v_reason")
  expect(s).toContain("and security.page_text_complete_v1(e.id, e.content_hash))) x;")
  expect(s).toContain("<> 'bd6734365fd4da5ab59bb5139332d197'")
  expect(s).toContain("<> '04cd3118707b557bd8a186a18a99d4e7'")
  expect(s).toContain('is found % time(s)')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})
