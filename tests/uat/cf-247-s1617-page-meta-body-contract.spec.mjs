// Guards: CF-247 s1617 (COORD-20261204-103, C37 (c)): page-meta-v1 with body.on returns the main-content heading (first h1, else h2, that is not the site's own name or a listed heading) and the first degree line (heading first, then the first body line that holds one, the most preferred pattern on it), deterministic, with offsets; off unless the mapping turns it on
// CF-247 s1617. supabase/functions/coverage-sweep/page-meta.ts (copied into the reader container)
import { test, expect } from '@playwright/test'
import { pathToFileURL } from 'node:url'

const pm = await import(pathToFileURL('supabase/functions/coverage-sweep/page-meta.ts').href)
const on = { body: { on: true } }
const carletonBsc = `<html><head><title>Biology (BSc) – Undergraduate Admissions</title></head><body><nav><h1>Undergraduate Admissions</h1><a>Bachelor of Commerce</a></nav><main><h1>Biology (BSc)</h1><h2>Program Details</h2><p>Biology in the 21st century</p></main></body></html>`
const carletonPhys = `<html><head><title>Applied Physics – Undergraduate Admissions</title></head><body><h1>Undergraduate Admissions</h1><h1>Applied Physics</h1><h2>Program Details</h2><p>Applied Physics is the basis of modern technology. Our Honours Applied Physics program combines studies in modern physics.</p><p>Degree: Bachelor of Science Honours</p></body></html>`
const westernBmos = `<html><body><h3>Academic Calendar - 2026</h3><h2>HONOURS SPECIALIZATION IN BUSINESS INTELLIGENCE Management and Organizational Studies (BMOS Program) - Faculty of Arts and Social Science</h2><h3>Progression Requirements</h3></body></html>`
const westernCert = `<html><body><h3>Academic Calendar - 2026</h3><h2>CERTIFICATE IN WRITING Faculty of Arts and Humanities - English and Writing Studies</h2><p>Students must complete 3.0 courses.</p></body></html>`

test('off unless the mapping turns it on: the page-meta answer is unchanged', () => {
  expect('body' in pm.readPageMeta(carletonBsc, 'https://admissions.carleton.ca/programs/biology-bsc/', {})).toBe(false)
  expect(pm.readPageMeta(carletonBsc, 'https://admissions.carleton.ca/programs/biology-bsc/', on).body.status).toBe('read')
})

test('Carleton: the site banner h1 (the title\'s last part) is skipped; the degree is read from the programme heading', () => {
  const b = pm.readPageMeta(carletonBsc, null, on).body
  expect(b.main_heading).toEqual({ text: 'Biology (BSc)', level: 1, offset: carletonBsc.indexOf('<h1>Biology') })
  expect(b.degree).toMatchObject({ text: '(BSc)', source: 'heading' })
})

test('a heading with no degree: the first body line that holds one, its offset in the stored page', () => {
  const b = pm.readPageMeta(carletonPhys, null, on).body
  expect(b.main_heading.text).toBe('Applied Physics')
  expect(b.degree).toMatchObject({ text: 'Honours Applied Physics', source: 'body' })
  expect(carletonPhys.slice(b.degree.offset, b.degree.offset + 23)).toBe('Honours Applied Physics')
  expect(b.degree.line).toContain('Our Honours Applied Physics program')
})

test('Western: no h1, the module h2 is the heading; a named or abbreviated degree is preferred over Honours', () => {
  const b = pm.readPageMeta(westernBmos, null, on).body
  expect(b.main_heading).toMatchObject({ level: 2 })
  expect(b.main_heading.text.startsWith('HONOURS SPECIALIZATION IN BUSINESS INTELLIGENCE')).toBe(true)
  expect(b.degree).toMatchObject({ text: '(BMOS Program)', source: 'heading' })
  const c = pm.readPageMeta(westernCert, null, on).body
  expect(c.status).toBe('no_degree')
  expect(c.main_heading.text.startsWith('CERTIFICATE IN WRITING')).toBe(true)
})

test('listed headings are skipped, a phrase never ends on a joining word, bad patterns are reported, no heading is said', () => {
  const html = `<html><body><h1>Study with us</h1><h1>Data Science</h1><p>Graduates earn a Bachelor of Science in Data Science and</p></body></html>`
  const b = pm.readPageMeta(html, null, { body: { on: true, skip_headings: ['^Study with us$'] } }).body
  expect(b.main_heading.text).toBe('Data Science')
  expect(b.degree.text).toBe('Bachelor of Science in Data Science')
  expect(pm.readPageMeta(html, null, { body: { on: true, degree_patterns: ['('] } }).body.status).toBe('bad_pattern')
  expect(pm.readPageMeta('<p>x</p>', null, on).body).toEqual({ status: 'no_heading', main_heading: null, degree: null })
})
