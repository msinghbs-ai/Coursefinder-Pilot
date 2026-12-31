// Guards: CF-247 s2332 AdmitNow-EnglishFromPolicy (COORD-S1 releases 549, 556 and 560): an English score of a university's policy page is read by the reader container (operation english_policy) and only compared in the
// database; named courses take it by the block's exact rule, on an empty course or in place of a general score; a test of the own page goes beside the live ones.
// Source contract on the migration (no database) and the operation itself, run as the container runs it, on invented pages. The rolled-back database proofs are supabase/tests/s2332_*.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const dir = 'supabase/migrations/', OP = 'cloudflare/reader-burst/container/ops/op-english-policy.ts'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2332_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const proofs = bodyOf('admit_now_english_policy_proofs_v1'), readings = bodyOf('english_policy_readings_v1'), rule = bodyOf('english_policy_rule_v1'), fill = bodyOf('admit_now_english_from_policy_v1'),
  replace = bodyOf('admit_now_english_from_policy_replace_v1'), add = bodyOf('admit_now_english_add_proofs_v1'), back = bodyOf('admit_now_english_policy_put_back_v1'), text = bodyOf('signed_page_text_v1')
const edits = [...sql.slice(sql.indexOf('do $edit$'), sql.indexOf('end $edit$;')).matchAll(/\(\d, \$a\$([\s\S]*?)\$a\$,\s*(?:--[^\n]*\n\s*)?\$b\$([\s\S]*?)\$b\$\)/g)]
const tests = fs.readdirSync('supabase/tests').filter((f) => f.startsWith('s2332_')).map((f) => fs.readFileSync('supabase/tests/' + f, 'utf8'))

// invented tests: the operation knows none of its own
const T = [{ code: 'ALFA', name: 'Alfa Academic' }, { code: 'BETA_IBT', name: 'Beta iBT' }, { code: 'GAMMA', name: 'Union G1 Upper' }]
const MIN = ['no (?:band|part) (?:below|under) {n}', 'min[.]? {n} in each part']
async function ask(page, input, keys = {}) {
  const { ops, contract } = await loadOps()
  const r = { field: 'english', keys: { 'english.observation_minimum_patterns': MIN, 'english.own_page_rule_patterns': ['level [a-f]\\M', 'nurses board'], 'english.other_audience_patterns': ['(?:home|local) students'], ...keys } }
  const a = await ops.runOp({ job_id: 'j', item_id: 'i', op: 'english_policy', op_version: 1, evidence: { evidence_id: 'e', sha256: await contract.sha256Hex(page), content_type: 'text/plain', text: page }, rules: r,
    rule_digest: await contract.ruleDigest(r), input: { ask: 'score', test: 'ALFA', tests: T, year: 2031, year_quote: null, audience_quote: null, years_aside: [], other_audience_quotes: [], ...input } }, { build: 'b', maxBytes: 1e6, maxPages: 1 })
  if (a.ok) for (const s of a.spans) expect([...page].slice(s.start, s.end).join('')).toBe(s.text)
  return a
}
const parts = (l, r, s, w) => ({ listening: l, reading: r, speaking: s, writing: w })

test('the operation: a score with the place of every number, in each printed form', async () => {
  for (const [page, quote, overall, want, t = 'ALFA'] of [
    ['𝟙 Alfa\u00a07.0\n no band below 6.0', ['Alfa 7.0 no band below 6.0'], 7, parts(6, 6, 6, 6)],
    ['Alfa test.\nArts 7.0 overall (min 6.0 in each part)\nCraft 6.5 overall (min 6.0 in each part)', ['Alfa test.', 'Craft', '6.5 overall (min 6.0 in each part)'], 6.5, parts(6, 6, 6, 6)],
    ['Alfa: 7.0 overall (min 7.0 in listening, speaking & reading, 6.5 in writing)', ['Alfa: 7.0 overall (min 7.0 in listening, speaking & reading, 6.5 in writing)'], 7, parts(7, 7, 7, 6.5)],
    ['Alfa Overall 6.5 Listening 6.5, Reading 6.5, Speaking 6, Writing 6', ['Alfa Overall 6.5 Listening 6.5, Reading 6.5, Speaking 6, Writing 6'], 6.5, parts(6.5, 6.5, 6, 6)],
    ['Alfa 6 (S5.5, W5.5, R5, L5)', ['Alfa 6 (S5.5, W5.5, R5, L5)'], 6, parts(5, 5, 5.5, 5.5)],
    ['Beta iBT total 91: 22 for listening, 22 for reading, 23 for writing, and 24 for speaking', ['Beta iBT total 91: 22 for listening, 22 for reading, 23 for writing, and 24 for speaking'], 91, parts(22, 22, 24, 23), 'BETA_IBT']]) {
    const a = await ask(page, { quote, test: t })
    expect(a.ok, page).toBe(true); expect(a.unbacked_values).toEqual([])
    expect(a.result, page).toMatchObject({ hold: null, test: t, overall, components: want, span: 'passage' })
    for (const id of ['passage', 'overall', 'listening', 'reading', 'speaking', 'writing']) expect(a.spans.map((s) => s.id)).toContain(id)
  }
})

