// Guards: CF-247 s2269 (COORD-S1 release 447 §1; MANDATE-V743 §2 rule 3): the container operation course_country_rows reads the entry marks by country, and the university's own
// code with the register code beside it, from one course page's stored text by the rule key aer.course_country_rows. Invented texts only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

let C
test.beforeAll(async () => { C = (await loadOps()).countryRows })
const one = (text, lines) => { const R = C.readRules(lines); if (typeof R === 'string') return R; const x = C.readRows(text, R, 300); return x.hold ?? x.rows[0].hold ?? x.rows[0].mark }
const below = ['row:AA|percentage|below|A=Label A']

test('a mark below its label or beside it; two marks, part of a number, a word, a wrong sign or scale are held by name', () => {
  for (const [text, lines, want] of [
    ['x\nLabel A\n\n 60 %\n', below, '60 %'], ['Label A\n60\nLabel A\n60%', below, '60'], ['Label A\n60\nLabel A\n61', below, 'TWO_MARKS_FOR_ONE_LABEL'],
    ['Label A', below, 'MARK_NOT_READ'], ['Label A\nPass', below, 'MARK_NOT_READ'], ['Label A\n60-70%', below, 'MARK_NOT_READ'], ['Label A\n101', below, 'MARK_OUT_OF_RANGE'],
    ['Label A\n60%', ['row:AA|points|below|A=Label A'], 'SCALE_DIFFERS'], ['About Label A here\n60', below, 'LABEL_NOT_PRINTED'], ['', below, 'NO_TEXT'],
    ['Label A\n60\nLabel A\nHow it is worked out', [...below, 'note=How it is .*'], '60'], ['Label A\n60\nLabel A\nMust be complete', [...below, 'note=How it is .*'], 'MARK_NOT_READ'],
    ['Label A avg 60.50%', ['row:AA|percentage|beside|A=Label A.*?avg ([0-9.]+%?)'], '60.50%'], ['Label A avg 60 %', ['row:AA|percentage|beside|A=Label A avg ([0-9]+)'], 'MARK_CUT'],
    // a printed range is never one mark, whichever end the pattern takes (S1-Acceptance 30 Dec 01:23)
    ...['Label A 55 - 60%', 'Label A 55-60%', 'Label A 55% to 60%', 'Label A 55 \u2013 60%'].flatMap((s) => [[s, ['row:AA|percentage|beside|A=Label A ([0-9.]+)'], s.includes('55%') ? 'MARK_CUT' : 'MARK_IS_A_RANGE'], [s, ['row:AA|percentage|beside|A=Label A .*?([0-9.]+%)$'], 'MARK_IS_A_RANGE']]),
    ['Label A avg 60%', ['row:AA|percentage|beside|A=Label A avg .(.%)'], 'MARK_CUT'], ['Label A 60% then Label A 70%', ['row:AA|percentage|beside|A=Label A ([0-9]+%)'], 'TWO_MARKS_FOR_ONE_LABEL'],
    ['Label A of 60. Then', ['row:AA|percentage|beside|A=Label A of ([0-9]+)'], '60'], ['Label A' + ' '.repeat(5) + 'z'.repeat(300) + ' 60', ['row:AA|percentage|beside|A=Label A.*z ([0-9]+)'], 'QUOTE_TOO_LONG']]) expect(one(text, lines), text.slice(0, 40)).toBe(want)
})

test('the year is printed once, or the page is held', () => {
  const y = [...below, 'year=([0-9]{4}) entry']
  expect(one('2027 entry\nLabel A\n60', y)).toBe('60')
  expect(one('Label A\n60', y)).toBe('YEAR_NOT_PRINTED')
  expect(one('2027 entry\n2026 entry\nLabel A\n60', y)).toBe('YEAR_AMBIGUOUS')
})

test('a rule line that cannot be used exactly refuses the reading', () => {
  for (const bad of [['row:aa|percentage|below|A=Label A'], ['row:AA|percentage|below|A=(Label'], ['row:AA|percentage|beside|A=Label'], ['row:AA|percentage|under|A=Label'], ['row:AA|x|below|A=Label'], [], 'x', ['year=([0-9]{4})'],
    ['data=other'], ['data=json_rows', ...below], ['data=json_rows', 'code=x'], ['data=json_rows', 'code=(x)', 'code=(y)'], ['data=json_rows', 'address=/x'], ['role=x']]) expect(typeof C.readRules(bad), JSON.stringify(bad)).toBe('string')
})

test('the own code is read line by line, with the register code printed beside it; a second code is never hidden', () => {
  const pair = C.readRules(['data=json_rows', 'code=Own code: ([A-Z]{2}-[0-9]{3})\\s+Register code: ([0-9A-Z]{4})', 'address=/a/{code}$'])
  expect(C.readCodes('a\nOwn code: ab-123\nRegister code: 9z9z\nb', pair)).toMatchObject([{ own: 'AB-123', beside: '9Z9Z' }])
  const plain = C.readRules(['data=json_rows', 'code=^.* - ([A-Z]{2}-[0-9]{3})$', 'address=/a/{code}$'])
  expect(C.readCodes('One - AB-123\nTwo - AB-456\nOne - AB-123', plain).map((c) => c.own)).toEqual(['AB-123', 'AB-456'])
  expect(C.readCodes('none', plain)).toEqual([])
})

test('the answer: spans in characters that cut the same words from the text, only from stored page text, and only with a course and a width', () => {
  const text = '\u{1F393} x\nLabel A\n60%\nOwn - AB-123', bytes = new TextEncoder().encode(text)
  const req = (over = {}, lines = below) => ({ evidence: { content_type: 'text/plain' }, rules: { keys: { 'aer.course_country_rows': lines } }, input: { course: 'c', width: 300 }, ...over })
  const a = C.answer(req(), bytes), s = a.spans[0]
  expect(a).toMatchObject({ ok: true, unbacked_values: [], result: { hold: null, course: 'c', year: null, rows: [{ country: 'AA', mark: '60%', value: 60, percent: true, span: 'r0' }] } })
  expect([...text].slice(s.start, s.end).join('')).toBe('Label A\n60%')
  expect(s.text).toBe('Label A\n60%')
  expect(C.answer(req({}, ['data=json_rows', 'code=- ([A-Z]{2}-[0-9]{3})', 'address={code}']), bytes).result).toMatchObject({ rows: [], data: true, codes: [{ own: 'AB-123', beside: null, span: 'c0' }] })
  expect(C.answer(req({ evidence: { content_type: 'text/html' } }), bytes).refusal).toBe('CONTENT_TYPE_UNSUPPORTED')
  expect(C.answer(req({ input: { width: 300 } }), bytes).refusal).toBe('REQUEST_IDENTITY_MISSING')
  expect(C.answer(req({ input: { course: 'c' } }), bytes).refusal).toBe('REQUEST_IDENTITY_MISSING')
  expect(C.answer(req({}, ['row:AA|x|below|A=Label']), bytes)).toMatchObject({ refusal: 'RULE_VALUE_INVALID', key: 'aer.course_country_rows' })
})

test('the image carries the operation and the dispatch names it; no country, label or mark is written in it', () => {
  const src = fs.readFileSync('cloudflare/reader-burst/container/ops/op-course-country-rows.ts', 'utf8')
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('container/ops/op-course-country-rows.ts')
  expect(fs.readFileSync('cloudflare/reader-burst/container/ops/op-index.ts', 'utf8')).toContain('if (base.op === countryRows.OP)')
  expect(src).not.toMatch(/\b(india|nepal|cbse|certificate|monash|bond)\b|https?:/i)
})
