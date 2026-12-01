// Guards: CF-247 s1505 (Platform Admin 1 Dec 2026 14:45 AEDT, BL-10 approved): Portal search v2 reads folded titles through indexes in stage 18, so
// broad searches stay under the signed-in time limit, and every answer is the same as before (post-check against the replaced function).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210090000_cf247_s1505_portal_search_v2_broad_speed.sql', 'utf8')

test('s1505: indexed folded titles; the same ranking inputs', () => {
  expect(SQL).toContain("on catalogue.courses (security.portal_fold_v1(coalesce(nullif(display_title, ''), canonical_title)));")
  expect(SQL).toContain("using gin (security.portal_fold_v1(coalesce(nullif(display_title, ''), canonical_title)) extensions.gin_trgm_ops);")
  expect(SQL).toContain('$function$(z.course_id = any(v_qids)) desc$function$')
  expect(SQL).toContain("and (' ' || security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) || ' ') like '% ' || w || ' %'")
  expect(SQL).toContain("where length(w) < 3 and (' ' || security.portal_fold_v1(s.title) || ' ') like '% ' || w || ' %'")
  expect((SQL.match(/\$function\$/g) || []).length % 2).toBe(0)
})

test('s1505: checked against the live body and the replaced function; nothing dropped', () => {
  expect(SQL).toContain("'09ecbab6d6c9b0c74423ed5c23eafa98'")
  for (const q of ['engin in perth', 'sydney under 30K', 'it in sydney', 'Bachelor of Business', 'nursing in sydney under 30K', '106623K']) expect(SQL).toContain(`'${q}'`)
  expect(SQL).toContain("'sort', 'best', 'offset', 20, 'page_size', 20")
  expect(SQL).toMatch(/-- Replaces: catalogue\.portal_course_search_v2 as changed by 20261210060000 \(s1502\)\n-- Retires: nothing/)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
