// Guards: gold1-fix item 10 (Platform Admin 9 Dec 2026 22:35 AEDT: "this is readers job fix with configuration and if in engine remove or retire it"): the AER entry minimum patterns are reader rules (aer.minimum_patterns, aer.grade_scale_patterns), not a list in reader code; a number is read whole and its printed scale is kept, so a percentage is never a GPA and "out of N" keeps N; with no rule row no minimum is read
// supabase/functions/coverage-sweep/entry-cells.ts (entryCellMinimum, entryMinimumsUse), supabase/functions/coverage-sweep/index.ts, cloudflare/reader-burst/container/server.ts,
// cloudflare/reader-burst/src/index.ts, supabase/migrations/20261214100500_cf247_gold1_aer_minimum_rule_keys.sql. The printed lines are WSU's stored entry PDF
// (flags 17668569 to 17668582); the patterns are the test fixture tests/fixtures/aer-minimum-rules.mjs (the values COORD sets), never reader code.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { AER_MINIMUM_PATTERNS, AER_GRADE_SCALE_PATTERNS } from '../fixtures/aer-minimum-rules.mjs'

const CELLS = fs.readFileSync('supabase/functions/coverage-sweep/entry-cells.ts', 'utf8')
const SWEEP = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const SV = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const WK = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const M = fs.readFileSync('supabase/migrations/20261214100500_cf247_gold1_aer_minimum_rule_keys.sql', 'utf8')

async function cells() {
  const out = path.join(os.tmpdir(), `gold1-cells-${process.pid}.mjs`)
  execFileSync('node_modules/.bin/esbuild', ['supabase/functions/coverage-sweep/entry-cells.ts', '--bundle', '--format=esm', '--platform=node', `--outfile=${out}`, '--log-level=error'])
  return import(out)
}
const pick = (m) => m && { grade: m.grade, value: m.value, scale: m.scale, out_of: m.out_of ?? null }

test('the WSU lines: a percentage stays a percentage, "out of N" keeps N, every number is read whole', async () => {
  const { entryCellMinimum, entryMinimumsUse } = await cells()
  expect(entryMinimumsUse(AER_MINIMUM_PATTERNS, AER_GRADE_SCALE_PATTERNS)).toEqual([])
  const read = (s) => pick(entryCellMinimum(s))
  expect(read('Successful completion of AISCE (CBSE) with an overall GPA of 60% in best 4 core subjects')).toEqual({ grade: 'GPA of 60%', value: 60, scale: 'percentage', out_of: null })
  expect(read('Successful completion of ISCE with an overall GPA of 55% in best 4 subjects')).toEqual({ grade: 'GPA of 55%', value: 55, scale: 'percentage', out_of: null })
  expect(read('Successful completion of Avgangsbetyg Slutbetyg Upper Secondary School Certificate with minimum overall GPA 12 out of 20')).toEqual({ grade: 'GPA 12 out of 20', value: 12, scale: 'gpa', out_of: 20 })
  expect(read('Successful completion of the Pre-University Certificate (Peeshdaneshgahe) with an overall GPA of 14 out of 20')).toEqual({ grade: 'GPA of 14 out of 20', value: 14, scale: 'gpa', out_of: 20 })
  expect(read('with an overall GPA of 6.5 out of 10')).toEqual({ grade: 'GPA of 6.5 out of 10', value: 6.5, scale: 'gpa', out_of: 10 })
  expect(read('with an overall GPA of 6 out of 10')).toEqual({ grade: 'GPA of 6 out of 10', value: 6, scale: 'gpa', out_of: 10 })
})