test('the operation: every doubt is a hold by name, never a number', async () => {
  const hold = async (page, input, keys) => { const a = await ask(page, input, keys); return a.ok ? a.result.hold : a.refusal }
  const good = 'Alfa 7.0 no band below 6.0', q = [good]
  expect(await hold(good, { quote: q })).toBe(null)
  for (const [page, input, want, keys] of [
    [good, { quote: [] }, 'QUOTE_NOT_GIVEN'], ['abc', { quote: q }, 'QUOTE_NOT_ON_COPY'], ['', { quote: q }, 'PAGE_TEXT_NOT_READ'], ['Alfa a Craft 7.0 no band below 6.0 Alfa a', { quote: ['Alfa a', 'Craft', '7.0 no band below 6.0'] }, 'QUOTE_PIECE_NOT_UNIQUE'],
    ['Alfa test. Craft 7.0 overall (min 7.0 in writing) 6.5 overall (min 6.0 in each part)', { quote: ['Alfa test.', 'Craft', '6.5 overall (min 6.0 in each part)'] }, 'QUOTE_SCORE_NOT_AFTER_LABEL'],
    ['7.0 no band below 6.0', { quote: ['7.0 no band below 6.0'] }, 'QUOTE_NAMES_NO_TEST'], ['Alfa a Beta iBT Craft 64 no band below 60', { quote: ['Alfa a', 'Craft', '64 no band below 60'] }, 'QUOTE_NAMES_ANOTHER_TEST'], [good, { quote: q, test: 'GAMMA' }, 'QUOTE_NAMES_ANOTHER_TEST'],
    ['Alfa 7.0 (min 7.0 in writing, 6.5 in other parts)', { quote: ['Alfa 7.0 (min 7.0 in writing, 6.5 in other parts)'] }, 'QUOTE_SCORE_NOT_READ'], ['Alfa 7.0 and 6.0 sometimes', { quote: ['Alfa 7.0 and 6.0 sometimes'] }, 'QUOTE_SCORE_NOT_READ'],
    ['Alfa 7.0 no band below 6.0 or 6.5 later', { quote: ['Alfa 7.0 no band below 6.0 or 6.5 later'] }, 'QUOTE_SCORE_NOT_READ'], ['Alfa 7.0 no band below 6.5 and 7.0 in writing', { quote: ['Alfa 7.0 no band below 6.5 and 7.0 in writing'] }, 'QUOTE_SCORE_NOT_READ'],
    [good, { quote: q }, 'QUOTE_SCORE_NOT_READ', { 'english.observation_minimum_patterns': [] }],
    ['For 2031 ' + good, { quote: q }, 'YEAR_PRINTED_NOT_QUOTED'], ['For 2030 ' + good, { quote: q, year_quote: 'For 2030' }, 'YEAR_NOT_IN_QUOTE'], [good, { quote: q, year_quote: 'For 2031' }, 'YEAR_QUOTE_NOT_ON_COPY'], [good, { quote: q, audience_quote: 'For all from abroad' }, 'AUDIENCE_QUOTE_NOT_ON_COPY'],
    [good, { quote: q, years_aside: null }, 'REQUEST_IDENTITY_MISSING'], [good, { quote: q, other_audience_quotes: 'x' }, 'REQUEST_IDENTITY_MISSING'], [good, { quote: q, ask: 'other' }, 'REQUEST_IDENTITY_MISSING'], [good, { quote: q, tests: [] }, 'REQUEST_IDENTITY_MISSING'], [good, { quote: q }, 'RULE_VALUE_INVALID', { 'english.observation_minimum_patterns': ['(?x)a {n}'] }]]) expect(await hold(page, input, keys), want + ' ' + page).toBe(want)
  expect((await ask('For 2031, for all from abroad. ' + good, { quote: q, year_quote: 'For 2031', audience_quote: 'for all from abroad' })).result).toMatchObject({ hold: null, year: 2031, audience: true })
  // another name of a test counts only by the rule key
  expect(await hold('Zed 7.0 no band below 6.0', { quote: ['Zed 7.0 no band below 6.0'] })).toBe('QUOTE_NAMES_NO_TEST')
  expect(await hold('Zed 7.0 no band below 6.0', { quote: ['Zed 7.0 no band below 6.0'] }, { 'english.test_name_words': ['ALFA=zed'] })).toBe(null)
})

