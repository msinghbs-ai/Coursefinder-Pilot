// Guards: CF-247 s1603 (Platform Admin 4 Dec 2026 10:51 item 6 and 13:38 additions (f), (g), (h)): description-v1 "defaults": false; "Find a
// course" is not a course page; boilerplate exempts courses sharing one canonical title; a dropped list item takes its lead-in and a single
// surviving item; a passage starting "Credit points" is refused; one h1-h3 heading list in description-v1 and page-meta-v1; no NUL from a heading
// inside a table row; symmetric title similarity; no open "Why …?" default heading.
import { test, expect } from '@playwright/test'
import { pathToFileURL } from 'node:url'

const pm = await import(pathToFileURL('supabase/functions/coverage-sweep/page-meta.ts').href)
const dv = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand-description.ts').href)
const { readDescription, prepareWithHeadings, boilerplate, titleSimilarity, DEFAULT_START } = dv
const page = (body, title = 'Bachelor of Arts') => `<html><head><title>${title} | Example University</title></head><body><h1>${title}</h1>${body}</body></html>`

test('"defaults": false reads only the mapping\'s own start headings', async () => {
  const p = page('<h2>Overview</h2><p>The Bachelor of Arts lets you explore history, languages and politics across many majors.</p><h2>Careers</h2><p>x</p>')
  expect((await readDescription(p, {}, { title: 'Bachelor of Arts' })).status).toBe('read')
  expect((await readDescription(p, { defaults: false, fallback: 'none' }, { title: 'Bachelor of Arts' })).status).toBe('no_section')
})

test('a "Find a course" search page is not a course page', async () => {
  expect((await readDescription(page('<h2>Overview</h2><p>Search every course we teach across all of our campuses today.</p>', 'Find a course'), {}, { title: 'Bachelor of Arts' })).status).toBe('not_course_page')
})

test('boilerplate: courses sharing one canonical title count once', () => {
  const same = [1, 2, 3].map(() => ({ provider_id: 'p', passage_sha256: 'h', title: 'Bachelor of Arts' }))
  expect(boilerplate(same).size).toBe(0)
  const diff = ['Bachelor of Arts', 'Bachelor of Science', 'Bachelor of Laws'].map((title) => ({ provider_id: 'p', passage_sha256: 'h', title }))
  expect([...boilerplate(diff)]).toEqual(['h'])
})

test('a dropped list item takes its lead-in line and a single surviving item with it', async () => {
  const p = page('<h2>Overview</h2><p>The Bachelor of Arts lets you explore history, languages and politics across many majors.</p>' +
    '<p>Graduates of this degree develop a broad range of useful skills.</p><ul><li>Scholarships are available to many students each year.</li><li>Critical thinking and clear writing for many audiences.</li></ul><h2>Careers</h2>')
  const r = await readDescription(p, {}, { title: 'Bachelor of Arts' })
  expect(r.status).toBe('read')
  expect(r.passage).toBe('The Bachelor of Arts lets you explore history, languages and politics across many majors.')
  expect(r.dropped.map((d) => d.why)).toEqual(expect.arrayContaining(['refused_topic', 'list_lead_in', 'single_list_item']))
})

test('a passage starting "Credit points" is refused', async () => {
  const p = page('<h2>Overview</h2><p>Credit points required for this degree are 240 across three years of full-time study.</p><h2>Careers</h2>')
  expect((await readDescription(p, {}, { title: 'Bachelor of Arts' })).status).toBe('refused')
})

test('one h1-h3 heading list in both readers', async () => {
  const p = page('<h2>Programs</h2><h3>Bachelor of Commerce (Honours)</h3><h4>Not listed</h4><h2>Overview</h2><p>The Bachelor of Arts lets you explore history, languages and politics across many majors.</p>')
  const want = [{ text: 'Bachelor of Arts', level: 1 }, { text: 'Programs', level: 2 }, { text: 'Bachelor of Commerce (Honours)', level: 3 }, { text: 'Overview', level: 2 }]
  expect(pm.readPageMeta(p, 'https://www.example.edu/x').headings).toEqual(want)
  expect((await readDescription(p, {}, { title: 'Bachelor of Arts' })).headings).toEqual(want)
})

test('(f) no NUL in output: a heading inside a table row (La Trobe-like) and a NUL in the page', async () => {
  const p = `<html><head><title>Bachelor of Arts | Example</title></head><body><h1>Bachelor of Arts</h1><h2>Overview</h2>` +
    `<table><tr><th>Learning mode</th><td><h3>Multi-Modal</h3><p>Courses combine face to face and online subjects.</p></td></tr></table>` +
    `<p>The Bachelor of Arts lets you explore history, languages and politics across many majors.\u0000</p><h2>Entry requirements</h2><p>x</p></body></html>`
  const prep = prepareWithHeadings(p)
  expect(prep.text.includes('\u0000')).toBe(false)
  expect(prep.heads.every((h) => !h.text.includes('\u0000'))).toBe(true)
  const r = await readDescription(p, {}, { title: 'Bachelor of Arts' })
  expect(JSON.stringify(r).includes('\\u0000')).toBe(false)
  expect(/H3Multi/.test(r.passage || '')).toBe(false)
})

test('(g) title similarity is symmetric: a short title inside a longer one is not a full match', () => {
  expect(titleSimilarity('Bachelor of Arts', 'Bachelor of Arts (Honours) in Creative Writing and Media Studies')).toBeLessThan(0.55)
  expect(titleSimilarity('Bachelor of Arts', 'Bachelor of Arts (Honours) in Creative Writing and Media Studies'))
    .toBe(titleSimilarity('Bachelor of Arts (Honours) in Creative Writing and Media Studies', 'Bachelor of Arts'))
  expect(titleSimilarity('Bachelor of Nursing', 'Bachelor of Nursing')).toBe(1)
})

test('(h) the open "Why …?" heading is no longer a default; "Why study …" stays', () => {
  expect(DEFAULT_START).not.toContain('^why .{3,120}\\?$')
  expect(DEFAULT_START).toContain('^why (study|choose) .{0,80}$')
})
