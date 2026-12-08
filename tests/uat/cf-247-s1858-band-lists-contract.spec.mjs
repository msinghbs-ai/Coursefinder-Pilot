// Guards: CF-247 s1858 (S1ENG-20261208-078): a value given for a list of named English bands ("6.5 in Reading & Writing and 7.5 in Speaking & Listening") goes to each band listed, before an every-band rule fills what is still missing; bands are never collapsed.
// CF-247 s1858. supabase/migrations/20261213293300_cf247_s1858_band_lists.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = fs.readdirSync('supabase/migrations').find((f) => /_cf247_s1858_band_lists\.sql$/.test(f))
const M = fs.readFileSync(`supabase/migrations/${FILE}`, 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edits; nothing dropped or deleted; housekeeping lines', () => {
  expect(M).toMatch(/^-- Replaces: security\.ielts_named_block_v1/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  for (const md5 of ['8738f9e57a24b4400952215247172352', 'acfef18bce4b1092f0d3205880f01b62']) expect(body).toContain(`<> '${md5}' then`)
})

test('band lists joined by & , and "and" are read; the read-back checks both VU wordings', () => {
  expect(body).toContain("b || '\\s+in\\s+(?:the\\s+)?(' || comp || '(?:\\s*(?:,|&|and)\\s*' || comp || ')+)'")
  expect(body).toContain('|\\s+and\\s+|\\s*&\\s*)')
  expect(body).toContain("s1858 read-back: VU 042907J wording is not read band by band")
  expect(body).toContain("s1858 read-back: VU 080229E wording changed")
})
