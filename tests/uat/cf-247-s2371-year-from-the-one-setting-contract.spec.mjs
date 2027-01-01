// Guards: CF-247 s2371 Year-FromTheOneSetting (COORD-S1 release 661 section 6): the year the platform collects comes from one setting (d74.intake_reporting_year_ahead, read through security.d74_reporting_year_v1); no migration after it adds a year to the calendar by itself.
// Source contract on the migrations (no database). The rolled-back database proof is supabase/tests/s2371_year_from_the_one_setting.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { migrationNames, migrationPath } from './support/migration-files.mjs'

const name = migrationNames().find((f) => f.includes('_s2371_')), sql = fs.readFileSync(migrationPath(name), 'utf8')
const strip = (s) => s.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')

test('exact replacements in definitions checked before and after', () => {
  const [pre, rep, post] = sql.split('select * from (values').slice(1).map((p) => p.split(') z(')[0])
  const names = (s) => [...s.matchAll(/^\s+\('([^']+)',/gm)].map((m) => m[1])
  expect(names(pre).length).toBe(22); expect(names(post)).toEqual(names(pre)); expect(new Set(names(rep))).toEqual(new Set(names(pre)))
  for (const s of [pre, post]) expect(s.match(/'[0-9a-f]{32}'/g).length).toBe(22)
  expect(sql).toContain('is not found exactly once')
  expect(names(pre).some((f) => /website|zoho|^api\./.test(f))).toBe(false)
})

test('no value is changed, nothing dropped, no year written', () => {
  const code = strip(sql)
  expect(code).not.toMatch(/\b(drop|truncate|delete from)\b/i)
  expect(code).not.toMatch(/\bset\s+value\b|,\s*value\s*=/i)
  expect(code).not.toMatch(/\b20[2-9][0-9]\b/)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('no later migration works the year out by itself', () => {
  for (const f of migrationNames().filter((f) => f.endsWith('.sql') && f > name)) {
    const bad = strip(fs.readFileSync(migrationPath(f), 'utf8')).split('\n').filter((l) => /extract\s*\(\s*year\s+from[^;]*\)\s*(::\s*(int|integer))?\s*\+\s*1\b/i.test(l))
    expect(bad, f).toEqual([])
  }
})
