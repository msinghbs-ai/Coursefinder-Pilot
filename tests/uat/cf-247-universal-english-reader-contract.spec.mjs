// Guards: universal English reader, Platform Admin approval 10 Dec 2026 23:08
// CF-247 "Update universal reader" (APPROVED BY NAME, Platform Admin 10 Dec 2026 23:08 AEDT): the English readers read a test score printed BEFORE the
// test name, for every country and university ("6.5 IELTS", "6.5 IELTS overall", "a minimum of 6.0 IELTS (Academic) with no band below 5.5",
// "79 TOEFL iBT", "58 PTE Academic"), and never take a number that belongs to another test, a qualification, a band or a year.
// supabase/functions/coverage-sweep/ondemand.ts (readIelts), elr-det-reader.ts (elrRead), d74-proof.ts (ieltsNamedBlock, englishChecks),
// supabase/migrations/20261214235000_cf247_universal_english_reader.sql (security.ielts_named_block_v2, security.english_test_named_block_v1).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const MIG = 'supabase/migrations/20261214235000_cf247_universal_english_reader.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const ondemand = () => import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
const elr = () => import(pathToFileURL('supabase/functions/coverage-sweep/elr-det-reader.ts').href)
const proof = () => import(pathToFileURL('supabase/functions/coverage-sweep/d74-proof.ts').href)
const all4 = (v) => ({ reading: v, writing: v, speaking: v, listening: v })
const alt = (xs) => '(' + xs.join('|') + ')'  // security.reader_rule_regex_v1(..., 'alternation')

// The global rule values set as configuration after the merge (security.reader_rule_set_v1); here only as the mirror's fixture
const LEAD = ['{n}\\s+', '{n}\\s+(?:overall\\s+)?(?:band\\s+)?(?:score\\s+)?(?:or\\s+(?:above|higher|better|more)\\s+)?(?:in|on)\\s+(?:the\\s+)?']
const OWNER = [
  '\\m(?:IELTS|TOEFL|iBT|PTE|Pearson|Cambridge|CAE|CPE|C1|C2|OET|Duolingo|DET|CELPIP|LanguageCert|TOEIC|ATAR|GPA|WAM|NCEA|GCSE|IB|A-?levels?)\\M(?:[^0-9A-Za-z]|\\m(?:Academic|UKVI|iBT|overall|total|band|score|scores|minimum|of|is|at|least|required|requirement|equivalent|Advanced|Proficiency|English|Test)\\M)*',
  '\\m(?:bands?|sections?|components?|skills?|sub-?scores?|sub-?tests?|listening|reading|writing|speaking|below|under|than|years?|levels?|grades?|units?|semesters?|weeks?|months?|credits?|points?|stages?|modules?|pages?|steps?|terms?)\\M[^0-9A-Za-z]*']
const BLOCK = { groups: ['{n}\\s+in\\s+each\\s+of\\s+the\\s+(?:two|three|four)\\s+components?\\s+of\\s+'], conn: alt(['\\s*,\\s*(?:and\\s+)?', '\\s+and\\s+', '\\s*&\\s*']),
  skip_rx: alt(['Life Skills', 'UKVI General', 'General Training', 'One Skill', 'test', 'centre', 'preparation', 'course']),
  end_rx: '\\m(TOEFL|PTE|Pearson|Cambridge|Duolingo|OET|C1 Advanced|CAE)\\M', lead: alt(LEAD), owner_rx: alt(OWNER) }

test('fields_v1 readIelts: the score before the name, and the score after it as before', async () => {
  const { readIelts } = await ondemand()
  expect(readIelts('6.5 IELTS')).toEqual({ overall: 6.5, lowest_band: null, quote: '6.5 IELTS' })
  expect(readIelts('6.5 IELTS overall with no band less than 6.0')).toMatchObject({ overall: 6.5, lowest_band: 6, quote: '6.5 IELTS overall with no band less than 6.0' })
  expect(readIelts('Applicants need a minimum of 6.0 IELTS (Academic) with no band below 5.5.')).toMatchObject({ overall: 6, lowest_band: 5.5, quote: '6.0 IELTS (Academic) with no band below 5.5.' })
  expect(readIelts('an overall band score of 6.5 in IELTS Academic, with no band below 6.0')).toMatchObject({ overall: 6.5, lowest_band: 6 })
  expect(readIelts('IELTS overall 6.5 (no band below 6.0)')).toMatchObject({ overall: 6.5, lowest_band: 6, quote: 'IELTS overall 6.5 (no band below 6.0)' })
  // refused: another test's number, a qualification, a band, a year, and a score on the line before
  for (const t of ['TOEFL iBT 6.5 IELTS', 'ATAR 7.0 IELTS required', 'GPA 5.5 IELTS', 'Listening 6.0 IELTS', 'From 2026 IELTS is accepted', 'Step 6.5\nIELTS', 'IELTS 6.5 or TOEFL 79'])
    expect(readIelts(t), t).toBeNull()
})

