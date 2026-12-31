// Guards: CF-247 s2310 English-OtherTestsInContainer (COORD-S1 releases 488 section 5 (c) and 492 section 3): the container reads the PTE, TOEFL iBT and OET blocks as
// security.english_test_named_block_v2 does, and a score whose words stand on both sides of the test's name only where the rule names that form. Invented sentences only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { ieltsNamedBlock, testNamedBlock, englishTestChecks, d74Proof } from '../../supabase/functions/coverage-sweep/d74-proof.ts'

const SRC = fs.readFileSync('supabase/functions/coverage-sweep/d74-proof.ts', 'utf8')
const conn = '(?:\\s*,\\s*and\\s+|\\s*,\\s*|\\s+and\\s+)'
const R = { labels: { AAA: '(\\mAAA\\M(?:\\s+Academic)?)', BBB: '(\\mBBB\\M)' }, end_rx: '\\m(AAA|BBB|IELTS)\\M', skip_rx: '(?:centre|course)', lead: '({n}\\s+)', owner_rx: '(\\mmark\\M\\s*)', conn, every: [], groups: ['{n}\\s+in\\s+the\\s+'], no_overall: ['BBB'] }

test('a block is complete only with a score for each band, from its own words or a rule for every band', () => {
  expect(testNamedBlock('AAA Academic overall 58 with no band less than 50.', 'AAA', R)).toMatchObject({ complete: true, overall: 58, listening: 50, reading: 50, writing: 50, speaking: 50 })
  expect(testNamedBlock('AAA 64: Listening 60, Reading 61, Writing 62, Speaking 63', 'AAA', R)).toMatchObject({ complete: true, overall: 64, listening: 60, reading: 61, writing: 62, speaking: 63 })
  expect(testNamedBlock('AAA overall 58, writing 55', 'AAA', R)).toMatchObject({ complete: false, overall: 58, named: { writing: 55 } })
  expect(testNamedBlock('Take a AAA course with us, 58 places', 'AAA', R)).toBeNull()
  expect(testNamedBlock('BBB no band less than 350', 'BBB', R)).toMatchObject({ complete: true, overall: null, listening: 350, speaking: 350 })
  expect(testNamedBlock('AAA overall 58', 'CCC', R)).toBeNull()
})

test('a band named after the block, before the next test, takes the rule for every band away', () => {
  expect(testNamedBlock('AAA overall 58 with no band less than 50\nWriting must be higher.', 'AAA', R)).toMatchObject({ complete: false })
  expect(testNamedBlock('AAA overall 58 with no band less than 50\nBBB overall 350', 'AAA', R)).toMatchObject({ complete: true })
})

test('another word for a skill counts beside a score, and "English-speaking" names no skill (s2336)', () => {
  const g = { ...R, labels: { AAA: '(\\mAAA\\M)' } }, t = 'AAA overall 72, listen 60, read 60, write 72, speak 72'
  expect(testNamedBlock(t, 'AAA', g)).toMatchObject({ complete: false })
  expect(testNamedBlock(t, 'AAA', { ...g, alias: { listen: 'listening', read: 'reading', write: 'writing', speak: 'speaking' } })).toMatchObject({ complete: true, overall: 72, listening: 60, reading: 60, writing: 72, speaking: 72, quote: t })
  expect(testNamedBlock('AAA overall 58 with no band less than 50\nStudents from English-speaking countries need no test.', 'AAA', g)).toMatchObject({ complete: true, listening: 50 })
})

test('an overall score with some skills only stands where the university sets its stop words, and nowhere else (s2354)', () => {
  const g = { ...R, stated_stop: '(other|range|each)' }, t = 'AAA overall 58, writing 55'
  expect(testNamedBlock(t, 'AAA', R)).toMatchObject({ complete: false })
  expect(testNamedBlock(t, 'AAA', g)).toEqual({ test: 'AAA', complete: true, stated_only: true, overall: 58, lowest: 55, quote: t, writing: 55 })
  for (const x of ['AAA overall 58, writing 55 and 50 in other parts', 'AAA overall 58, writing 55, reading', 'AAA overall 58 to 64, writing 55', t + '\nSpeaking must be higher.', t + '\nBBB overall 350\nAAA overall 64, writing 60']) expect(testNamedBlock(x, 'AAA', g)).toMatchObject({ complete: false })
  expect(testNamedBlock('AAA overall 58 with no band less than 50.', 'AAA', g)).toMatchObject({ complete: true, listening: 50, speaking: 50 })
  const row = englishTestChecks({ international_view: true }, 'International students\n' + t, null, 2027, { ...S, english_tests: { ...S.english_tests, stated_stop: g.stated_stop } }).rows[0]
  expect(row.fact.components).toEqual({ writing: 55 }); expect(row.checks).toMatchObject({ block_incomplete: false, band_range: true })
})

