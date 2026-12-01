// Guards: CF-247 s1509 (Platform Admin 1 Dec 2026 17:00 AEDT, BL-10 step 2): Portal search v2 keeps its working tables for the session (no rebuild and
// re-plan on each search), under names of its own, emptied before each use; every answer is the same as before.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210110000_cf247_s1509_portal_search_v2_session_tables.sql', 'utf8')

test('s1509: counted replacements against the live body; no on-commit drop, own names, no re-plan per search', () => {
  expect(SQL).toContain("'cc0e38d2bab02445ab35fd2ebd374cff'")
  expect(SQL).toContain("f text[] := array[' on commit drop;', 'portal_search_vec', 'portal_search_rank', E'  analyze pg_temp.portal_v2_pass;\\n', E'    analyze pg_temp.portal_v2_prog;\\n'];")
  expect(SQL).toContain('n int[] := array[8, 5, 5, 1, 1];')
  expect(SQL).toContain("if d ~ 'on commit drop' or d ~ 'portal_search_(vec|rank)' or d ~* '\\manalyze\\M' then raise exception 'pre-check: a replacement was missed'; end if;")
})

test('s1509: answers checked one statement each; nothing dropped', () => {
  for (const q of ['engin in perth', 'sydney under 30K', 'nursin in sydne under 30K', 'Bachelor of Business', '106623K', 'MBA in Sydney']) expect(SQL).toContain(`'${q}'`)
  expect(SQL).toMatch(/-- Replaces: catalogue\.portal_course_search_v2 as changed by 20261210090000 \(s1505\)\n-- Retires: nothing/)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
