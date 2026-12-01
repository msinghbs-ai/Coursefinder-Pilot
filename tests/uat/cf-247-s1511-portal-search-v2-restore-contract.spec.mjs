// Guards: CF-247 s1511 (incident 1 Dec 2026 17:31 AEDT, 42P01 after s1509): Portal search v2 is restored exactly to its s1505 body, and the post-check
// runs v2 alone in its session (as a signed-in search does), never after another function that could create the tables it reads.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210120000_cf247_s1511_portal_search_v2_restore_s1505.sql', 'utf8')

test('s1511: the s1505 body, checked by md5; v2 tested alone', () => {
  expect(SQL).toContain("<> 'cc0e38d2bab02445ab35fd2ebd374cff' then")
  expect(SQL).toContain('portal_search_rank')
  expect(SQL).toContain('on commit drop')
  expect(SQL).not.toContain('portal_v2_rank (')
  expect(SQL).not.toMatch(/pg_temp\.s15\d\d_v2_before/)
  expect(SQL).toMatch(/-- Replaces: catalogue\.portal_course_search_v2 as changed by 20261210110000 \(s1509\)\n-- Retires: nothing/)
  expect(SQL.replace(/\$function\$[\s\S]*?\$function\$/g, '')).not.toMatch(/^\s*(drop|delete|truncate)\b/im)  // outside the function body (as s42 reads it)
})