test('elr-det: score before and after the name for IELTS, TOEFL iBT, PTE Academic and Cambridge', async () => {
  const { elrRead } = await elr()
  const one = (t, k) => elrRead(t).find((r) => r.key === k)?.value ?? null
  expect(one('6.5 IELTS', 'ielts')).toEqual({ overall: 6.5 })
  expect(one('6.5 IELTS overall', 'ielts')).toEqual({ overall: 6.5 })
  expect(one('Applicants need a minimum of 6.0 IELTS (Academic) with no band below 5.5.', 'ielts')).toEqual({ overall: 6, components: all4(5.5) })
  expect(one('6.5 IELTS overall, with 6.0 in each band', 'ielts')).toEqual({ overall: 6.5, components: all4(6) })
  expect(one('79 TOEFL iBT', 'toefl_ibt')).toEqual({ overall: 79 })
  expect(one('58 PTE Academic', 'pte')).toEqual({ overall: 58 })
  expect(one('176 Cambridge C1 Advanced', 'cambridge')).toEqual({ overall: 176, level: 'C1' })
  // after the name, unchanged
  expect(one('IELTS Academic overall score of 6.5 with no individual band below 6.0.', 'ielts')).toEqual({ overall: 6.5, components: all4(6) })
  expect(one('TOEFL iBT: minimum total score of 79', 'toefl_ibt')).toEqual({ overall: 79 })
  expect(one('PTE Academic overall 58.5, no communicative skill below 50.', 'pte')).toEqual({ overall: 58.5, components: all4(50) })
  expect(one('Cambridge C1 Advanced: 176 overall', 'cambridge')).toEqual({ overall: 176, level: 'C1' })
  // one line, several tests, each its own number
  expect(elrRead('6.5 IELTS or 79 TOEFL iBT or 58 PTE Academic').map((r) => [r.key, r.value.overall])).toEqual([['ielts', 6.5], ['toefl_ibt', 79], ['pte', 58]])
})

test('elr-det refusals: another test or qualification, a year, an ATAR, IELTS-or-TOEFL mis-pairing, pathway context', async () => {
  const { elrRead, elrCollapsed } = await elr()
  expect(elrRead('TOEFL iBT: 6.5 IELTS').filter((r) => r.key === 'ielts')).toEqual([])          // the number is TOEFL's words, never IELTS
  expect(elrRead('GPA 5.5 IELTS')).toEqual([])                                                    // a qualification's number
  expect(elrRead('ATAR 85 PTE Academic')).toEqual([])                                             // an ATAR is never a PTE score
  expect(elrRead('From 2026 TOEFL iBT scores are accepted')).toEqual([])                          // a year is never a score
  expect(elrRead('Listening 6.0 IELTS')).toEqual([])                                              // a band's number is not the overall
  // "IELTS 6.5 or TOEFL 79": each test keeps its own number, never the other's
  const mp = elrRead('IELTS 6.5 or TOEFL 79')
  expect(mp.map((r) => [r.key, r.value.overall])).toEqual([['ielts', 6.5], ['toefl_ibt', 79]])
  expect(elrRead('IELTS 6.5 TOEFL iBT 79').map((r) => [r.key, r.value.overall])).toEqual([['ielts', 6.5], ['toefl_ibt', 79]])
  // pathway context is flagged, so the gate never promotes it
  expect(elrRead('6.0 IELTS for the English pathway program').find((r) => r.key === 'ielts').flags).toContain('pathway')
  // two programmes' scores before the name on one line are still a flattened line
  expect(elrCollapsed('6.5 IELTS for Arts, 7.0 IELTS for Nursing')).toBe(true)
})

test('D74 mirror: the named IELTS block reads the score before the name only with both rules, and answers as the SQL does', async () => {
  const p = await proof()
  const on = { ielts_block: BLOCK }, off = { ielts_block: { ...BLOCK, lead: null, owner_rx: null } }
  // answers of security.ielts_named_block_v2 with the same rules (rolled-back rehearsal, 10 Dec 2026 23:40 AEDT)
  expect(p.ieltsNamedBlock('6.5 IELTS with no band below 6.0', on)).toEqual({ complete: true, overall: 6.5, lowest: 6, quote: '6.5 IELTS with no band below 6.0', ...all4(6) })
  expect(p.ieltsNamedBlock('an overall band score of 6.5 in IELTS Academic, with no band below 6.0', on))
    .toEqual({ complete: true, overall: 6.5, lowest: 6, quote: '6.5 in IELTS Academic, with no band below 6.0', ...all4(6) })
  expect(p.ieltsNamedBlock('6.5 IELTS, 6.0 in each band', on)).toMatchObject({ complete: true, overall: 6.5, lowest: 6 })
  // D74 fixes (Platform Admin approval 11 Dec 2026 07:10, full-stop band score): a band score that ends a sentence is read (SQL answers the same, rolled-back rehearsal 11 Dec)
  expect(p.ieltsNamedBlock('Applicants need a minimum of 6.0 IELTS (Academic) with no band below 5.5.', on))
    .toEqual({ complete: true, overall: 6, lowest: 5.5, quote: '6.0 IELTS (Academic) with no band below 5.5.', ...all4(5.5) })
  for (const t of ['ATAR 7.0 IELTS with no band below 6.0', 'In 2026 IELTS with no band below 6.0', 'Listening 6.0 IELTS with no band below 6.0',
    'TOEFL iBT: 6.5 IELTS with no band below 6.0', 'IELTS 6.5 or TOEFL 79 with no band below 6.0', 'Line one 6.5\nIELTS with no band below 6.0'])
    expect(p.ieltsNamedBlock(t, on), t).toBeNull()
  // no rule rows: exactly the answers before this change
  expect(p.ieltsNamedBlock('6.5 IELTS with no band below 6.0', off)).toBeNull()
  expect(p.ieltsNamedBlock('IELTS 6.5 overall (no band below 6.0)', on)).toEqual(p.ieltsNamedBlock('IELTS 6.5 overall (no band below 6.0)', off))
})

