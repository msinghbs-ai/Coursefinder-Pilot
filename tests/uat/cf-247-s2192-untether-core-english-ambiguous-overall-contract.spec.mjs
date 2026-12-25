// Guards: CF-247 s2192 (COORD-S1 release 227 §2, Untether-Core; S1-UniAdmit 06:01 P0): one English statement that prints two or more different overall scores for its test (one column per audience or level) is held AMBIGUOUS_OVERALL and records no proof, in the block reader and on the reader's own quote; a statement with one overall score and band scores is still read; the same score printed twice is one score; no university, page, phrase or score in code; Rule 0 §2, §4, §5 and §7.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { readIelts } from '../../supabase/functions/coverage-sweep/ondemand.ts'
import { ieltsNamedBlock, englishChecks, overallScores } from '../../supabase/functions/coverage-sweep/d74-proof.ts'

const SRC = fs.readFileSync('supabase/functions/coverage-sweep/d74-proof.ts', 'utf8')

// invented settings in the shape the snapshot carries (no university's rule values)
const SNAP = {
  ielts_block: { groups: [], conn: null, skip_rx: '(One Skill|test centre|preparation)', end_rx: '\\m(TOEFL|PTE|Pearson|Cambridge|Duolingo|OET|CAE)\\M' },
  english: { year_sources: ['not_required'], sources: ['course_page'], band_detail: 'per_band', quote_len: [8, 400], overall_range: [4, 9], tests_rx: '\\m(IELTS)\\M',
    overall_rx: '(overall[[:space:]]+(minimum[[:space:]]*:?[[:space:]]*)?(score[[:space:]]+)?(of[[:space:]]+)?{n}(?![.0-9])|(^|[^.0-9]){n}[[:space:]]+overall\\M)',
    minimum_rx: '(no[[:space:]]+band([[:space:]]+score)?[[:space:]]*(below|less[[:space:]]+than)[[:space:]]*:?[[:space:]]*{n}(?![.0-9]))' },
}
const check = (text) => englishChecks({ ielts: readIelts(text), international_view: true }, text, 'https://example.test/course', 2027, SNAP)
const proved = (e) => !!e && !e.why && e.source !== 'incomplete' && e.checks.overall_proved && e.checks.minimum_proved && e.checks.band_range && !e.checks.block_incomplete

// an invented general table printed as one line: two audiences, one column each
const TWO_COL = 'English tests - approved tests and minimum scores\nPathway requirement Postgraduate requirement\n'
  + 'International English Language Testing System (IELTS) Academic test Overall minimum: 6.0 No band below: 6.0 Overall minimum: 6.5 No band below 6.0\n'
  + 'Pearson Test of English (PTE) Academic Overall minimum: 50 No score below: 50 Overall minimum: 58 No score below: 50\n'

test('a two-column IELTS statement (6.0 and 6.5 overall) is held AMBIGUOUS_OVERALL, and no proof is recorded', () => {
  const b = ieltsNamedBlock(TWO_COL, SNAP)
  expect(b.complete).toBe(false)
  expect(b.reason).toBe('AMBIGUOUS_OVERALL')
  expect(b.scores.sort()).toEqual([6, 6.5])
  const e = check(TWO_COL)
  expect(e.source).toBe('incomplete')
  expect(e.checks.block_incomplete).toBe(true)
  expect(e.checks.ambiguous_overall).toBe(true)
  expect(e.overall).toBe(null)
  expect(proved(e)).toBe(false)
})

test('fail closed: a held statement is not replaced by a later IELTS statement on the same page', () => {
  const page = TWO_COL + 'Entry requirements for this course\nIELTS Academic: overall score of 7.0 with no band less than 6.5.\n'
  const b = ieltsNamedBlock(page, SNAP)
  expect(b.reason).toBe('AMBIGUOUS_OVERALL')
  expect(proved(check(page))).toBe(false)
})

test('the reader\'s own quote holding two different overall scores is not proved from its single value', () => {
  const page = 'IELTS overall 6.5 (overall 6.0 for the pathway)\n'
  const ie = readIelts(page)
  expect(ie && overallScores(ie.quote).length).toBe(2)
  const e = englishChecks({ ielts: { ...ie, lowest_band: 6 }, international_view: true }, page, 'https://example.test/course', 2027, SNAP)
  expect(e.checks.ambiguous_overall).toBe(true)
  expect(proved(e)).toBe(false)
})

test('a statement with one overall score and band scores is still read', () => {
  const one = 'IELTS Academic overall score of 6.5 with no band less than 6.0.\n'
  const e = check(one)
  expect(e.checks.ambiguous_overall).toBe(false)
  expect(e.overall).toBe(6.5)
  expect(e.minimum_band).toBe(6)
  expect(proved(e)).toBe(true)
  const bands = 'IELTS Academic overall score of 7.0 (Listening 7.0, Reading 7.0, Writing 6.5, Speaking 7.0)\n'
  const b = ieltsNamedBlock(bands, SNAP)
  expect(b.complete).toBe(true)
  expect(b.overall).toBe(7)
  expect(b.lowest).toBe(6.5)
})

test('the same overall score printed twice ("7.0" and "7") is one score, not a hold', () => {
  expect(overallScores('Overall minimum: 7.0 you achieve a minimum overall score of 7 in each sitting')).toEqual([7])
  expect(overallScores('IELTS Listening 6.0 Overall 6.5')).toEqual([6.5])  // a score after "overall" is taken before one printed ahead of it
})

test('structure only: no university, page, phrase or score typed into the hold', () => {
  const hold = SRC.slice(SRC.indexOf('// s2192 (COORD-S1 release 227'), SRC.indexOf('export function ieltsNamedBlock'))
  expect(hold).not.toMatch(/https?:|university of|\b[0-9]{6}[A-Z]\b|\$[0-9]/i)
  expect(SRC).toContain('reason: "AMBIGUOUS_OVERALL"')
})
