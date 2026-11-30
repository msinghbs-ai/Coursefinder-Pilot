// Guards: CF-247 s1440, PC-20261130-1235-ALL-LANES (S2-AER band s1440-s1449: matrix source identity, country, qualification, scale, level, edition and sibling rejection) and AER v1 correctness: entryMatrixParsed drops a no-level row whose quote merges two requirement cells of one qualification (CIT Country_Equivalents run 2331fd3d), leaves out a value printed as a count of passes or grades (count_not_score), keeps the single-level rows, keeps distinct regular and advanced course values apart (Newcastle 095149D IB 28 / 0100474 IB 39) and keeps the existing country, scale, value, quote and edition guards
// s1440: supabase/functions/coverage-sweep/entry.ts entryMatrixParsed. The page lines are the cells the model was given; every quote is checked against them.
import { test, expect } from '@playwright/test'
import { entryMatrixParsed } from '../../supabase/functions/coverage-sweep/entry.ts'

const QUALS = [{ code: 'IB_DP', aliases: ['International Baccalaureate Diploma', 'IB Diploma', 'International Baccalaureate', 'IB'] }]
const row = (o) => ({ country_code: '', country_name: '', study_level: null, qualification_name: '', min_grade: null, min_value: null, grade_scale: 'none', benchmark_band: null, course_name: null, conditions: {}, confidence: 1, quote: '', ...o })

// CIT Country_Equivalents (stored evidence 757822be, sha-256 865ae347...): one IB line with a Year 10 cell and a Year 12 cell, as the reader's rebuilt line
const CIT = [
  'International Baccalaureate | International Baccalaureate Diploma with a minimum score of Satisfactory for three subjects | International Baccalaureate Diploma with a minimum score of 22',
].join('\n')
const IB = 'International Baccalaureate'
const Y10 = 'International Baccalaureate Diploma with a minimum score of Satisfactory for three subjects'
const Y12 = 'International Baccalaureate Diploma with a minimum score of 22'

test('CIT: the merged no-level IB row (both cells, value 22) is dropped as cells_merged; the Year 10 and Year 12 rows are kept with their own level', () => {
  const a = { edition: '2026', rows: [
    row({ country_code: 'IB', country_name: IB, study_level: 'ACT YEAR 10 EQUIVALENT', qualification_name: 'International Baccalaureate Diploma', min_grade: 'minimum score of Satisfactory for three subjects', quote: `${IB} | ${Y10}` }),
    row({ country_code: 'IB', country_name: IB, study_level: 'ACT YEAR 12 EQUIVALENT', qualification_name: 'International Baccalaureate Diploma', min_grade: 'minimum score of 22', min_value: 22, grade_scale: 'points', quote: `${IB} | ${Y12}` }),
    row({ country_code: 'IB', country_name: IB, study_level: null, qualification_name: 'International Baccalaureate Diploma', min_grade: 'minimum score of 22', min_value: 22, grade_scale: 'points', quote: `${IB} | ${Y10} | ${Y12}` }),
  ] }
  const r = entryMatrixParsed(a, CIT, [], { qualifications: QUALS, quoteParts: { window: 400 } })  // the run proved its quotes by parts, as reading.entry_quote_parts_on
  expect(r.qualification_rows.map((q) => [q.study_level, q.min_value])).toEqual([['ACT YEAR 10 EQUIVALENT', null], ['ACT YEAR 12 EQUIVALENT', 22]])
  expect(r.dropped.map((d) => d.reason)).toEqual(['cells_merged'])
  expect(r.edition).toBe('2026')
})

test('a label variant beside one requirement cell is not a merge: "IB Diploma (IBDP) | IB Diploma with 24 points" with no level is kept', () => {
  const page = 'IB Diploma (IBDP) | IB Diploma with 24 points'
  const a = { rows: [row({ country_code: 'IB', country_name: 'IB', qualification_name: 'IB Diploma', min_grade: '24 points', min_value: 24, grade_scale: 'points', quote: 'IB Diploma (IBDP) | IB Diploma with 24 points' })] }
  const r = entryMatrixParsed(a, page, [], { qualifications: QUALS })
  expect(r.dropped).toEqual([])
  expect(r.qualification_rows.map((q) => q.min_value)).toEqual([24])
})