test('D74 mirror: a score-before quote is proved by the overall form, and a pathway quote is excluded', async () => {
  const p = await proof()
  const s = { ielts_block: BLOCK, english: { year_sources: ['not_required'], tests_rx: '\\m(IELTS)\\M', band_detail: 'lowest_only', quote_len: [8, 400], overall_range: [4, 9],
    exclude_rx: '\\m(ielts general training|english pathway|foundation pathway|english language course)\\M', non_academic_rx: '\\m(general training)\\M',
    overall_rx: alt(['overall[[:space:]]+(score[[:space:]]+)?(of[[:space:]]+)?{n}(?![.0-9])', '(^|[^.0-9]){n}[[:space:]]+overall\\M',
      '(^|[^.0-9]){n}[[:space:]]+((overall[[:space:]]+)?((band[[:space:]]+)?score[[:space:]]+)?(or[[:space:]]+(above|higher|better|more)[[:space:]]+)?(in|on)[[:space:]]+(the[[:space:]]+)?)?IELTS\\M']),
    minimum_rx: alt(['no[[:space:]]+band([[:space:]]+score)?[[:space:]]+below[[:space:]]+{n}(?![.0-9])']), sources: ['course_page'] } }
  const page = 'Entry. Applicants need a minimum of 6.0 IELTS (Academic) with no band below 5.5 and a pass in Year 12 English.'
  const fields = { international_view: true, ielts: { overall: 6, lowest_band: 5.5, quote: '6.0 IELTS (Academic) with no band below 5.5' } }
  // the fields_v1 reading alone (no block rules): english.overall_patterns must prove the score printed before the name
  const r = p.englishChecks(fields, page, 'https://example.test/course', 2027, { ...s, ielts_block: { ...BLOCK, lead: null, owner_rx: null } })
  expect(r.source).toBe('reader')
  expect(r.checks.overall_proved).toBe(true)
  expect(r.checks.minimum_proved).toBe(true)
  expect(r.checks.quote_on_page).toBe(true)
  // with the block rules the same page is a complete named block
  expect(p.englishChecks({ international_view: true }, page, null, 2027, s)).toMatchObject({ source: 'block', overall: 6, minimum_band: 5.5 })
  const pw = 'Students: 6.0 IELTS for the English pathway program, with no band below 5.5'
  expect(p.englishChecks({ international_view: true }, pw, null, 2027, s).checks.excluded).toBe(true)
})

test('the migration: approval quoted, keys registered without values, md5-guarded edits, the same parse window as the mirror, no catalogue value', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME: Platform Admin, 10 Dec 2026 23:08 AEDT ("Update universal')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: nothing$/m)
  expect(s).toContain("('score_lead_patterns'")
  expect(s).toContain("('score_lead_owner_patterns'")
  expect(s).not.toMatch(/insert into pipeline\.reader_rules\b/i)   // values are configuration, set live
  for (const md5 of ['1bcf55ef9960fa6bdb6f29bf78773a5d', '59e02d7cddc5cf2aa027ea87a14d3cff', '0285d363b88f8b1b175a8febc4b71e64', '2332e8bee86994b9cf766c766200bc31']) expect(s).toContain(md5)
  expect(s).toContain("is not the expected live body")
  expect(s.match(/greatest\(1, (?:at|pos) - 120\)/g).length).toBe(4)
  expect(fs.readFileSync('supabase/functions/coverage-sweep/d74-proof.ts', 'utf8')).toContain('rest.slice(Math.max(0, j - 120), j)')
  expect(s).not.toMatch(/\b(drop|delete from|truncate|cron\.schedule)\b/i)
  expect(s).not.toMatch(/https?:\/\/|University of|\.edu\.au/i)
})
