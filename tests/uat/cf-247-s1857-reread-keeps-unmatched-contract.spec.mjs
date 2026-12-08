// Guards: CF-247 s1857 (S1ENG-20261208-057 E8, COORD-20261208-481 "BOTH"): a re-read supersedes an earlier entry proposal only when the new reading carries the same qualification for that country (otherwise it is kept as an earlier reading's row), and a plain Approve never supersedes active rows of a country the approved reading leaves out.
// CF-247 s1857. supabase/migrations/20261213293100_cf247_s1857_reread_keeps_unmatched_and_plain_approve.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = fs.readdirSync('supabase/migrations').find((f) => /_cf247_s1857_reread_keeps_unmatched_and_plain_approve\.sql$/.test(f))
const M = fs.readFileSync(`supabase/migrations/${FILE}`, 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edits; nothing dropped or deleted; housekeeping lines', () => {
  expect(M).toMatch(/^-- Replaces: security\.entry_matrix_reread_keep_v1/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  for (const md5 of ['f2e635dc0265541515e6352ad56a69bd', 'd3f7b6e18a3281c87649e6d73c72c384']) expect(body).toContain(`<> '${md5}' then`)
})

test('(a) superseded only for the same qualification; otherwise kept as an earlier reading row', () => {
  expect(body).toContain('and (n.row_hash = o.row_hash')
  expect(body).toContain("'reread_kept_unmatched', exists (")
  expect(body).toContain("jsonb_build_object('reread_missing_country', true, 'kept_at', now(),")
})

test('(b) a plain Approve supersedes only in countries the approved reading carries', () => {
  expect(body).toContain('-- s1857 (E8): only in a country the approved reading carries; a country it leaves out keeps its active rows')
  expect(body).toContain("and not coalesce(p.provenance ? 'reread_missing_country', false) and p.country_code = m.country_code);")
})
