// Guards: CF-247 s1401 (PC-20261129-GDAM-FULL-FIELD-EXPANSION priority 1, English test component minima): one minimum printed for a list of skills ("Minimum 6.0 in Reading and Writing", "7.0 in Listening, Reading and Speaking") applies to every skill the list names, and a number that starts the next skill's own minimum ("Speaking Minimum 6.5 in Writing") is never given to the skill before it; extractor elr-det-v1.0 and every other reading unchanged
import { test, expect } from '@playwright/test'
import { elrRead } from '../../supabase/functions/coverage-sweep/elr-det-reader.ts'

const one = (text, key = 'ielts') => elrRead(text).find((r) => r.key === key)?.value

test('a list of skills shares the minimum printed for it (live UOW quotes read one skill before s1401)', () => {
  // pipeline.elr_det_readings 61/277 read {"reading": 6} only
  expect(one('English language requirements (for international students) Overall IELTS Academic score of 6.5 Minimum 6.0 in Reading and Writing Or an approved equivalent qualification'))
    .toEqual({ overall: 6.5, components: { reading: 6, writing: 6 } })
  // pipeline.elr_det_readings 70/286 read speaking 6.5 and no reading before s1401
  expect(one('IELTS requirements Overall IELTS Academic score of 7.0 Minimum 7.0 in Listening, Reading and Speaking Minimum 6.5 in Writing Requirements must comply with the Nursing and Midwifery Board of Australia (NMBA) English Language Skills Registration Standard.'))
    .toEqual({ overall: 7, components: { listening: 7, reading: 7, speaking: 7, writing: 6.5 } })
  expect(one('IELTS Academic 7.0 overall with a minimum of 7.0 in listening, reading and speaking and 6.5 in writing'))
    .toEqual({ overall: 7, components: { listening: 7, reading: 7, speaking: 7, writing: 6.5 } })
  expect(one('IELTS Academic 6.5 overall, Listening and Speaking minimum 6.0, Reading and Writing minimum 6.5'))
    .toEqual({ overall: 6.5, components: { listening: 6, speaking: 6, reading: 6.5, writing: 6.5 } })
})

test('a number that begins the next skill\'s minimum is not the previous skill\'s', () => {
  expect(one('IELTS 6.5 overall with Writing 6.0 and Speaking Minimum 6.5 in Listening'))
    .toEqual({ overall: 6.5, components: { writing: 6, listening: 6.5 } })
})

test('unchanged: band floors, per-skill lists, TOEFL section lists and a component above the overall', () => {
  expect(one('IELTS 6.5 overall (no band less than 6.0)')).toEqual({ overall: 6.5, components: { reading: 6, writing: 6, speaking: 6, listening: 6 } })
  expect(one('PTE Academic 58 overall with no communicative skill score below 50', 'pte')).toEqual({ overall: 58, components: { reading: 50, writing: 50, speaking: 50, listening: 50 } })
  expect(one('TOEFL iBT 79 overall with minimum Reading 13, Listening 12, Speaking 18 and Writing 21', 'toefl_ibt'))
    .toEqual({ overall: 79, components: { reading: 13, writing: 21, speaking: 18, listening: 12 } })
  expect(one('a TOEFL score of 94 (with no band less than 24 for listening, reading and speaking and 27 for writing)', 'toefl_ibt'))
    .toEqual({ overall: 94, components: { reading: 24, writing: 27, speaking: 24, listening: 24 } })
  // a list minimum above the overall is dropped, as a single skill's is
  expect(one('IELTS 6.0 overall, minimum 6.5 in Reading and Writing')).toEqual({ overall: 6 })
})

test('audience: a general table and an international students table on one page give two readings that disagree, so neither is promoted on its own (CDU HHSOT3 shape, synthetic)', () => {
  const page = ['English language requirements', 'PTE Academic: 50 overall', 'TOEFL iBT: 60 overall', 'INTERNATIONAL STUDENTS', 'English language requirements for this course',
    'PTE Academic: 65 overall, with no communicative skill below 58', 'TOEFL iBT: 94 overall, with a minimum of 22 in writing'].join('\n')
  const pte = elrRead(page).filter((r) => r.key === 'pte').map((r) => r.value.overall)
  expect(pte).toEqual([50, 65])
})