test('the operation: year and audience words stand before the score, with nothing else of the kind between (S1-Acceptance, 31 December 04:00, point 2)', async () => {
  const say = async (page, input) => (await ask(page, input)).result
  const low = 'Alfa 6.5 no band below 6.0', high = 'Alfa 7.0 no band below 6.5', of = (x) => ({ quote: [x] })
  // the three forms of the verdict
  expect(await say('Requirements for 2030 intakes only. ' + low, of(low))).toMatchObject({ hold: 'ANOTHER_YEAR_PRINTED', detail: { years: ['2030'] } })
  const two = `2030 requirements: ${low}. New from 2031: ${high}.`, half = `HOME STUDENTS ${low}. STUDENTS FROM ABROAD ${high}.`
  expect((await say(two, { ...of(low), year_quote: 'New from 2031' })).hold).toBe('YEAR_QUOTE_AFTER_SCORE')
  expect((await say(half, { ...of(low), audience_quote: 'STUDENTS FROM ABROAD', other_audience_quotes: ['HOME STUDENTS'] })).hold).toBe('AUDIENCE_QUOTE_AFTER_SCORE')
  // the right halves
  expect(await say(two, { ...of(high), year_quote: 'New from 2031' })).toMatchObject({ hold: null, overall: 7, year: 2031 })
  expect(await say(half, { ...of(high), audience_quote: 'STUDENTS FROM ABROAD', other_audience_quotes: ['HOME STUDENTS'] })).toMatchObject({ hold: null, overall: 7, audience: true })
  // the other way round, a year inside or right behind the score, a quote that prints two years
  expect((await say(`From 2031: ${high}. In 2030: ${low}.`, { ...of(low), year_quote: 'From 2031' })).hold).toBe('ANOTHER_YEAR_AT_SCORE')
  expect((await say(`From 2031: ${low} (2030 intake)`, { ...of(low), year_quote: 'From 2031' })).hold).toBe('ANOTHER_YEAR_AT_SCORE')
  expect((await say(`In 2030 and 2031: ${low}`, { ...of(low), year_quote: 'In 2030 and 2031' })).hold).toBe('ANOTHER_YEAR_AT_SCORE')
  expect((await say(`STUDENTS FROM ABROAD ${high}. HOME STUDENTS ${low}.`, { ...of(low), audience_quote: 'STUDENTS FROM ABROAD', other_audience_quotes: ['HOME STUDENTS'] })).hold).toBe('ANOTHER_AUDIENCE_AT_SCORE')
  expect((await say(half, { ...of(high), other_audience_quotes: ['HOME STUDENTS'] })).hold).toBe('AUDIENCE_PRINTED_NOT_QUOTED')
  expect((await say(low, { ...of(low), other_audience_quotes: ['HOME STUDENTS'] })).hold).toBe('OTHER_AUDIENCE_NOT_ON_COPY')
  // a year that is not the rule's is set aside only by the copy's own words around it
  const gap = ' words'.repeat(40), menu = `Key dates 2031${gap} ${low}${gap} Last approved: 12 December 2030`
  expect(await say(menu, of(low))).toMatchObject({ hold: 'YEAR_PRINTED_NOT_QUOTED', detail: { years: ['2030', '2031'] } })
  expect((await say(menu, { ...of(low), years_aside: ['Key dates 2031'] })).hold).toBe('ANOTHER_YEAR_PRINTED')
  expect(await say(menu, { ...of(low), years_aside: ['Key dates 2031', 'Last approved: 12 December 2030'] })).toMatchObject({ hold: null, overall: 6.5, year: null })
  expect((await say(menu, { ...of(low), years_aside: ['Key dates 2029'] })).hold).toBe('YEAR_ASIDE_NOT_ON_COPY')
})

