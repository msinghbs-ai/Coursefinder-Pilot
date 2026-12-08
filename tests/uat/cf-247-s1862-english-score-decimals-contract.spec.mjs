// Guards: CF-247 s1862 (Platform Admin 9 Dec 2026 05:31, "A: show bands as 6.0"; main-green fix for s1409 after s1855): an English score is printed with the decimals its test's score scale names (ref.english_tests.score_scale.decimals, passed by portal.course_english_json_v1 as score_decimals); no test name or university value is written in the Portal or the migration (Rule 0, multi-country).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { englishLine, scoreText } from '../../portal/src/lib/courseDetailFormat.js'

const MIG = 'supabase/migrations/20261214000100_cf247_s1862_english_score_decimals.sql'
const strip = f => fs.readFileSync(f, 'utf8').replace(/^\s*\/\/.*$/gm, '')

test('scores follow the decimals of their test, and keep the stored number when the test names none', () => {
  expect(scoreText(6, 1)).toBe('6.0')
  expect(scoreText(6.5, 1)).toBe('6.5')
  expect(scoreText(58, null)).toBe('58')
  expect(scoreText(176, undefined)).toBe('176')
  const l = englishLine({ test_name: 'Band test', score_decimals: 1, overall_score: 6.5, component_scores: { reading: 6, writing: 6 } })
  expect(l.overall).toBe('6.5 overall')
  expect(l.parts).toBe('Reading 6.0 · Writing 6.0')
  const p = englishLine({ test_name: 'Points test', overall_score: 58, component_scores: { reading: 50 } })
  expect(p.overall).toBe('58 overall')
  expect(p.parts).toBe('Reading 50')
})

test('the Portal names no test when it formats a score', () => {
  const f = strip('portal/src/lib/courseDetailFormat.js')
  const fn = f.slice(f.indexOf('export const scoreText'), f.indexOf('export const sourceText'))
  expect(fn).not.toMatch(/IELTS|PTE|TOEFL|OET|Cambridge|Duolingo/i)
})

test('the migration passes score_decimals from the test configuration, md5-guarded, with no catalogue value', () => {
  const m = fs.readFileSync(MIG, 'utf8')
  expect(m).toMatch(/^-- Replaces: /m); expect(m).toMatch(/^-- Retires: nothing/m)
  expect(m).toContain("'3ada24c4b120ab6d3243d84e9d8480ae'")
  expect(m).toContain("'score_decimals', nullif(t.score_scale->>'decimals', '')::int")
  expect(m).not.toMatch(/\b(drop|delete from|truncate|update)\b/i)
  expect(m).not.toMatch(/'IELTS'|[0-9]{6}[0-9A-Z]\b|\.edu\.au/)
})
