// Guards: CF-247 s1613 (Platform Admin 4 Dec 2026 19:40 (4)): fee-schedule-etl reads "AUD $x" cells as the amount (Deakin international course guide), the first amount after the course code; trailing columns such as the IELTS score are not amounts
// CF-247 s1613. supabase/functions/fee-schedule-etl/index.ts, md-rows.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { transformSync } from 'esbuild'

const E = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const { markdownRows } = await import(pathToFileURL('supabase/functions/fee-schedule-etl/md-rows.ts').href)

// the ETL's own parser and amount pattern, taken from the source so the test reads what ships
function parser() {
  // PR-B B1: the amount cell form is the reader rule fees.schedule_amount_cell_patterns; this is today's value (COORD sets it as the global row)
  // s2010: the shipped parser with its code-cell helpers, compiled from the source (types removed by esbuild)
  const src = E.slice(E.indexOf('const CODE_CELL'), E.indexOf('// s1602 (Platform Admin 4 Dec 10:51, item 3)')).replace(/export function/g, 'function')
  expect(src).toContain('function parseRows(rows: string[], rules: ReadRules)')
  const rules = { cells: [/^(?:A|AU|AUD)?\s?\$\s?(\d{1,3}(?:,\d{3})+|\d{4,6})(?:\.00)?(?:\s*\/\s*(?:year|yr|annum))?$/i], range: [12000, 150000], exclude: [/english for academic|general english|elicos|english language/i] }
  const parse = new Function(transformSync(src, { loader: 'ts' }).code + '\nreturn parseRows')()
  return (rows) => parse(rows, rules)
}

test('Deakin guide rows: "AUD $46,800" is the amount; the trailing IELTS column is not', () => {
  const md = ['| Course | Code | CRICOS | Years | Campus | Intakes | Annual fee | IELTS |', '|---|---|---|---|---|---|---|---|',
    '| Bachelor of Commerce | M380 | 001838A | 3 | WF2 | T1, T2, T32 | AUD $46,800 | 6/6 |',
    '| Master of Data Science | S777 | 089123K | 2 | B, CLD | T1, T2 | AUD$47,200 | 6.5/6 |'].join('\n')
  const out = parser()(markdownRows(md))
  expect(out.rows.map((r) => [r.course_cricos, r.amount, r.title])).toEqual([['001838A', 46800, 'Bachelor of Commerce'], ['089123K', 47200, 'Master of Data Science']])
})

test('the amounts read before still read the same', () => {
  const out = parser()(['Bachelor of Arts | 012345A | $32,000', 'Master of IT | 054321B | A$41,000', 'Diploma of Music | 007446B | AU$ 29,500'])
  expect(out.rows.map((r) => r.amount)).toEqual([32000, 41000, 29500])
  expect(Number(E.match(/const VERSION = "fee-schedule-etl-v0\.9\.(\d+)"/)?.[1])).toBeGreaterThanOrEqual(10)
})
