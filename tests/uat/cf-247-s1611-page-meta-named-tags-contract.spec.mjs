// Guards: CF-247 s1611 (Platform Admin 4 Dec 2026 18:40 (3), ENG-011 (4)): page-meta-v1 returns the page's named meta tags (name, property or itemprop with content), with offsets, optionally only the names a mapping lists, so a lane reads them from stored pages in one job
// CF-247 s1611. supabase/functions/coverage-sweep/page-meta.ts (copied into the reader container)
import { test, expect } from '@playwright/test'
import { pathToFileURL } from 'node:url'

const pm = await import(pathToFileURL('supabase/functions/coverage-sweep/page-meta.ts').href)
const html = `<html><head><title>Bachelor of Arts</title><meta name="meta-degree-faculty" content="Faculty of Arts, Design &amp; Architecture"><meta property="og:title" content='Bachelor of Arts'><meta charset="utf-8"><META NAME=keywords CONTENT=arts></head><body><h1>Bachelor of Arts</h1> 123456A</body></html>`

test('every named meta tag with its content and offset; a tag without a name or content is not one', () => {
  const r = pm.readPageMeta(html, 'https://www.unsw.edu.au/study/x', {})
  expect(r.meta).toEqual([
    { name: 'meta-degree-faculty', content: 'Faculty of Arts, Design & Architecture', offset: html.indexOf('<meta name="meta-degree-faculty"') },
    { name: 'og:title', content: 'Bachelor of Arts', offset: html.indexOf('<meta property') },
    { name: 'keywords', content: 'arts', offset: html.indexOf('<META NAME') },
  ])
  expect(r.codes.map((c) => c.code)).toEqual(['123456A'])
})

test('a mapping may keep only the names it lists (compared in lower case); the rest of the reading is unchanged', () => {
  const r = pm.readPageMeta(html, null, { meta: { names: ['META-degree-faculty'] } })
  expect(r.meta.map((x) => x.name)).toEqual(['meta-degree-faculty'])
  expect(r.title.text).toBe('Bachelor of Arts')
  expect(r.reader).toBe('page-meta-v1')
})
