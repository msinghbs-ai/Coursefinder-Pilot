// Guards: CF-247 s2242 Reader-DateFormatQuotedLiteral (COORD-S1 release 421 §2, approved by name under item 2): the container's configDate reads a double-quoted run of a configured date format as one literal with the quotes dropped, as Postgres to_char does, and compares literal text case-insensitively; every active format gives the database's own date (security.config_date_v1), and no word, phrase or date is in code (RULE 0 §5).
// The texts are the database's own renderings (to_char) of every active intakes.date_formats entry, with config_date_v1's answer, read 29 Dec 2026
// (tests/fixtures/s2242/db-date-texts.json). Before s2242 the container read none of the quoted formats (rules 538 and 780) and every other format the same.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'

const SRC = 'cloudflare/reader-burst/container/ops/op-term-date-join.ts'
async function load() {
  const out = path.join(os.tmpdir(), `s2242-${process.pid}.mjs`)
  execFileSync('node_modules/.bin/esbuild', [SRC, '--bundle', '--format=esm', '--platform=node', `--outfile=${out}`, '--log-level=error'])
  return import(out)
}
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']
const keys = { 'all.month_names': MONTHS, 'all.month_abbreviations': MONTHS.map((m) => m.slice(0, 3)), 'all.day_ordinal_suffixes': ['1=st', '2=nd', '3=rd', '21=st', '22=nd', '23=rd', '31=st', '*=th'] }
const T = JSON.parse(fs.readFileSync('tests/fixtures/s2242/db-date-texts.json', 'utf8')).texts

test('every active format: the container gives the database\'s own date for the database\'s own text', async () => {
  const o = await load(); const N = o.names(keys)
  const wrong = T.filter((r) => o.configDate(r.txt, [r.fmt], N) !== r.db)
  expect(T.length).toBeGreaterThan(80)
  expect(new Set(T.map((r) => r.fmt)).size).toBe(16)
  expect(wrong).toEqual([])
})

test('quoted runs are literals with the quotes dropped; literal text matches whatever its case; an escaped quote is a quote', async () => {
  const o = await load(); const N = o.names(keys)
  expect(o.configDate('2027 Semester One – 1 March', ['YYYY "Semester One –" FMDD FMMonth'], N)).toBe('2027-03-01')
  expect(o.configDate('2027 semester two – 19 july', ['YYYY "Semester Two –" FMDD FMMonth'], N)).toBe('2027-07-19')
  expect(o.toChar(2027, 7, 19, 'YYYY "Semester Two –" FMDD FMMonth', N)).toBe('2027 Semester Two – 19 July')
  expect(o.toChar(2027, 3, 1, 'YYYY "say \\"MM\\"" FMDD', N)).toBe('2027 say "MM" 1')
  // inside quotes a pattern letter is text, never a field
  expect(o.toChar(2027, 3, 1, '"DD MM" FMDD FMMonth YYYY', N)).toBe('DD MM 1 March 2027')
  // an unquoted format reads as before
  expect(o.configDate('1 March 2027', ['FMDD FMMonth YYYY'], N)).toBe('2027-03-01')
  expect(o.configDate('2027 Semester Three – 1 March', ['YYYY "Semester One –" FMDD FMMonth'], N)).toBeNull()
})

test('source: the quote rule sits in the shared tokenizer; no word, phrase or date in the code', () => {
  const s = fs.readFileSync(SRC, 'utf8')
  expect(s).toContain("if (fmt[i] === '\"') {")
  expect(s).toContain('x.s.toLowerCase().replace(')
  expect(s).not.toMatch(/Semester|Trimester|Year 1/)
})
