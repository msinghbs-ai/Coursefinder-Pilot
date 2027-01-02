// Guards: CF-247 s2401 Loader-PageLists (engine test 5, way A): the general loader reads repeated entries of a page, data inside a page and site maps by settings alone; a page without entries or with a moved layout stops
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { readPageList, isPageList } from '../../supabase/functions/_shared/cf247-layer1-page-lists.ts'

const sql = readFileSync('supabase/migrations/20261217231122_cf247_s2401_loader_page_lists.sql', 'utf8').replace(/^\s*--.*$/gm, '')
const reader = readFileSync('supabase/functions/_shared/cf247-layer1-page-lists.ts', 'utf8')
const fn = readFileSync('supabase/functions/layer1-declarative-runner/index.ts', 'utf8')

test('entries with links: code from the address, title from the text; menus and an end tag left out do not matter', () => {
  const html = `<html><!-- <li class="x"><a href="/programs/NO/">No</a></li> --><nav><ul><li><a href="/about">About</a></ul></nav>
    <ul id="all"><li class="x first"><a href="/programs/ab12/?ref=1">Nursing &amp; Care</a><li class="x"><a href='https://school.test/programs/cd%2034/'>Welding <b>Level 2</b></a></ul><script>var a = '<li class="x">';</script></html>`
  const t = readPageList(html, 'html_list', { item: 'li.x', columns: { code: { at: 'a', take: '@href', part: 2 }, title: { at: 'a' } } })
  expect(t.headers).toEqual(['code', 'title'])
  expect(t.rows).toEqual([{ code: 'ab12', title: 'Nursing & Care' }, { code: 'cd 34', title: 'Welding Level 2' }])
})

test('cards with attributes, and a code printed after a dash, are read by other settings and the same code', () => {
  const cards = '<div class="card filter open" data-code="K1" data-title="Cook"><p>x</p></div><div class="card filter" data-code="K2"></div>'
  expect(readPageList(cards, 'html_list', { item: 'div.card.filter[data-code]', columns: { code: { take: '@data-code' }, title: { take: '@data-title' } } }).rows).toEqual([{ code: 'K1', title: 'Cook' }, { code: 'K2', title: null }])
  const printed = '<div class="program"><h3>Electrician</h3><small>Trade - T123 (one year)</small></div><div class="program"><h3>Baker</h3><small>soon</small></div>'
  expect(readPageList(printed, 'html_list', { item: '.program', columns: { code: { at: 'small', after: '- ', before: ' (' }, title: { at: 'h3' } } }).rows).toEqual([{ code: 'T123', title: 'Electrician' }, { code: null, title: 'Baker' }])
})

test('data inside a page: a script element, an attribute, or a text before it; nested names with a dot; brackets inside texts', () => {
  const data = { page: { items: [{ id: 7, title: { rendered: 'Arts &#8211; "one" ]}' }, tags: ['a'] }, { id: 8, title: { rendered: 'Science' } }] } }
  const want = [{ id: 7, 'title.rendered': 'Arts – "one" ]}' }, { id: 8, 'title.rendered': 'Science' }]
  const src = { rows_path: '$.page.items[*]' }
  expect(readPageList(`<script>var x=1</script><script type="application/json">${JSON.stringify(data)}</script>`, 'embedded_json', { ...src, script: 'script[type=application/json]' }).rows).toEqual(want)
  expect(readPageList(`<script>var before = {a:1}; window.LIST = ${JSON.stringify(data)}; go({});</script>`, 'embedded_json', { ...src, marker: 'window.LIST =' }).rows).toEqual(want)
  expect(readPageList(`<div id="app" data-list='${JSON.stringify({ page: { items: [{ id: 1, n: 'A' }] } })}'></div>`, 'embedded_json', { ...src, script: 'div[id=app]', attribute: 'data-list' }).rows).toEqual([{ id: 1, n: 'A' }])
})

test('a site map gives its addresses once each, with the pieces named', () => {
  const xml = '<?xml version="1.0"?><urlset><url><loc>https://a.test/courses/x1/cookery</loc></url><url><loc>https://a.test/news/1</loc></url><url><loc><![CDATA[https://a.test/courses/x2/law]]></loc></url><url><loc>https://a.test/courses/x1/cookery</loc></url></urlset>'
  const t = readPageList(xml, 'sitemap', { contains: '/courses/', columns: { code: { part: 2 } } })
  expect(t.headers).toEqual(['address', 'code'])
  expect(t.rows).toEqual([{ address: 'https://a.test/courses/x1/cookery', code: 'x1' }, { address: 'https://a.test/courses/x2/law', code: 'x2' }])
  expect(() => readPageList('<sitemapindex><sitemap><loc>https://a.test/1.xml</loc></sitemap></sitemapindex>', 'sitemap', {})).toThrow('list of site maps')
})

test('must stop: no entry, no data, a cut page, a path to nowhere, a place that is a pattern; a column that moved leaves the headers', () => {
  expect(() => readPageList('<p>Sorry, no courses</p>', 'html_list', { item: 'li.x', columns: { code: {} } })).toThrow('no entry')
  expect(() => readPageList('<li class="x"></li>', 'html_list', { item: 'li.x', columns: { code: {} } })).toThrow('no entry')
  expect(() => readPageList('<script type="a/b">{"a":[1', 'embedded_json', { script: 'script' })).toThrow('cut off')
  expect(() => readPageList('<script>{"a":{}}</script>', 'embedded_json', { script: 'script', rows_path: '$.a' })).toThrow('does not lead to a list')
  expect(() => readPageList('<p>x</p>', 'embedded_json', { marker: 'LIST' })).toThrow('was not found')
  expect(() => readPageList('<urlset></urlset>', 'sitemap', {})).toThrow('no address')
  expect(() => readPageList('<p>x</p>', 'html_list', { item: 'li a', columns: {} })).toThrow('not a place')
  expect(readPageList('<li class="x"><b>Title</b></li>', 'html_list', { item: 'li.x', columns: { code: { take: '@data-code' }, title: { at: 'b' } } }).headers).toEqual(['title'])
})

test('a broken or hostile page is read in bounded time', () => {
  const t0 = Date.now()
  readPageList('<li class="x">a' + '<div '.repeat(20000) + '<li class="x">'.repeat(20000), 'html_list', { item: 'li', columns: { t: {} } })
  readPageList('<div>'.repeat(50000) + '<li id="a">a</li>', 'html_list', { item: 'li', columns: { t: { take: '@id' } } })
  expect(Date.now() - t0).toBeLessThan(4000)
})

test('no pattern comes from a setting, and the check and the reader know the same forms', () => {
  expect(reader).not.toContain('new RegExp(')
  expect(reader).not.toMatch(/\b(eval|Function)\(|fetch\(/)
  for (const f of ['html_list', 'embedded_json', 'sitemap']) { expect(isPageList(f)).toBe(true); expect(sql).toContain(f); expect(fn).toContain(`${f}: "`) }
  expect(isPageList('json')).toBe(false)
  expect(fn).toContain('const VERSION = "1.3.0";')
  expect(sql).not.toMatch(/\b(drop|truncate|delete from|insert into|cron\.)\b/i)
  expect(sql).toContain('revoke all on function security.layer1_page_list_spec_errors_v1(jsonb) from public, anon, authenticated;')
})
