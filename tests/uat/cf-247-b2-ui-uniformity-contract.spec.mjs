// Guards: CF-247 b2 ui uniformity: one token set: colour literals live only in tokens.css, loaded first
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { fmtDate, fmtDateTime, fmtNumber, fmtMoney, fmtPercent, fmtShare } from '../../src/lib/format.js'

// B2 UI uniformity release (v2.15.106) with refinement R12.
const read = p => fs.readFileSync(p, 'utf8')

test('one token set: colour literals live only in tokens.css, loaded first', () => {
  const out = execFileSync('node', ['scripts/verify-ui-tokens.mjs'], { encoding: 'utf8' })
  expect(out).toContain('ui-tokens: PASS')
  const html = read('index.html')
  expect(html.indexOf('/src/tokens.css')).toBeGreaterThan(0)
  expect(html.indexOf('/src/tokens.css')).toBeLessThan(html.indexOf('/src/ui-kit.css'))
  const tokens = read('src/tokens.css')
  for (const t of ['--cf-fs-md:', '--cf-radius-md:', '--cf-shadow-card:', '--cf-space-4:', '--m-bg:', '--dq-ink:', '--ops-bg:', '--cf-insight-ink:']) expect(tokens).toContain(t)
  for (const f of ['src/mature.css', 'src/pipeline-ops.css']) expect(read(f)).not.toMatch(/:root\{--(m|dq|ops)-/) // UI-CoverageCompletenessSimplification: data-quality.css retired with Readiness by area
})

test('en-AU formats from one shared module', () => {
  expect(fmtDate('2026-09-29')).toBe('29 Sep 2026')
  // v2.15.131: times are Melbourne time for every viewer (AEST +10 here, AEDT +11 from 4 Oct).
  expect(fmtDateTime('2026-09-29T04:37:00Z')).toBe('29 Sep 2026, 2:37 pm')
  expect(fmtDateTime('2026-10-05T04:37:00Z')).toBe('5 Oct 2026, 3:37 pm')
  expect(fmtDate('2026-09-30T15:00:00Z')).toBe('1 Oct 2026')
  expect(fmtDateTime(null)).toBe('—')
  expect(fmtNumber(25978)).toBe('25,978')
  expect(fmtMoney(31680, 'AUD')).toBe('A$31,680')
  expect(fmtMoney(0.345126, 'USD', { decimals: 4 })).toBe('US$0.3451')
  expect(fmtPercent(49.2)).toBe('49.2%')
  expect(fmtPercent(100)).toBe('100.0%')
  expect(fmtShare(404, 25978)).toBe('1.6%')
  const offenders = fs.readdirSync('src').filter(f => /\.(jsx?|mjs)$/.test(f)).filter(f => /toLocale(Date|Time)?String\(|Intl\.(Number|DateTime)Format/.test(read('src/' + f)))
  expect(offenders).toEqual([])
})

test('one component kit and "Layer N" wording', () => {
  const kit = read('src/ui-kit.jsx')
  for (const c of ['export function StatusChip', 'export function Badge', 'export function LayerBadge', 'export function Button', 'export function Metric', 'export function Empty', 'export function FilterChip', 'export function Loading', 'export function SectionTitle', 'export function statusTone']) expect(kit).toContain(c)
  for (const f of ['src/pipeline-ops-entry.jsx', 'src/platform-maturity-entry.jsx', 'src/EvidenceWorkspace.jsx', 'src/m2-3-intelligence-entry.jsx', 'src/mature-main.jsx']) expect(read(f)).toMatch(/from'\.\/ui-kit'/)
  expect(read('src/ui-v1/ScheduledRuntimeHealthView.jsx')).toMatch(/from'\.\/kit\.jsx'/) // s1072: the v1.1 kit has the same pieces for the ui-v1 screens
  for (const f of ['src/CourseDetailPolish.jsx', 'src/ui-v1/ScheduledRuntimeHealthView.jsx', 'src/Layer4Intervention.jsx']) { // CourseCoverageView retired (UI-CoverageCompletenessSimplification)
    expect(read(f)).not.toMatch(/>L[1-4]\b|'L[1-4] |Awaiting L[1-4]|\(L[1-4]\)/)
  }
})

