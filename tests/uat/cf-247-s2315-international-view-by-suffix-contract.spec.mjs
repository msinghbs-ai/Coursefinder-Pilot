// Guards: the international view of a mapping whose page_view is intl_url with a suffix (Reader-InternationalViewBySuffix, COORD-S1 release 505 §2, 30 Dec 2026): the page's own address must carry the suffix; the word "international" somewhere on the page is no longer enough. Without a suffix nothing changes.
// CF-247 s2315. supabase/functions/coverage-sweep/ondemand.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
const H = 'https://www.example.edu'
const carries = (path, suffix, year = 2027) => od.addressCarriesSuffix(path === null ? null : H + path, suffix, year)

test('a path suffix is the end of the address path, whatever the case, closing "/", query or fragment', () => {
  for (const p of ['/course/a-course-intl', '/course/a-course-intl/', '/course/A-Course-INTL', '/course/a-course-intl?x=1', '/course/a-course-intl/#fees']) expect(carries(p, '-intl')).toBe(true)
  for (const p of ['/course/a-course', '/course/a-course-intl/fees', '/course/a-course-intl-2', '/course/a-course?next=/b-intl', '/course/a-course#-intl']) expect(carries(p, '-intl')).toBe(false)
  for (const p of ['/degrees/2027/a/int/', '/degrees/2027/a/int', '/degrees/2027/a/int/?student=future']) expect(carries(p, '/int/')).toBe(true)
  for (const p of ['/degrees/2027/a/', '/degrees/2027/print', '/degrees/int/a/']) expect(carries(p, '/int/')).toBe(false)
})

test('a query suffix needs each of its pairs once with exactly that value', () => {
  for (const p of ['/c/a?intl=true', '/c/a?x=1&intl=true', '/c/a?intl=true#fees']) expect(carries(p, '?intl=true')).toBe(true)
  for (const p of ['/c/a', '/c/a?intl=false', '/c/a?intl=true1', '/c/a?notintl=true', '/c/a?intl=true&intl=false', '/c/a?intl=true&INTL=false', '/c/a#?intl=true', '/c/intl=true']) expect(carries(p, '?intl=true')).toBe(false)
  expect(carries('/c/a?b=2&a=1', '?a=1&b=2')).toBe(true)
  expect(carries('/c/a?a=1', '?a=1&b=2')).toBe(false)
  expect(carries('/c/a?a=1', '&a=1')).toBe(true)
})

test('the year is filled in; no address, a "#" suffix or an empty one proves nothing', () => {
  expect(carries('/c/a/2027/int', '/{year}/int')).toBe(true)
  expect(carries('/c/a/2026/int', '/{year}/int')).toBe(false)
  expect(od.addressCarriesSuffix(H + '/c/a/2027/int', '/{year}/int')).toBe(false)
  expect(carries(null, '-intl')).toBe(false)
  for (const s of ['#intl', '', ' ', '/', '?', '&']) expect(carries('/c/a-intl', s)).toBe(false)
})

const TEXT = 'Menu International students Example Course 2027 fee A$30,000 per year'
const map = (view) => ({ page_view: view, patterns: { fee: '{year} fee A\\$(?<amount>[0-9,]+)' }, fee: { period: 'year' } })
const read = (view, url, text = TEXT) => od.readFields(text, map(view), 2027, url, text)

test('a page at an address without the suffix is not the international view and its fee is not read', () => {
  const v = { type: 'intl_url', suffix: '-intl' }
  expect(read(v, H + '/course/a-intl')).toMatchObject({ international_view: true, fee_status: 'read', fee: { amount: 30000 } })
  expect(read(v, H + '/course/a')).toMatchObject({ international_view: false, fee: null, fee_status: 'not_international_view' })
  expect(read(v, null)).toMatchObject({ international_view: false, fee: null })
})

test('the right address is not enough on its own: a page that never prints the word stays unproved, as before', () => {
  expect(read({ type: 'intl_url', suffix: '-intl' }, H + '/course/a-intl', 'Loading').international_view).toBe(false)
})

test('intl_url without a suffix, and every other kind of view, read as before', () => {
  for (const v of [{ type: 'intl_url' }, { type: 'intl_url', suffix: '' }, { type: 'none' }, { type: 'none', suffix: '-intl' }, { type: 'query', suffix: '-intl' }]) {
    expect(read(v, H + '/course/a')).toMatchObject({ international_view: true, fee: { amount: 30000 } })
    expect(read(v, null).international_view).toBe(true)
  }
})

test('one place decides it, the container hands the page its own address, and nothing names a university', () => {
  const s = fs.readFileSync('supabase/functions/coverage-sweep/ondemand.ts', 'utf8')
  expect(s.split('addressCarriesSuffix(').length - 1).toBe(2)
  expect(fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')).toContain('...readFields(text, j.mapping || {}, year, j.url || null, page)')
  const part = s.slice(s.indexOf('// CF-247 s2315'), s.indexOf('export function internationalView('))
  expect(part.length).toBeGreaterThan(500)
  expect(part).not.toMatch(/https?:\/\/|\.edu\b|-international|\/int\//)
})