test('the operation: what a block sets aside or leaves out never opens a score (SS-Programme-Control, 31 December 05:16)', async () => {
  const say = async (page, input, keys) => (await ask(page, input, keys)).result
  const low = 'Alfa 6.5 no band below 6.0', high = 'Alfa 7.0 no band below 6.5', of = (x) => ({ quote: [x] })
  // a year set aside still governs a score it stands at
  const two = `From 2031: ${high}. In 2030: ${low}.`
  for (const years_aside of [[], ['In 2030']]) expect((await say(two, { ...of(low), year_quote: 'From 2031', years_aside })).hold).toBe('ANOTHER_YEAR_AT_SCORE')
  expect((await say(`In 2030: ${low}. Later more.`, { ...of(low), years_aside: ['In 2030'] })).hold).toBe('ANOTHER_YEAR_AT_SCORE')
  expect((await say(`${low} (2030)`, { ...of(low), years_aside: ['(2030)'] })).hold).toBe('ANOTHER_YEAR_AT_SCORE')
  const far = `Last approved in 2030. ${'words '.repeat(40)}${low}`
  expect(await say(far, { ...of(low), years_aside: ['approved in 2030'] })).toMatchObject({ hold: null, overall: 6.5, aside: [expect.stringContaining('approved in 2030')] })
  // the list of other audiences may be short or empty: the rule key's words count, and without a value every score is held
  const half = `STUDENTS FROM ABROAD: ${high}. HOME STUDENTS: ${low}.`
  for (const other_audience_quotes of [[], ['HOME STUDENTS']]) expect((await say(half, { ...of(low), audience_quote: 'STUDENTS FROM ABROAD', other_audience_quotes })).hold).toBe('ANOTHER_AUDIENCE_AT_SCORE')
  expect((await say(half, of(low))).hold).toBe('AUDIENCE_PRINTED_NOT_QUOTED')
  expect(await say(half, { ...of(high), audience_quote: 'STUDENTS FROM ABROAD' })).toMatchObject({ hold: null, overall: 7 })
  expect((await say(low, of(low), { 'english.other_audience_patterns': [] })).hold).toBe('OTHER_AUDIENCE_WORDS_NOT_SET')
  // a bare whole number beside the subject, as a half score
  const own = async (page) => (await ask(page, { ask: 'own_page' })).result.hold ?? 'clear'
  for (const page of ['English language requirement: 7', 'English language requirement: 7.0', 'English language requirement 7 overall', 'English language requirement\n\n7\nFees', 'English language score: 65', '7 in writing']) expect(await own(page), page).toBe('OWN_PAGE_PRINTS_A_SCORE')
  for (const page of ['Meet the English language requirements\n5. Send your form', 'English at Year 12 level', '7 for generic feedback on academic writing', '4 Writing', 'English language requirements must also be met.\nDuration\n4 years']) expect(await own(page), page).toBe('clear')
})

test('the operation: every way an own page prints a score holds the course (point 1); a short name counts only in capitals', async () => {
  const own = async (page, tests = T) => { const a = await ask(page, { ask: 'own_page', tests }); return a.result.hold ?? 'clear' }
  for (const page of ['An overall score of 7 in Alfa is required.', 'Overall 7 (no band below 7) in the Alfa Academic test', 'applicants must score 7 or higher on Alfa', 'English language requirement: 7.0 overall, 7.0 in each band.', 'No band below 6 is accepted.',
    'at least 6.5 in writing', 'Alfa: 90', 'Union G1 Upper with 176']) expect(await own(page), page).toBe('OWN_PAGE_PRINTS_A_SCORE')
  for (const page of ['English is taught in 2031.', 'English language requirements must also be met. Duration 1.5 years', 'See the Alfa page.', 'Course code 012345. English language requirements must also be met.', 'Attendance of 80% in English classes']) expect(await own(page), page).toBe('clear')
  const zap = [...T, { code: 'ZAP', name: 'Zonal Aptitude Paper' }]
  expect(await own('English language requirements must be zap. 24 units.', zap)).toBe('clear'); expect(await own('ZAP 60', zap)).toBe('OWN_PAGE_PRINTS_A_SCORE')
  expect((await ask('Alfa 7.0 no band below 6.0 zap', { quote: ['Alfa 7.0 no band below 6.0 zap'], tests: zap })).result.hold).toBe(null)
  expect((await ask('Nothing.', { ask: 'own_page' }, { 'english.observation_minimum_patterns': [] })).result.hold).toBe('OWN_PAGE_MINIMUM_WORDS_NOT_SET')
})

