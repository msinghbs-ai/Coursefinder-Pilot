// Guards: CF-247 s1846 (S1ENG-20261208-057 E2, COORD-20261208-465): an English requirement carries no edition year, so a provider's english.year_sources may name "not_required" and the English proofs (IELTS and the other tests) then skip only the year check; the fees and intakes year sources and the shared security.d74_year_source_v1 are unchanged.
// CF-247 s1846. supabase/migrations/20261213292200_cf247_s1846_english_year_not_required.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = fs.readdirSync('supabase/migrations').find((f) => /_cf247_s1846_english_year_not_required\.sql$/.test(f))
const M = fs.readFileSync(`supabase/migrations/${FILE}`, 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edits; nothing dropped or deleted; housekeeping lines', () => {
  expect(M).toMatch(/^-- Replaces: security\.d74_english_proofs_v2/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  for (const md5 of ['ca2c21e6174fa8316b9d394cdf7f90e4', '717328c20fccfe9ee5bc30bd1b666e74']) expect(body).toContain(`<> '${md5}' then`)
})

test('not_required is an English choice only and skips only the year check', () => {
  expect(body).toContain(`set allowed = '["quote", "url_path", "page_heading", "calendar_edition", "not_required"]'::jsonb`)
  expect(body).toContain("where field = 'english' and rule_key = 'year_sources'")
  expect(body).toContain('s1846: not_required must stay English only')
  expect(body).toContain("when not coalesce(cfg.year_sources ? 'not_required', false)")
  expect(body).toContain('s1846 read-back: the shared year source must not change')
  expect(body).toContain("when 'TOEFL' then 'TOEFL_IBT'")
})