test('words on both sides of the name are read only where the rule names the form', () => {
  const t = 'Overall Academic IELTS band score of 6.5, with no band less than 6.0.', b = { groups: [], conn, end_rx: null, skip_rx: null, lead: null, owner_rx: null, every: [] }
  const around = '(overall\\s+(?:academic\\s+)?IELTS\\s+(?:band\\s+)?score\\s+of\\s+{n})'  // as security.reader_rule_regex_v1 hands a list over: one outer group
  expect(ieltsNamedBlock(t, { ielts_block: b })).toBeNull()
  expect(ieltsNamedBlock(t, { ielts_block: { ...b, around } })).toMatchObject({ complete: true, overall: 6.5, lowest: 6, quote: t })
  expect(ieltsNamedBlock('IELTS band score of 6.5 in writing', { ielts_block: { ...b, around } })).toBeNull()  // no "overall" before the name
  expect(ieltsNamedBlock('Overall marks count.\nIELTS band score of 6.5', { ielts_block: { ...b, around } })).toBeNull()  // another line
  expect(ieltsNamedBlock('Overall IELTS score of 16.5, with no band less than 6.0', { ielts_block: { ...b, around } })).toBeNull()
})

const S = { year: 2027, english: { year_sources: ['not_required'], quote_len: [10, 400], exclude_rx: '\\m(?:pathway)\\M', band_detail: 'per_band', sources: ['course_page'] },
  english_tests: { ...R, codes: ['AAA', 'BBB'], ranges: { AAA: { overall: [30, 90], band: [30, 90] }, BBB: { band: [0, 500] } } } }
test('one row a test with its page checks; no part in the snapshot, no row', () => {
  const p = 'International students\nAAA overall 58 with no band less than 50.\nBBB overall 95'
  const x = englishTestChecks({ international_view: true }, p, 'https://example.test/c', 2027, S)
  expect(x.rows.map((r) => [r.fact.test, r.checks.block_incomplete, r.checks.band_range, r.checks.quote_on_page])).toEqual([['AAA', false, true, true], ['BBB', true, true, true]])
  expect(englishTestChecks({ international_view: true }, 'AAA overall 95 with no band less than 50.', null, 2027, S).rows[0].checks.band_range).toBe(false)
  expect(englishTestChecks({ international_view: true }, 'AAA pathway overall 58 with no band less than 50.', null, 2027, S).rows[0].checks.excluded).toBe(true)
  const { english_tests, ...without } = S
  expect(d74Proof({}, p, null, without).rows.some((r) => r.field === 'english_tests')).toBe(false)
  expect(d74Proof({}, p, null, S).rows.some((r) => r.field === 'english_tests')).toBe(true)
})

test('no test name, score or university is written in the new code', () => {
  const part = SRC.slice(SRC.indexOf('const TN = '), SRC.indexOf('const numberRx')) + SRC.slice(SRC.indexOf('export function englishTestChecks'), SRC.indexOf('// ---- PR J part 2: intakes, closing'))
  expect(part.replace(/\/\/.*$/gm, '')).not.toMatch(/PTE|TOEFL|OET|Pearson|https?:|\.edu/i)
})

// the database half
const MIG = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2310_english_other_tests_in_container.sql')), 'utf8')
test('the stop words are handed to the container only where they are set', () => { expect(MIG).toContain("f.key in ('alias', 'stated_stop')") })

test('the migration gives each function its own check before and after, and leaves no value behind', () => {
  const pre = MIG.slice(MIG.indexOf('do $pre$'), MIG.indexOf('end $pre$')), post = MIG.slice(MIG.indexOf('do $post$'), MIG.indexOf('end $post$'))
  const sigs = (x) => [...x.matchAll(/\('(security\.[a-z0-9_]+\([^']*\))', '([0-9a-f]{32})'\)/g)].map((m) => [m[1], m[2]])
  expect(sigs(pre).length).toBe(12)
  expect(sigs(post).map((x) => x[0])).toEqual(sigs(pre).map((x) => x[0]))
  for (const [i, [, md5]] of sigs(post).entries()) expect(md5).not.toBe(sigs(pre)[i][1])
  expect((MIG.match(/is not found exactly once/g) || []).length).toBe((MIG.match(/d := replace\(d, a, b\);/g) || []).length)
  expect(MIG).toContain("the new key holds a value")
  expect(MIG).not.toMatch(/insert into pipeline\.reader_rules\b/)
})

test('the rows count only after a clean comparison, and no other field gets a new fingerprint', () => {
  expect(MIG).toContain("pipeline.d74_proof_equivalence_tests x where x.field = p_field and x.reader_build = p_build")
  expect(MIG).toContain("where p_snapshot ? 'english_tests'")
  expect(MIG.indexOf('r := r || security.d74_english_tests_snapshot_v1(')).toBeGreaterThan(0)
  for (const m of MIG.matchAll(/r := r \|\| security\.d74_english_tests_snapshot_v1\([^\n]*\n([^\n]*)/g)) expect(m[1]).toContain("'field_shas'")  // after rules_sha, before the field fingerprints
  expect(MIG).toContain("cp := security.d74_container_pages_v1(p_provider, p_job, 'english_tests', p_year);")
  expect(MIG).toContain('enable row level security')
})