test('genuine "out of 4" and "out of 5" scales, and the other scales, read as before', async () => {
  const { entryCellMinimum, entryMinimumsUse } = await cells()
  entryMinimumsUse(AER_MINIMUM_PATTERNS, AER_GRADE_SCALE_PATTERNS)
  const read = (s) => pick(entryCellMinimum(s))
  expect(read('Bachelor degree with a GPA of 3.0 out of 4')).toEqual({ grade: 'GPA of 3.0 out of 4', value: 3, scale: 'gpa', out_of: 4 })
  expect(read('Bachelor degree with a GPA of 4.0 out of 5.0')).toEqual({ grade: 'GPA of 4.0 out of 5.0', value: 4, scale: 'gpa', out_of: 5 })
  expect(read('a minimum GPA 2.5/4 overall')).toEqual({ grade: 'GPA 2.5/4', value: 2.5, scale: 'gpa', out_of: 4 })
  expect(read('Overall percentage of 55 per cent')).toMatchObject({ value: 55, scale: 'percentage' })
  expect(read('ATAR of 70')).toMatchObject({ value: 70, scale: 'rank' })
  expect(read('a score of 24 points')).toMatchObject({ value: 24, scale: 'points' })
  expect(read('minimum of a C average')).toMatchObject({ value: null, scale: 'letter' })
  expect(read('a GPA of 4.6 to 5.0')).toMatchObject({ grade: 'GPA of 4.6 to 5.0', value: null })  // a printed range has no single value
})

test('no rule row: no minimum is read; a one-digit pattern never cuts a number; a malformed rule is refused', async () => {
  const { entryCellMinimum, entryMinimumsUse } = await cells()
  entryMinimumsUse(null, null)
  expect(entryCellMinimum('with an overall GPA of 60%')).toBe(null)
  // the old one-digit pattern, given as a rule: "60%" is not "6", "14 out of 20" is not "1"
  entryMinimumsUse([String.raw`gpa=\bGPA\s*(?:of\s*)?(?:at least\s*)?(\d(?:\.\d{1,2})?)`], AER_GRADE_SCALE_PATTERNS)
  expect(entryCellMinimum('with an overall GPA of 60%')).toBe(null)
  expect(entryCellMinimum('with an overall GPA of 14 out of 20')).toBe(null)
  expect(pick(entryCellMinimum('with an overall GPA of 6 out of 10'))).toEqual({ grade: 'GPA of 6 out of 10', value: 6, scale: 'gpa', out_of: 10 })
  expect(entryMinimumsUse(['gpa=(', 'grade=\\d+', 'no equals sign'], ['out_of=('])).toEqual(['gpa=(', 'grade=\\d+', 'no equals sign', 'out_of=('])
  entryMinimumsUse(AER_MINIMUM_PATTERNS, AER_GRADE_SCALE_PATTERNS)
})

test('the reader code holds no minimum pattern; the edge function, the container and the worker pass the rules; the migration registers the keys with no value', () => {
  expect(CELLS).not.toMatch(/const MINIMUMS\s*[:=]/)
  expect(CELLS).not.toMatch(/\/\\bGPA/)
  expect(CELLS).not.toMatch(/\/\\bATAR/)
  expect(CELLS).toContain('Symbol.for("studysearch.aer.minimum_rules")')
  expect(SWEEP).toContain('p_field: "aer", p_key: k')
  expect(SWEEP).toContain('entryMinimumsUse(await rule("minimum_patterns"), await rule("grade_scale_patterns"));')
  // one before each of the container's four synchronous reads (pdf_rows, a mapping, html-table-v1 and, since s2241, the aligned grid)
  expect(SV.match(/entryMinimumsUse\(minRules\[0\], minRules\[1\]\);/g)).toHaveLength(4)
  for (const read of ['entryGridRead(g.tables', 'aerPdfRowsRead(t.text', 'aerTableMapRead(html', 'entryHtmlTableRead(html']) expect(SV.slice(SV.lastIndexOf('entryMinimumsUse(minRules', SV.indexOf(read)), SV.indexOf(read)), read).not.toMatch(/await |return /)
  expect(WK).toContain('minimum_patterns: m.settings?.minimum_patterns || [], grade_scale_patterns: m.settings?.grade_scale_patterns || []')
  expect(M).toContain("('aer', 'minimum_patterns', 'Entry minimum patterns'")
  expect(M).toContain("('aer', 'grade_scale_patterns', 'Entry grade scale after the number'")
  expect(M).not.toMatch(/insert into pipeline\.reader_rules\b/i)
  expect(M).not.toMatch(/reader_rule_set_v1\(/)
  expect(M.match(/coalesce\(security\.reader_rule_v1\(null, ?'aer', ?'minimum_patterns', ?null\), ?'\[\]'::jsonb\)/g)).toHaveLength(2)
  expect(M).toContain("'4fae21fdba8b2042b92f6c32840d0e9d'")
  expect(M).toContain("'505019bac5ec44ca647f17893a0cf613'")
})
