// Guards: CF-247 s2064 corrections under v7.4.3 engine plan names #1 Engine-EnglishPolicyQualification (PC ACCEPT-0029: malformed selector keys fail
// closed) and #2 Engine-AERBoardColumnTables (PC #3847: an ambiguous picked table is a named drop the completeness gate does not accept; valid siblings
// keep their rows; an unmapped non-target table is not dropped). Rule 0: no catalogue value. Synthetic tables only.
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217185900_cf247_s2064_corrections_english_selector_board_tables.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2064_corrections.sql', 'utf8')
const run = (name, body) => {
  const dir = fs.mkdtempSync(`/tmp/${name}-`)
  fs.writeFileSync(`${dir}/t.ts`, `import { aerTableMapRead, aerTableMapCompleteness } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
const refs = [{ a2: "AA", a3: "AAA", name: "Alphaland", official: null }];
${body}`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}
const read = (html, cols, band = 'Rank') => `const x = aerTableMapRead(${JSON.stringify(html)}, "https://example.test/p", { shape: "band_ladder", band_header: ${JSON.stringify(band)},
  table: { header_contains: [${JSON.stringify(band)}], all: true }, value_columns: ${JSON.stringify(cols)} } as any, refs as any, []);
console.log(JSON.stringify({ rows: x.answer.rows.map((r: any) => [r.qualification_name, r.benchmark_band, r.min_grade]), dropped: x.dropped, done: aerTableMapCompleteness(x) }))`
const A = [{ header_contains: 'Board A', country: 'AA', value_scale: 'percentage' }]

test("PC #3847 control: a column found in the first table no longer masks an ambiguous second table", () => {
  const r = run('s2064-pc', read(`<table><tr><th>Rank</th><th>Board A</th></tr><tr><td>60</td><td>70</td></tr></table>
<table><tr><th>Rank</th><th>Board A points</th><th>Board A average</th></tr><tr><td>70</td><td>80</td><td>85</td></tr></table>`, A))
  expect(r.rows).toEqual([['Board A', '60', '70']])
  expect(r.dropped).toEqual([{ reason: 'ambiguous_table', country: 'AA', quote: 'table 1: a mapped value column matches more than one column' }])
  expect(r.done.status).toBe('incomplete')
})

test('a rank column printed twice is an ambiguous table, never a first match', () => {
  const r = run('s2064-rank', read(`<table><tr><th>Rank</th><th>Board A</th></tr><tr><td>60</td><td>70</td></tr></table>
<table><tr><th>Rank</th><th>Rank 2</th><th>Board A</th></tr><tr><td>70</td><td>71</td><td>80</td></tr></table>`, A))
  expect(r.dropped.map((d) => d.reason)).toEqual(['ambiguous_table'])
  expect(r.dropped[0].quote).toBe('table 1: the rank column is not one column')
  expect(r.done.status).toBe('incomplete')
})

test('valid sibling tables keep their rows and an unmapped non-target table is not dropped', () => {
  const r = run('s2064-sib', read(`<table><tr><th>Board A points</th><th>Rank Equivalent</th></tr><tr><td>70</td><td>60</td></tr></table>
<table><tr><th>Board B Average</th><th>Rank Equivalent</th></tr><tr><td>60</td><td>70</td></tr></table>
<table><tr><th>Subject</th><th>Rank Equivalent note</th></tr><tr><td>English</td><td>-</td></tr></table>`,
    [{ header_contains: 'Board A points', country: 'AA', value_scale: 'points' }, { header_contains: 'Board B Average', country: 'AA', value_scale: 'percentage' }], 'Rank Equivalent'))
  expect(r.rows).toEqual([['Board A points', '60', '70'], ['Board B Average', '70', '60']])
  expect(r.dropped).toEqual([])
  expect(r.done.status).toBe('complete')
})

test('the English selector fails closed on malformed known keys; guarded, rolled-back test, no catalogue value (Rule 0)', () => {
  expect(MIG).toContain("<> '539ccdafe6d703b0779261b19a40ff0b' then")
  expect(MIG).toContain('when k.malformed then null')
  expect(MIG).toContain('when p_title is null then null')
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema)\b|\bdelete\s+from\b|cron\.schedule|https?:\/\//i)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2064")
  expect(DBT).toContain("'(2) exclude_titles object'")
})
