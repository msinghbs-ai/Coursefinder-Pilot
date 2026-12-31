// Guards: CF-247 s2370 FeeReadback-FirstYearBasis (COORD-S1 release 659): the fee read-back accepts a headline that carries the fee's own basis, word for word, beside its v2 wording; amount, year and currency are compared as before, and the frozen v2 wording is not changed.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2370_fee_readback_first_year.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2370_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')

test('one exact replacement in one read-only function', () => {
  expect(sql).toContain('79606c62ec6241a3fc4ddf2f7d94b442'); expect(sql).toContain('is not found exactly once')
  expect(code).toContain("p_headline->>'basis' in (r.basis, api.website_v2_fee_basis(r.basis))")
  expect(code).not.toMatch(/\b(create|drop|alter|delete|insert|update|truncate)\s+(or\s+replace\s+)?(function|table|view|from|into|catalogue|pipeline|api)\b/i)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('no basis word, amount or year is written in the engine', () => { expect(code).not.toMatch(/first_year|unspecified|\bannual\b|20[2-9][0-9]\b/i) })

test('the database proof covers the fees, the other bases and the refusals', () => {
  const t = fs.readFileSync('supabase/tests/s2370_fee_readback_first_year.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', 'cardinality(v_p) < 2', 'CF-DBTEST-PASSED s2370']) expect(t).toContain(k)
})
