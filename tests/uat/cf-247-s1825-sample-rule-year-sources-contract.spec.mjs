// Guards: CF-247 s1825 (COORD-20261208-430; S2-Adapters-20261208-061): the qualification sample check proves a fee's year exactly as admission does (security.d74_year_source_v1 over the fees reader rule year_sources, the page address and stored text), by a guarded edit.
// CF-247 s1825. supabase/migrations/20261213280500_cf247_s1825_sample_rule_year_sources.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213280500_cf247_s1825_sample_rule_year_sources.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edit; nothing dropped or deleted; housekeeping lines', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("<> '65eaa39c9a1ee7ba813c650af4e94a3a' then")
})

test('the year is proved through the same function and rule as admission', () => {
  expect(body).toContain("v_year_sources jsonb := security.reader_rule_v1(p_provider, 'fees', 'year_sources', null);")
  expect(body).toContain("security.d74_year_source_v1(p_provider, p_year, v_year_sources, f.q, f.url, f.t) is null then 'target_year_unproved'")
})
