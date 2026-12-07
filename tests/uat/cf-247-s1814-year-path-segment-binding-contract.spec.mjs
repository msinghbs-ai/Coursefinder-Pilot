// Guards: CF-247 s1814 (COORD-20261208-427 item 13; s1754 the path is never loosened unless a rule says so; s1801 reader rules): a last path segment that is a year is set aside when a course page is bound to its official link only where the provider's reader rule all.path_year_segment is ignored (global exact); SCU is set to ignored, logged; the rest of the path and the query still match exactly.
// CF-247 s1814. supabase/migrations/20261213247300_cf247_s1814_year_path_segment_binding.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213247300_cf247_s1814_year_path_segment_binding.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: guarded edit, nothing dropped or deleted, register row', () => {
  expect(M).toMatch(/^-- Replaces: security\.d74_same_course_page_v1 as live on 8 Dec 2026 \(body md5 1cf6dd03b4752dc4a59fd87d64141796\)\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("<> '1cf6dd03b4752dc4a59fd87d64141796' then")
  expect(body).toContain("raise exception 'post-check: the s1814 edit is not in the live body';")
  expect(body).toContain("('setting', 'reader_rules.all.path_year_segment', 'L4 admit', 'Admission',")
})

test('the rule is a reader rule with exact as the global value; only ignored sets the year segment aside', () => {
  expect(body).toContain("('all', 'path_year_segment', 'Course page year in the path',")
  expect(body).toContain("'enum', '[\"exact\", \"ignored\"]'::jsonb, 1, 'choice', 'security.d74_same_course_page_v1', true,")
  expect(body).toContain("select 'global', null, 'all', 'path_year_segment', '\"exact\"'::jsonb,")
  expect(body).toContain("select coalesce(security.reader_rule_v1(p_provider, 'all', 'path_year_segment', to_jsonb('exact'::text)) #>> '{}', 'exact') y")
  expect(body).toContain("(select case when yr.y = 'ignored' then regexp_replace(b.p, '/20[0-9]{2}$', '') else b.p end")
})

test('SCU is set through the logged reader rule route and read back; another course or provider does not bind', () => {
  expect(body).toContain("perform security.reader_rule_apply_v1('provider', scu, 'all', 'path_year_segment', '\"ignored\"'::jsonb,")
  expect(body).toContain("or security.d74_same_course_page_v1(scu, 'https://handbook.scu.edu.au/study/courses/bachelor-of-business-3007255/2024', 'https://handbook.scu.edu.au/study/courses/bachelor-of-education-3007002/2027')")
  expect(body).toContain("or security.d74_same_course_page_v1('f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6', 'https://www.cqu.edu.au/courses/x/2024', 'https://www.cqu.edu.au/courses/x/2027') then")
  expect(body).toContain("raise exception 'post-check: year-in-path binding is not as designed';")
})
