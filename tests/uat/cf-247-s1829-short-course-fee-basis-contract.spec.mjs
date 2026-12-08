// Guards: CF-247 s1829 (COORD-20261208-460, P0): an annual or first-year fee keeps its annual basis on a course shorter than a year (never total, never multiplied); a D74 supersede across bases is FEE_BASIS_CONFLICT; wrong rows are corrected only by a capped, logged, reversible tool (previous row put back, or the row held); guarded edits.
// CF-247 s1829. supabase/migrations/20261213290500_cf247_s1829_short_course_fee_basis.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213290500_cf247_s1829_short_course_fee_basis.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping, guarded edits, no validator setting; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).not.toContain("('pipeline','validator.")
  expect(body).toContain("<> 'a90fbd03d478f915600f299e26580ffb' then")
  expect(body).toContain("<> '50e19f51751667ca3c78dbbb274600a2' then")
})

test('annual stays annual; basis conflicts are held; correction puts back or holds, logged with the reverse', () => {
  expect(body).toContain("if position('short_course_whole_fee' in pg_get_functiondef(v_sig)) > 0 then raise exception")
  expect(body).toContain("and lower(coalesce(row.basis,'')) not in ('annual','year','per_year','indicative_annual','first_year')) then 'FEE_BASIS_CONFLICT'")
  expect(body).toContain("when coalesce(f.source_fee_key, '') !~ ':d74:' then 'NOT_A_D74_ROW' end;")
  expect(body).toContain("where id = any (v_old) and status = 'superseded';")
  expect(body).toContain("values ('fees', 'fee_short_course_basis_correct', f.id::text,")
})
