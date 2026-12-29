// Guards: CF-247 s2061 Engine-FeeScheduleSplitBlock (Platform Admin approval by name, COORD-S1 release 37, admin #3762): a fee list whose year and international audience are printed once for the document is read block by block (opened by a printed CRICOS code, closed by the next code or a configured end line) with exactly one configured fee line for the schedule's year per block; zero or several fee lines, another year or a course heading before the fee line hold the block; totals and unit rows are never read; every wording is configuration (fees.schedule_block_*); the quote carries the block's code line and its fee line
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const SRC = fs.readFileSync('supabase/functions/fee-schedule-etl/split-block.ts', 'utf8')
const IX = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const MIG = fs.readFileSync('supabase/migrations/20261217185600_cf247_s2061_fee_schedule_split_block.sql', 'utf8')
const m = new Function(transformSync(SRC.replace(/export /g, ''), { loader: 'ts' }).code + '\nreturn { splitBlockRead, splitBlockConfigured }')()
// configuration as COORD would set it (test only)
const rules = { yearPatterns: ['^{year} (Undergraduate|Postgraduate) Tuition Fee Schedule$'], audience: [/^This schedule applies to international [A-Z]+ students\b/i],
  feePatterns: ['\\b{year} annual tuition fee'], headingPatterns: [/^COURSE DETAILS$/i], endPatterns: [], range: [12000, 150000] }
const lines = (f) => fs.readFileSync(`tests/fixtures/fee-split-block/${f}.txt`, 'utf8').split('\n').filter(Boolean)
const asPdfRows = (ls) => ls.map((l) => l.replace(/ (Mode of delivery|Estimated total course fee|\$)/g, ' | $1'))  // the PDF reader joins cells with " | "
const byCode = (r) => Object.fromEntries(r.rows.map((x) => [x.course_cricos, x.amount]))

test('s2061 acceptance: BFA 6 codes at 41,880; MFA 2 codes, 113111J at 55,920 (text and PDF-row forms)', () => {
  for (const form of [(x) => x, asPdfRows]) {
    const b = m.splitBlockRead(form(lines('bfa')), 2027, rules)
    expect(b.context).toContain('international BFA students')
    expect(b.context).toContain('2027 Undergraduate Tuition Fee Schedule')
    expect(byCode(b)).toEqual({ '083696J': 41880, '083698G': 41880, '083699F': 41880, '083697G': 41880, '083700G': 41880, '083701F': 41880 })
    expect(b.held).toEqual([])
    for (const r of b.rows) { expect(r.raw).toContain(r.course_cricos); expect(r.raw.replace(/,/g, '')).toContain('41880') }
    const mf = m.splitBlockRead(form(lines('mfa')), 2027, rules)
    expect(byCode(mf)).toEqual({ '113112H': 55920, '113111J': 55920 })
  }
})

test('s2061: totals are never read; zero, two, other-year fee lines and a heading before the fee line hold the block', () => {
  const L = lines('mfa')
  // a total label configured as the fee line has no {year} directly before its amount: nothing read, every block held
  const tot = m.splitBlockRead(L, 2027, { ...rules, feePatterns: ['{year} estimated total course fee'] })
  expect(tot.rows).toEqual([]); expect(tot.held.map((h) => h.reason)).toEqual(['BLOCK_FEE_LINE_MISSING', 'BLOCK_FEE_LINE_MISSING'])
  const i = L.findIndex((l) => l.includes('CRICOS code 113112H')), f = L.findIndex((l, k) => k > i && /annual tuition fee/.test(l))
  const two = [...L.slice(0, f + 1), '2027 annual tuition fee $57,000', ...L.slice(f + 1)]
  expect(m.splitBlockRead(two, 2027, rules).held).toEqual([{ codes: ['113112H'], reason: 'BLOCK_FEE_LINE_NOT_ONE' }])
  const other = L.map((l, k) => (k === f ? l.replace('2027 annual', '2026 annual') : l))
  expect(m.splitBlockRead(other, 2027, rules).held).toEqual([{ codes: ['113112H'], reason: 'BLOCK_FEE_LINE_OTHER_YEAR' }])
  const head = [...L.slice(0, i + 1), 'COURSE DETAILS', ...L.slice(i + 1)]
  expect(m.splitBlockRead(head, 2027, rules).held).toEqual([{ codes: ['113112H'], reason: 'BLOCK_COURSE_HEADING_BEFORE_FEE' }])
  // the second course is unaffected each time
  expect(byCode(m.splitBlockRead(head, 2027, rules))).toEqual({ '113111J': 55920 })
})

test('s2061: the document year and audience are proved once; another year or no audience refuses the list', () => {
  const L = lines('bfa')
  expect(m.splitBlockRead(L, 2028, rules).reason).toBe('DOCUMENT_YEAR_UNPROVED')
  expect(m.splitBlockRead(L.map((l) => l.replace('international BFA students', 'domestic BFA students')), 2027, rules).reason).toBe('DOCUMENT_AUDIENCE_UNPROVED')
  expect(m.splitBlockRead([...L.slice(0, 3), '2026 Undergraduate Tuition Fee Schedule', ...L.slice(3)], 2027, rules).reason).toBe('DOCUMENT_YEAR_UNPROVED')
  expect(m.splitBlockConfigured({ feePatterns: [] })).toBe(false)
  expect(m.splitBlockRead(L, 2027, { ...rules, feePatterns: ['annual tuition fee'] }).reason).toBe('SPLIT_BLOCK_RULES_NEED_YEAR')
})

test('s2061: wiring, keys and no catalogue values in code', () => {
  expect(IX).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(3[0-9]|[4-9][0-9])";/)  // s2173: v0.9.31 keeps the s2061 split-block read
  for (const s of ['import { splitBlockConfigured, splitBlockRead, type SplitBlockRules } from "./split-block.ts";',
                   'get("schedule_block_fee_patterns")', 'const split = !core && retainedOnly && splitBlockConfigured(readRules.splitBlock)', 'const yearContext = core ? core.mapped.year_context : split ? split.context : retainedOnly',
                   'if (!core && !split && !groupMode && retainedOnly && sc.codes?.length && yearContext)'  /* s2238: a group-row list is scoped by its group rows */, 'table_block: (row as any).block ?? null']) expect(IX).toContain(s)
  for (const k of ['schedule_block_year_patterns', 'schedule_block_fee_patterns', 'schedule_block_heading_patterns', 'schedule_block_end_patterns']) expect(MIG).toContain(`'${k}'`)
  const code = SRC.split('\n').filter((l) => !/^\s*\/\//.test(l)).join('\n')
  expect(code).not.toMatch(/NIDA|Fine Arts|annual tuition|COURSE DETAILS|https?:\/\//i)
  expect(MIG).not.toMatch(/^\s*(drop|delete|truncate)\b|update pipeline\.|reader_rules \(/im)
})
