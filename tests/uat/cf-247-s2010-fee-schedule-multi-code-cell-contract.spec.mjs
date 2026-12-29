// Guards: CF-247 s2010 Engine-FeeScheduleMultiCodeCell (Platform Admin approval by name, 18 Dec 2026 08:09): a schedule cell made only of comma-separated course codes is one row per code with that row's own amount and the printed period (never annualised); a code from such a cell printed anywhere else in the schedule, or a cell holding two or more codes beside other text, is held (identity) and never read
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const S = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const load = () => new Function(transformSync(S.slice(S.indexOf('const CODE_CELL'), S.indexOf('const j = (b: unknown')).replace(/export function/g, 'function'), { loader: 'ts' }).code
  + '\nreturn { parseRows, scheduleRules, cellCodes }')()
const rules = { cells: [/^\$\d{1,3}(,\d{3})+$/], range: [1000, 200000], exclude: [] }
const row = 'Undergraduate | All discipline areas | 012345A, 067890B | $13,000 | $9,750'

test('s2010: one row per code of a code-only cell, the row amount, the printed period', () => {
  const m = load()
  expect(m.cellCodes('012345A, 067890B')).toEqual({ codes: ['012345A', '067890B'], multi: true, mixed: false })
  expect(m.cellCodes('012345A')).toEqual({ codes: ['012345A'], multi: false, mixed: false })
  const r = m.scheduleRules(m.parseRows([row, 'Graduate | All discipline areas | 054321C | $13,000 | $9,750'], rules), { fee_period: 'semester' })
  expect(r.rows.map((x) => `${x.course_cricos}:${x.amount}`)).toEqual(['012345A:13000', '067890B:13000', '054321C:13000'])
  expect(r.period).toBe('semester')
  expect(r.rows.some((x) => x.amount === 9750)).toBe(false)  // the pro-rata column is never read
})

test('s2010: held when printed elsewhere or mixed with other text', () => {
  const m = load()
  const r = m.scheduleRules(m.parseRows([row, 'Bachelor | 067890B | $40,000'], rules), {})
  expect(r.rows.map((x) => x.course_cricos)).toEqual(['012345A'])
  expect(r.skipped.held_identity).toEqual([{ codes: ['067890B'], reason: 'MULTI_CODE_PRINTED_ELSEWHERE' }])
  const mixed = m.scheduleRules(m.parseRows(['UG | 012345A, 067890B (excluding law) | $13,000'], rules), {})
  expect(mixed.rows).toEqual([])
  expect(mixed.skipped.held_identity).toEqual([{ codes: ['012345A', '067890B'], reason: 'MULTI_CODE_CELL_WITH_TEXT' }])
  expect(m.cellCodes('012345A; 067890B').codes).toEqual([])  // commas only
})

test('s2010: no catalogue value in the reader', () => {
  const block = S.slice(S.indexOf('const MULTI_CODE_CELL'), S.indexOf('export type ReadRules'))
  expect(block).not.toMatch(/\b\d{6}[0-9A-Z]\b|https?:\/\//)
  expect(S).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(2[2-9]|3[0-9]|4[0-9])";/)
})