test("the operation: the course's own page is clear, prints a score, or points to another rule", async () => {
  const own = async (page, keys) => { const a = await ask(page, { ask: 'own_page' }, keys); return a.ok ? a.result.hold ?? 'clear' : a.refusal }
  expect(await own('Nothing about a language.')).toBe('clear'); expect(await own('See the Alfa page.')).toBe('clear')
  expect(await own('Alfa overall 6.5')).toBe('OWN_PAGE_PRINTS_A_SCORE'); expect(await own('a score of 6.5 (Alfa)')).toBe('OWN_PAGE_PRINTS_A_SCORE')
  expect(await own('English: Level F')).toBe('OWN_PAGE_POINTS_TO_A_RULE'); expect(await own('as the Nurses Board asks')).toBe('OWN_PAGE_POINTS_TO_A_RULE')
  expect(await own('Nothing.', { 'english.own_page_rule_patterns': [] })).toBe('OWN_PAGE_RULE_WORDS_NOT_SET')
  const src = fs.readFileSync(OP, 'utf8').replace(/\/\/.*$/gm, '').replace(/\/\*[\s\S]*?\*\//g, '')
  expect(src).not.toMatch(/ielts|toefl|\bpte\b|cambridge|universit|fetch\(/i)
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('container/ops/op-english-policy.ts')
})

test('the database compares and never reads a page or a quote', () => {
  for (const b of [proofs, readings, replace, add, fill]) expect(b).not.toMatch(/regexp_match|regexp_replace|~\*/)
  expect(proofs).toContain('security.untether_english_policy_answer_v1(r.ref)'); expect(proofs).toContain("'SIGNED_READING_NOT_ON_COPY'"); expect(proofs).toContain("'NO_SIGNED_READING'")
  expect(bodyOf('untether_english_policy_answer_v1')).toContain("a.reader_build = security.reader_build_intended_v1() ->> 'build'")
  expect(sql).not.toContain('english_policy_quote_proof_v1')
})

test('a page text counts from its own job, item and result and a confirmed build; the newest stored copy decides, read or not', () => {
  for (const w of ['i.job_id = r.job_id', 'i.result_reader_version = r.reader_version', 'i.fenced', 'pipeline.reader_build_confirmations b where b.build = r.reader_build']) expect(text).toContain(w)
  const newest = readings.slice(readings.indexOf('select a.id, a.source_url, a.content_hash into n'), readings.indexOf("purpose := 'newest'"))
  expect(newest).not.toMatch(/signed_page_text|reader_job/); expect(newest).toContain('order by a.captured_at desc'); expect(readings).toContain("'POLICY_NEWER_COPY_NOT_READ'"); expect(proofs).toContain("'POLICY_NEWER_COPY_DIFFERS'")
  for (const w of ['POLICY_YEAR_NOT_STATED', 'POLICY_YEAR_NOT_THIS_YEAR', 'POLICY_AUDIENCE_NOT_STATED', 'POLICY_COPY_OTHER_BYTES', 'POLICY_COPY_NOT_OWN_HOST', 'FOUR_PARTS_NOT_GIVEN', 'QUOTE_NOT_GIVEN']) expect(readings).toContain(`'${w}'`)
})

test('the own page first, one exact rule, IELTS before the others', () => {
  expect(proofs).toContain('from security.admit_now_english_proofs_v1(array[c.id])'); expect(proofs).toContain("o.reason is distinct from 'NO_ENGLISH_ON_PAGE' and not (v_replace and o.reason = 'NO_BOUND_PAGE')")
  expect(proofs.indexOf("v_a->'clear' is distinct from 'true'::jsonb")).toBeLessThan(proofs.indexOf("x.purpose = 'policy'"))
  for (const w of ['NO_RULE_NAMES_THE_COURSE', 'RULE_NOT_EXACT', 'RULES_TIE', 'COURSE_LIST_DIFFERS', 'TITLE_NOT_UNIQUE', 'LEVEL_NOT_IN_BLOCK', 'NO_POLICY_BLOCK']) expect(rule).toContain(`'${w}'`)
  expect(rule).toContain("- 'course_codes' - 'study_levels', null, r.canonical_title)"); expect(readings).toContain("security.d74_active_mapping_v1(c.pid, 'english')")
  for (const w of ['IELTS_NOT_PROVED', 'SCORE_WITHDRAWN_BEFORE', 'NOT_OFFERED', 'QUOTE_DISAGREES']) expect(proofs).toContain(`'${w}'`)
  expect(code).not.toMatch(/english_level_apply|provider_english_apply|english_policy_in_force/)
})

test("the writer is today's: each edit is found once and hangs on the new callers", () => {
  expect(edits).toHaveLength(8); expect(code).toContain('is not found exactly once')
  for (const m of ['2c4debd151f4dd7a57b3d09b586ae08e', '5694b1c9685351ff6d10b1012465cf1c', 'b2868cbf5dd530c49d2bd939a887495b', 'f7f1bf32fdb1f9f0beaa7e84ef1d92b7', '932673bc3ffbb7d7adc2b26d7f2d6339']) expect(sql).toContain(m)
  for (const [, a, b] of edits) { expect(b).toMatch(/v_policy|v_from/); expect(b).not.toBe(a) }
  expect(edits[1][2]).toContain("security.admit_now_english_proofs_v1(array[v_course]) where v_from = ''")
  // a row filled again from the own page no longer carries the words of the score before it
  expect(edits[5][2]).toContain("else 'Filled again by Admit now, from the course''s own page (s2294) ' end")
})

test('replacing: only a general score gives way, old off and new on in one step, or nothing', () => {
  for (const w of ['LIVE_SET_BY_A_PERSON', 'LIVE_FROM_OWN_PAGE', 'LIVE_FROM_ANOTHER_SOURCE', 'NOTHING_LIVE', 'OTHER_TESTS_NOT_PROVED', 'NO_OWN_PAGE_SCORE_GOES_DOWN', 'PUT_BACK_BEFORE', 'CHANGED', 'SAME']) expect(replace).toContain(`'${w}'`)
  expect(replace.indexOf('security.course_english_row_withdraw_v1(')).toBeLessThan(replace.indexOf('security.admit_now_english_v1('))
  expect(replace.indexOf("raise exception 'apol:WOULD_REPLACE'")).toBeLessThan(replace.indexOf('security.admit_now_english_v1('))
  expect(replace).toContain("raise exception 'apol:CONSUMER_MISMATCH"); expect(back).toContain("(to_jsonb(q) - 'notes') is distinct from e.detail->'after' then v_why := 'ROW_CHANGED_SINCE'")
})

test('a test beside the live ones: every live one is proved again with the same score, inside a step that is always undone', () => {
  expect(add.match(/raise exception 'aadd:COMPARED'/g)).toHaveLength(1); expect(add).toContain("if v_msg <> 'aadd:COMPARED' then raise; end if;")
  expect(add).toContain("'LIVE_TEST_NOT_THE_SAME'"); expect(add).toContain("if v_live ? p.test_code then continue; end if;")
})

test('previews by default, service role only; nothing dropped, scheduled or set; no university, country, address or score', () => {
  expect(code.match(/p_preview boolean default true/g)).toHaveLength(3)
  for (const b of [proofs, fill, replace, add, back]) expect(b).toContain("coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'")
  const revoked = sql.slice(sql.indexOf('revoke all on function'), sql.indexOf('from public, anon, authenticated'))
  for (const m of code.matchAll(/create function (security\.\w+)\(/g)) expect(revoked).toContain(m[1] + '(')
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|create\s+table|cron\.(schedule|unschedule)|reader_rule_set_v1/i)
  expect([...new Set([...code.matchAll(/\b(?:insert\s+into|update)\s+((?:pipeline|catalogue|ref|search|api)\.\w+)/gi)].map((m) => m[1]))].sort()).toEqual(['catalogue.course_english_requirements', 'pipeline.admin_control_events', 'pipeline.component_register', 'pipeline.reader_rule_keys'])
  expect(sql).toMatch(/^-- Replaces: security\.admit_now_english_v1 /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(code).not.toMatch(/https?:\/\/|\buniversity of\b|\bcricos\b|\baustralia|[0-9a-f]{8}-[0-9a-f]{4}-|\b\d{6}[A-Z]\b/i)
})

test('the database proofs cover the fixtures of the hold, both feeds, the way back and the replacing', () => {
  const all = tests.join('\n'); expect(tests).toHaveLength(6)
  for (const w of ['newer, unread', 'newer, changed', 'newer, the same', 'fenced by another job only', 'a build never confirmed', 'an answer of an old build', 'wrong year', 'wrong audience', 'an indirect stricter rule', 'omitted parts', 'SPAN_MISSING', 'one held sibling', 'SCORE_WITHDRAWN_BEFORE',
    'UNCHANGED', 'PUT_BACK_BEFORE', 'CONSUMER_MISMATCH', 'zoho_v3_course', 'LIVE_TEST_NOT_THE_SAME']) expect(all).toContain(w)
  for (const t of tests) { expect(t).toContain("raise exception 'CF-DBTEST-PASSED s2332"); expect(t).not.toMatch(/create\s+temp|\b\d{6}[A-Z]\b/i) }
})

test('replace takes every form of a score that was set from a policy; a live row without parts says nothing against the parts of the page (points 3 and 4)', () => {
  expect(replace).toContain("!~ '(^(policy|concordance)(:|$)|:eng-policy(-[a-z]+)*(:|$))' then 'LIVE_FROM_ANOTHER_SOURCE'".replace("' then", "') then"))
  const form = /(^(policy|concordance)(:|$)|:eng-policy(-[a-z]+)*(:|$))/
  for (const k of ['policy:x:alfa', 'concordance:x:beta', '012345a:eng-policy-hi:alfa', '012345:eng-policy-row:alfa', '012345:eng-policy:alfa']) expect(k).toMatch(form)
  for (const k of ['d74:x', 'l4:x', '012345a:alfa', 'x:eng-tab:alfa', 'my-policy:alfa']) expect(k).not.toMatch(form)
  expect(add).toContain("n.value->>'reason' = 'ROW_VERIFIED' and coalesce(nullif(k.value->'component_scores', 'null'::jsonb), '{}'::jsonb) = '{}'::jsonb")
  expect(add).toContain("(n.value->>'overall')::numeric is not distinct from (k.value->>'overall_score')::numeric")
  for (const w of ["jsonb_typeof(x.value->'years_aside') is distinct from 'array'", "jsonb_typeof(x.value->'other_audience_quotes') is distinct from 'array'"]) expect(readings).toContain(w)
})

test("an entry page of the course's own stands before the policy, also when it does not prove for whom it is (S1-Acceptance, 31 December 16:16)", async () => {
  // the operation, asked of an entry page as of an own page: the printed form of a research degree, with no words for students from abroad on it
  const own = async (page) => (await ask(page, { ask: 'own_page' })).result.hold ?? 'clear'
  expect(await own('The required standard of English for this degree is one of the following scores: Alfa Academic: Minimum score of 6.5 overall (writing 6.0; speaking 6.0; reading 6.0; listening 6.0)')).toBe('OWN_PAGE_PRINTS_A_SCORE')
  expect(await own('Entry requirements. A completed degree with honours. Contact the graduate school.')).toBe('clear')
  const pages = bodyOf('english_entry_pages_v1')
  expect(pages).toContain('security.entry_companion_copies_v1(p_provider, p_course)'); expect(pages).toContain("security.reader_rule_v1(p_provider, 'aer', 'companion_pages', null)")
  expect(pages).not.toMatch(/entry_companion_basis_v1|international/)
  expect(readings).toContain("purpose := 'entry_page'"); expect(readings).toContain("'OWN_ENTRY_PAGE_NOT_READ'"); expect(readings).toContain('where k is distinct from c.ev')
  expect(proofs).toContain("where x.purpose = 'entry_page'"); expect(proofs).toContain("z.why is not null or z.a->'clear' is distinct from 'true'::jsonb")
  expect(proofs.indexOf("x.purpose = 'entry_page'")).toBeLessThan(proofs.indexOf("x.purpose in ('policy', 'newest')")); expect(proofs).not.toContain("<> 'own_page'")
  expect(tests.join('\n')).toContain('OWN_ENTRY_PAGE_POINTS_TO_A_RULE')
})
