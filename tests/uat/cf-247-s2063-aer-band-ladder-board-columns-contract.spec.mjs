// Guards: CF-247 s2063 Engine-AERBandLadderBoardColumns (#2 of the v7.4.3 engine plan; Platform Admin 19 Dec 2026 12:34 AEDT, approved by name, admin #3831;
// COORD-S1 #3832 item 1): a band_ladder reads value_columns, one board per column, each printed header the row's qualification with its own country and
// unit; one board per table and many boards in one table read the same way; a mapped column reads one cell, a missing column holds the read, an empty
// cell is named; the save accepts the same keys; Rule 0 (no catalogue value in code or migration). Synthetic tables only.
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217185800_cf247_s2063_aer_band_ladder_board_columns.sql', 'utf8')
const MAP = fs.readFileSync('supabase/functions/coverage-sweep/aer-table-map.ts', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2063_aer_band_ladder_board_columns.sql', 'utf8')
const run = (name, body) => {
  const dir = fs.mkdtempSync(`/tmp/${name}-`)
  fs.writeFileSync(`${dir}/t.ts`, `import { aerTableMapRead, aerTableMappingProblem, aerTableMapCompleteness } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
import { entryMatrixParsed } from "${process.cwd()}/supabase/functions/coverage-sweep/entry.ts";
const refs = [{ a2: "AA", a3: "AAA", name: "Alphaland", official: null }, { a2: "BB", a3: "BBB", name: "Betaland", official: null }];
const parse = (m: any) => entryMatrixParsed(m.answer, m.text, Object.assign([], { forms: [] }) as any, {});
${body}`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}
// one table, a rank column and many board columns (two mapped, one not mapped), one rank with an empty mapped cell
const WIDE = `<h1>Equivalencies</h1><table><tr><th>Rank</th><th>Board X</th><th>Board A</th><th>Board B</th></tr>
<tr><td>60</td><td>B</td><td>65</td><td>2.61</td></tr><tr><td>70</td><td>C</td><td>70</td><td>2.81</td></tr><tr><td>80</td><td>D</td><td></td><td>3.01</td></tr></table>`
// one board per table, each under its own heading, the board column printed before the rank column; plus a table with no rank column
const SPLIT = `<h3>Board A</h3><table><tr><th>Board A points</th><th>Rank Equivalent</th></tr><tr><td>70</td><td>60</td></tr><tr><td>80</td><td>70</td></tr></table>
<h3>Board B</h3><table><tr><th>Board B Average</th><th>Rank Equivalent</th></tr><tr><td>60</td><td>70</td></tr></table>
<h3>Subjects</h3><table><tr><th>Subject</th><th>Board B Equivalent</th></tr><tr><td>English</td><td>English Core</td></tr></table>`

test('many boards in one table: each mapped column gives its own qualification, country and unit; the unmapped column is not read; an empty cell is named', () => {
  const r = run('s2063-wide', `
const m = { shape: "band_ladder", band_header: "Rank", study_level: "Undergraduate",
  value_columns: [{ header_contains: "Board A", country: "AA", value_scale: "percentage" }, { header_contains: "Board B", country: "BB", value_scale: "gpa" }] };
const x = aerTableMapRead(${JSON.stringify(WIDE)}, "https://example.test/p", m as any, refs as any, []);
console.log(JSON.stringify({ problem: aerTableMappingProblem(m), rows: x.answer.rows, dropped: x.dropped, done: aerTableMapCompleteness(x), parsed: parse(x).rows?.length ?? parse(x).length }))`)
  expect(r.problem).toBeNull()
  expect(r.rows.map((x) => [x.country_code, x.qualification_name, x.benchmark_band, x.min_grade, x.grade_scale, x.study_level])).toEqual([
    ['AA', 'Board A', '60', '65', 'percentage', 'Undergraduate'], ['BB', 'Board B', '60', '2.61', 'gpa', 'Undergraduate'],
    ['AA', 'Board A', '70', '70', 'percentage', 'Undergraduate'], ['BB', 'Board B', '70', '2.81', 'gpa', 'Undergraduate'],
    ['BB', 'Board B', '80', '3.01', 'gpa', 'Undergraduate']])
  expect(r.rows.every((x) => x.quote.includes(x.qualification_name) && x.quote.includes(x.min_grade))).toBe(true)
  expect(r.rows.some((x) => x.qualification_name.includes('Board X'))).toBe(false)
  expect(r.dropped).toEqual([{ reason: 'no_minimum_published', country: 'AA', quote: 'Rank: 80 | Board A: ' }])
  expect(r.done.status).toBe('complete')
})

test('one board per table under its own heading reads the same way; a table without the rank column is not read', () => {
  const r = run('s2063-split', `
const m = { shape: "band_ladder", band_header: "Rank Equivalent", table: { header_contains: ["Rank Equivalent"], all: true },
  value_columns: [{ header_contains: "Board A points", country: "AA", value_scale: "points" }, { header_contains: "Board B Average", country: "AA", value_scale: "percentage" }] };
const x = aerTableMapRead(${JSON.stringify(SPLIT)}, "https://example.test/p", m as any, refs as any, []);
console.log(JSON.stringify({ rows: x.answer.rows, dropped: x.dropped, done: aerTableMapCompleteness(x) }))`)
  expect(r.rows.map((x) => [x.qualification_name, x.benchmark_band, x.min_grade, x.grade_scale, x.study_level])).toEqual([
    ['Board A points', '60', '70', 'points', 'Bachelor'], ['Board A points', '70', '80', 'points', 'Bachelor'], ['Board B Average', '70', '60', 'percentage', 'Bachelor']])
  expect(r.done.status).toBe('complete')
})

test('a mapped column printed nowhere holds the read; a column matching two headers is refused, never a first match', () => {
  const r = run('s2063-refuse', `
const miss = aerTableMapRead(${JSON.stringify(WIDE)}, "https://example.test/p", { shape: "band_ladder", band_header: "Rank",
  value_columns: [{ header_contains: "Board A", country: "AA", value_scale: "percentage" }, { header_contains: "Board Z", country: "BB", value_scale: "gpa" }] } as any, refs as any, []);
const two = aerTableMapRead(${JSON.stringify(WIDE)}, "https://example.test/p", { shape: "band_ladder", band_header: "Rank",
  value_columns: [{ header_contains: "Board", country: "AA", value_scale: "percentage" }] } as any, refs as any, []);
console.log(JSON.stringify({ miss: aerTableMapCompleteness(miss), missDrop: miss.dropped.filter((d: any) => d.reason === "value_column_not_found"), two: two.reason, twoRows: two.answer.rows.length }))`)
  expect(r.miss.status).toBe('incomplete')
  expect(r.missDrop).toEqual([{ reason: 'value_column_not_found', country: 'BB', quote: 'Board Z' }])
  expect(r.two).toBe('a mapped value column matches more than one column')
  expect(r.twoRows).toBe(0)
})

test('the mapping check refuses every ambiguous form; the legacy one-column ladder is unchanged', () => {
  const r = run('s2063-problem', `
const g = { shape: "band_ladder", band_header: "Rank", value_columns: [{ header_contains: "Board A", country: "AA", value_scale: "gpa" }] };
console.log(JSON.stringify([
  aerTableMappingProblem({ ...g, value_header: "Score" }), aerTableMappingProblem({ ...g, country: { from: "fixed", code: "AA" } }),
  aerTableMappingProblem({ ...g, band_header: "" }), aerTableMappingProblem({ ...g, value_columns: [] }),
  aerTableMappingProblem({ ...g, value_columns: [{ header_contains: "Board A", country: "A1", value_scale: "gpa" }] }),
  aerTableMappingProblem({ ...g, value_columns: [{ header_contains: "Board A", country: "AA" }] }),
  aerTableMappingProblem({ ...g, value_columns: [{ header_contains: "Board A", country: "AA", value_scale: "gpa" }, { header_contains: "board a", country: "BB", value_scale: "gpa" }] }),
  aerTableMappingProblem({ ...g, study_level: "" }),
  aerTableMappingProblem({ shape: "band_ladder", country: { from: "fixed", code: "AA" }, band_header: "Rank", value_header: "Score" })]))`)
  expect(r.slice(0, 8).every((x) => typeof x === 'string' && x.length > 0)).toBe(true)
  expect(r[8]).toBeNull()
})

test('the migration: guarded on the live save body, refuses what the reader refuses, rolled-back test, and no catalogue value (Rule 0)', () => {
  expect(MIG).toContain("if md5(d) <> '5be67fbce70b854b1248f2b971fffc7c' then raise exception")
  expect(MIG).toContain("s2063 Engine-AERBandLadderBoardColumns")
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema)\b|\bdelete\s+from\b|cron\.schedule/i)
  expect(MIG).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|\b(CBSE|SBSE|NEB|ISC|ATAR|India|Nepal|Flinders|UWA|Deakin|Monash)\b/)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2063")
  const fn = MAP.slice(MAP.indexOf('function boardColumnsRead('), MAP.indexOf('\n}\n', MAP.indexOf('function boardColumnsRead(')))
  expect(fn.length).toBeGreaterThan(500)
  expect(fn).not.toMatch(/\b(CBSE|SBSE|NEB|ISC|ATAR|India|Nepal|Flinders|UWA|Deakin|Monash)\b/)
  expect(MAP).toContain('function boardColumnsRead(')
  expect(MAP).toContain('study_level: m.study_level?.trim() || "Bachelor"')
})