test('regular and advanced stay distinct: Newcastle 095149D IB 28 and 0100474 IB 39 are each kept; the advanced value on the regular line is rejected (no sibling borrowing)', () => {
  const page = [
    'Bachelor of Psychological Science | CRICOS 095149D | International Baccalaureate Diploma 28',
    'Bachelor of Psychological Science (Advanced) | CRICOS 0100474 | International Baccalaureate Diploma 39',
  ].join('\n')
  const reg = 'Bachelor of Psychological Science | CRICOS 095149D | International Baccalaureate Diploma 28'
  const adv = 'Bachelor of Psychological Science (Advanced) | CRICOS 0100474 | International Baccalaureate Diploma 39'
  const a = { rows: [
    row({ country_code: 'IB', qualification_name: 'International Baccalaureate Diploma', course_name: 'Bachelor of Psychological Science', study_level: 'Bachelor', min_value: 28, grade_scale: 'points', quote: reg }),
    row({ country_code: 'IB', qualification_name: 'International Baccalaureate Diploma', course_name: 'Bachelor of Psychological Science (Advanced)', study_level: 'Bachelor', min_value: 39, grade_scale: 'points', quote: adv }),
    row({ country_code: 'IB', qualification_name: 'International Baccalaureate Diploma', course_name: 'Bachelor of Psychological Science (Advanced)', study_level: 'Bachelor', min_value: 39, grade_scale: 'points', quote: reg }),
  ] }
  const r = entryMatrixParsed(a, page, [], { qualifications: QUALS })
  expect(r.qualification_rows.map((q) => [q.course_name, q.min_value])).toEqual([['Bachelor of Psychological Science', 28], ['Bachelor of Psychological Science (Advanced)', 39]])
  expect(r.dropped.map((d) => [d.reason, d.value])).toEqual([['value_not_in_quote', 39]])
})

test('existing guards still hold: unknown country, value with no scale, quote not on the page (another source), and a country row with its value', () => {
  const page = 'India | CBSE Year 12 with an average of 65%\nRuritania | National Leaving 12'
  const a = { rows: [
    row({ country_code: 'IN', country_name: 'India', study_level: 'Bachelor', qualification_name: 'CBSE Year 12', min_value: 65, grade_scale: 'percentage', quote: 'India | CBSE Year 12 with an average of 65%' }),
    row({ country_code: 'ZZ1', country_name: 'Ruritania', study_level: 'Bachelor', qualification_name: 'National Leaving', quote: 'Ruritania | National Leaving 12' }),
    row({ country_code: 'IN', country_name: 'India', study_level: 'Bachelor', qualification_name: 'CBSE Year 12', min_value: 65, grade_scale: 'none', quote: 'India | CBSE Year 12 with an average of 65%' }),
    row({ country_code: 'IN', country_name: 'India', study_level: 'Bachelor', qualification_name: 'CBSE Year 12', min_value: 70, grade_scale: 'percentage', quote: 'India | CBSE Year 12 with an average of 70%' }),
  ] }
  const r = entryMatrixParsed(a, page, [], { qualifications: QUALS })
  expect(r.rows.map((x) => [x.country_code, x.min_value, x.grade_scale])).toEqual([['IN', 65, 'percentage']])
  expect(r.dropped.map((d) => d.reason)).toEqual(['unknown_country', 'value_without_scale', 'quote_not_on_page'])
})

test('a count is not a score: CIT "GCE A-Levels (3 passes)" and "High School Certificate (4 C Grades)" keep their minimum but lose the value; "average of 60%" keeps 60', () => {
  const page = 'Sri Lanka | GCE A-Levels (3 passes)\nPapua New Guinea | High School Certificate (4 C Grades)\nNepal | Higher Secondary Education Board Certificate (Year 12) with an average grade of 60% in the final 2 year'
  const a = { rows: [
    row({ country_code: 'LK', country_name: 'Sri Lanka', study_level: 'ACT YEAR 12 EQUIVALENT', qualification_name: 'GCE A-Levels (3 passes)', min_grade: '3 passes', min_value: 3, grade_scale: 'points', quote: 'Sri Lanka | GCE A-Levels (3 passes)' }),
    row({ country_code: 'PG', country_name: 'Papua New Guinea', study_level: 'ACT YEAR 12 EQUIVALENT', qualification_name: 'High School Certificate (4 C Grades)', min_grade: '4 C Grades', min_value: 4, grade_scale: 'letter', quote: 'Papua New Guinea | High School Certificate (4 C Grades)' }),
    row({ country_code: 'NP', country_name: 'Nepal', study_level: 'ACT YEAR 12 EQUIVALENT', qualification_name: 'Higher Secondary Education Board Certificate (Year 12)', min_grade: 'average grade of 60% in the final 2 year', min_value: 60, grade_scale: 'percentage', quote: 'Nepal | Higher Secondary Education Board Certificate (Year 12) with an average grade of 60% in the final 2 year' }),
  ] }
  const r = entryMatrixParsed(a, page, [], { qualifications: QUALS })
  expect(r.dropped).toEqual([])
  expect(r.rows.map((x) => [x.country_code, x.min_value, x.min_grade, x.conditions.value_removed?.reason ?? null])).toEqual([
    ['LK', null, '3 passes', 'count_not_score'], ['PG', null, '4 C Grades', 'count_not_score'], ['NP', 60, 'average grade of 60% in the final 2 year', null]])
})
