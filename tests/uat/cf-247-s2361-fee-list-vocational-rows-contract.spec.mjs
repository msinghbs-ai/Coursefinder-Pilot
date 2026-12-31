// Guards: CF-247 s2361 FeeSchedule-VocationalRowsBySetting (COORD-S1 release 648): on a fee list that says so, a named vocational course counts from the platform's own lowest fee for its level; every other list and
// every other course keeps the common range. The worker's own functions, run on invented rows, and the source contract on the migration.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const S = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const cut = (from, to) => S.slice(S.indexOf(from), S.indexOf(to))
const W = new Function(transformSync((cut('function schedulesFrom', 'function htmlTextLines') + cut('const CODE_CELL', 'const j = (b: unknown')).replace(/export function/g, 'function'), { loader: 'ts' }).code + '\nreturn { codeFloorsOf, schedulesFrom, parseRows }')()
const dir = 'supabase/migrations/', sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2361_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const proof = fs.readFileSync('supabase/tests/s2361_fee_list_vocational_rows.sql', 'utf8')
const rules = (codeFloors) => ({ cells: [/^\$\d{1,3}(,\d{3})+$/], range: [12000, 150000], exclude: [], ...(codeFloors ? { codeFloors } : {}) })
const rows = ['Certificate of Alfa | 012345A | $9,000', 'Diploma of Beta | 023456B | $9,000', 'Bachelor of Gamma | 034567C | $20,000', 'Diploma of Delta | 045678D | $200,000']
const read = (r) => W.parseRows(rows, r).rows.map((x) => `${x.course_cricos}:${x.amount}`)

test('only a code with its own lowest fee is read below the common lower end; the upper end stays', () => {
  expect(read(rules())).toEqual(['034567C:20000'])
  expect(read(rules({ '012345A': 5000 }))).toEqual(['012345A:9000', '034567C:20000'])
  expect(read(rules({ '012345A': 9500 }))).toEqual(['034567C:20000'])  // below its own lowest fee: not read
  expect(read(rules({ '045678D': 5000 }))).toEqual(['034567C:20000'])
  // one cell with two codes: each must be allowed
  expect(W.parseRows(['Both | 012345A, 023456B | $9,000'], rules({ '012345A': 5000 })).rows).toEqual([])
})

test('the worker takes the lowest fees of named codes only, and of a list that has them only', () => {
  expect(W.codeFloorsOf({ codes: ['012345A'], codeFloors: { '012345A': 5000, '023456B': 5000 } })).toEqual({ codeFloors: { '012345A': 5000 } })
  for (const v of [{ codeFloors: { '012345A': 5000 } }, { codes: ['012345A'] }, { codes: ['012345A'], codeFloors: { '012345A': '5000' } }, { codes: ['012345A'], codeFloors: { '012345A': 0 } }]) expect(W.codeFloorsOf(v)).toEqual({})
  const base = { provider_cricos: '00000A', url: 'https://example.test/list.pdf', fee_year: 2031, basis: 'x', label: 'x', codes: ['012345A'] }
  expect(W.schedulesFrom({ a: base }).a).not.toHaveProperty('codeFloors'); expect(W.schedulesFrom({ a: { ...base, codeFloors: { '012345A': 5000 } } }).a.codeFloors).toEqual({ '012345A': 5000 })
  expect(S).toContain('if (sc.codeFloors) readRules.codeFloors = sc.codeFloors;'); expect(S).toContain('const VERSION = "fee-schedule-etl-v0.9.47"')
})

test('the lowest fee is the level check\'s own setting, for a named vocational course; no amount stands in the change', () => {
  for (const w of ["'d74.fee_level.' || l.code", 'o.vet_national_code', 'p_reg.skip_vet is false and cardinality(p_reg.codes) > 0', 'b.low > 0 and b.high >= b.low']) expect(code).toContain(w)
  expect(code).not.toMatch(/\b(?:12000|9242|5250|10795)\b/)
})

test('a held list only, with a receipt and its way back; a list in use, without codes or with another course is refused', () => {
  for (const w of ["r.state <> 'held'", 'the list names no codes', 'not a vocational course with a fee band', "'reverse', format("]) expect(code).toContain(w)
  for (const w of ['names no codes', 'not a vocational course', 'a level without a band', 'in use', 'no reason', 'no such list', 'CF-DBTEST-PASSED s2361']) expect(proof).toContain(w)
})

test('nothing dropped, scheduled or set; closed to callers without a role; no university, address or code', () => {
  expect(code).not.toMatch(/\bdrop\s|\bdelete\s+from\b|\btruncate\b|create\s+temp|create\s+table|alter\s+table|cron\.|https?:\/\/|\b\d{6}[A-Z]\b/i); expect(sql).not.toContain('$mig$')
  const revoked = code.slice(code.indexOf('revoke all on function'), code.indexOf('from public, anon, authenticated'))
  for (const m of code.matchAll(/create function (security\.\w+)\(/g)) expect(revoked).toContain(m[1] + '(')
  expect(code).toContain("'c21b8c981afe53e6a2bb3a372ac7f018'"); expect(sql).toMatch(/^-- Retires: nothing$/m); expect(proof).not.toMatch(/create\s+temp|\b\d{6}[A-Z]\b/i)
})
