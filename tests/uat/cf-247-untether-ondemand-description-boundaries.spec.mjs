// Guards: CF-247 s1592 description_v1, s2228 AdmitNow-Field-Description, A15 and release 370 §1.
// An overview must describe the course in whole sentences with the numbers and offsets as printed.
// Synthetic stored HTML only. No network, writer, database or live course data.
import { test, expect } from '@playwright/test'
import { pathToFileURL } from 'node:url'

const { readDescription, prepareWithHeadings } = await import(
  pathToFileURL('supabase/functions/coverage-sweep/ondemand-description.ts').href
)
const title = 'Diploma of Community Health'
const page = text => '<h1>' + title + '</h1><h2>Overview</h2><p>' + text + '</p><h2>Study options</h2>'
const read = (html, options = {}) =>
  readDescription(html, { fallback: 'none', min_chars: 40, ...options }, { title })

const first = 'Students study the design of community health systems for 1.5 years.'
const second = 'They complete a supervised placement.'

test('an embedded decimal stays in one sentence with exact source offsets', async () => {
  const passage = first + ' ' + second
  const html = page(passage)
  const result = await read(html)
  expect(result.status).toBe('read')
  expect(result.source).toBe('section')
  expect(result.passage).toBe(passage)
  expect(result.sentences.map(s => s.text)).toEqual([first, second])
  const { text } = prepareWithHeadings(html)
  for (const s of result.sentences) expect(text.slice(s.start, s.end)).toBe(s.text)
})

test('a limit inside a decimal cannot turn a partial duration into a complete sentence', async () => {
  const html = page(first + ' ' + second)
  const cut = first.indexOf('1.5') + 2
  const short = await read(html, { max_chars: cut })
  expect(short.status).toBe('too_long')
  expect(short.passage).toBeNull()
  expect(short.sentences).toEqual([])
  const exact = await read(html, { max_chars: first.length })
  expect(exact.status).toBe('read')
  expect(exact.passage).toBe(first)
})

test('a real sentence boundary before a number remains a boundary', async () => {
  const opening = 'Students undertake a supervised community placement in year 1.'
  const next = '2 elective subjects complete the diploma.'
  const result = await read(page(opening + ' ' + next), { max_chars: opening.length })
  expect(result.status).toBe('read')
  expect(result.passage).toBe(opening)
})

test('repeating a direction to another document does not make an overview', async () => {
  const pointer = 'See the graduate research learning outcomes for this qualification.'
  const result = await read(page(pointer + ' ' + pointer))
  expect(['refused', 'too_short', 'no_section']).toContain(result.status)
  expect(result.passage_sha256).toBeUndefined()
})

test('a substantive course description mentioning learning outcomes remains eligible', async () => {
  const sentence = 'Students design community health projects and evaluate learning outcomes through supervised fieldwork.'
  const result = await read(page(sentence))
  expect(result.status).toBe('read')
  expect(result.passage).toBe(sentence)
})
