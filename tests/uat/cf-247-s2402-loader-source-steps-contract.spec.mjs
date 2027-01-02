// Guards: CF-247 s2402 Loader-SourceSteps (engine test 5, way A): the general loader reads a list page by page, opens the page of each entry and sends a question to a form, by settings alone; a list over its limit, off its host or behind a refusal is stopped, never loaded in part
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { collect, stepsOf } from '../../supabase/functions/_shared/cf247-layer1-steps.ts'
import { readPageList } from '../../supabase/functions/_shared/cf247-layer1-page-lists.ts'

const sql = readFileSync('supabase/migrations/20261217231123_cf247_s2402_loader_source_steps.sql', 'utf8').replace(/^\s*--.*$/gm, '')
const fn = readFileSync('supabase/functions/layer1-declarative-runner/index.ts', 'utf8')
const LIMITS = { maxPages: 20, pauseMs: 500, dryPages: 2, maxBytes: 1e6 }
const readTable = (bytes, format, source, max) => {
  const text = new TextDecoder().decode(bytes)
  const t = format === 'json' ? { headers: ['id'], rows: JSON.parse(text) } : readPageList(text, format, source, max)
  return { ...t, arrays: [], bytes }
}
function site(pages, robots = '') {
  const calls = [], waits = []
  const ask = async (url, init) => {
    if (url.endsWith('/robots.txt')) return typeof robots === 'number' ? { status: robots, url, bytes: new Uint8Array() } : { status: 200, url, bytes: new TextEncoder().encode(robots) }
    calls.push(init.method === 'POST' ? `${url} ${init.body}` : url)
    const p = pages(url, init)
    return typeof p === 'number' ? { status: p, url, bytes: new Uint8Array() } : { status: 200, url: p.url || url, bytes: new TextEncoder().encode(p.text ?? p) }
  }
  return { calls, waits, tools: { readTable, ask, wait: async (ms) => { waits.push(ms) } } }
}
const START = 'https://school.test/list?type=full'
const spec = (steps) => ({ format: 'html_list', source: { item: 'li', columns: { title: { at: 'a' }, link: { at: 'a', take: '@href' } }, steps } })
const li = (...n) => n.map((x) => `<li><a href="/p/${x}">Course ${x}</a></li>`).join('')

test('counted pages end at the first one that brings nothing new, whether it is empty, a repeat or not there', async () => {
  for (const last of ['<p>none</p>', li(3), 404]) {
    const s = site((u) => ({ 0: li(1, 2), 1: li(3) })[new URL(u).searchParams.get('page')] ?? last)
    const w = await collect(spec({ pages: { param: 'page', from: 0 } }), START, LIMITS, s.tools)
    expect(w.rows.map((r) => r.title)).toEqual(['Course 1', 'Course 2', 'Course 3'])
    expect(s.calls[0]).toBe('https://school.test/list?type=full&page=0')
    expect(s.calls).toHaveLength(3); expect(s.waits).toEqual([500, 500])
  }
})

test('letters sent to a form: an empty letter in the middle does not end the list; the letter stands in the body', async () => {
  const s = site((u, i) => ({ 'do=list&l=A': li(1), 'do=list&l=C%26D': li(2) })[i.body] ?? '<p>nothing</p>')
  const w = await collect(spec({ request: { method: 'POST', body: 'do=list&l={page}' }, pages: { values: ['A', 'B', 'C&D'] } }), START, LIMITS, s.tools)
  expect(w.rows).toHaveLength(2); expect(s.calls).toHaveLength(3)
})

test('the page of each entry gives the values the list leaves out; one that is gone leaves them empty', async () => {
  const s = site((u) => u.endsWith('/p/1') ? '<main><b class="code">T-1</b></main>' : u.endsWith('/p/2') ? 404 : li(1, 2))
  const w = await collect(spec({ detail: { address: 'link', format: 'html_list', source: { item: 'main', columns: { code: { at: '.code' } } } } }), START, LIMITS, s.tools)
  expect(w.headers).toEqual(['title', 'link', 'detail.code'])
  expect(w.rows.map((r) => r['detail.code'] ?? null)).toEqual(['T-1', null])
  const again = await collect(spec({ detail: { address: 'link', format: 'html_list', source: { item: 'main', columns: { code: { at: '.code' } } } } }), START, LIMITS, site((u) => u.endsWith('/p/1') ? '<main><b class="code">T-1</b></main>' : u.endsWith('/p/2') ? 404 : li(1, 2)).tools)
  expect(new TextDecoder().decode(again.bytes)).toBe(new TextDecoder().decode(w.bytes))
})

test('must stop: more pages than the limit, with or without entries\' pages; nothing is given back in part', async () => {
  let n = 0
  await expect(collect(spec({ pages: { param: 'page' } }), START, LIMITS, site(() => li(++n)).tools)).rejects.toThrow('more pages than the limit of 20')
  await expect(collect(spec({ pages: { param: 'page', from: 1, to: 30 } }), START, LIMITS, site((u) => li(u.length + Math.random())).tools)).rejects.toThrow('more pages than the limit')
  await expect(collect(spec({ detail: { address: 'link', format: 'html_list' } }), START, LIMITS, site(() => li(...Array.from({ length: 20 }, (_, i) => i))).tools)).rejects.toThrow('its 20 entries need more pages')
})

test('must stop: a refusal, a challenge, robots.txt, another host, an http address, an empty first page', async () => {
  const one = spec({ pages: { param: 'page', from: 1, to: 2 } })
  await expect(collect(one, START, LIMITS, site(() => 403).tools)).rejects.toThrow('HTTP 403')
  await expect(collect(one, START, LIMITS, site(() => '<script src="https://challenges.cloudflare.com/x"></script>').tools)).rejects.toThrow('challenge')
  await expect(collect(one, START, LIMITS, site(() => li(1), 'User-agent: *\nDisallow: /list').tools)).rejects.toThrow('robots.txt does not allow')
  await expect(collect(one, START, LIMITS, site(() => li(1), 403).tools)).rejects.toThrow('refuses its robots.txt')
  await expect(collect(one, START, LIMITS, site(() => ({ text: li(1), url: 'https://elsewhere.test/' })).tools)).rejects.toThrow('another host')
  await expect(collect(spec({ detail: { address: 'link', format: 'html_list' } }), START, LIMITS, site(() => '<li><a href="https://elsewhere.test/1">A</a></li>').tools)).rejects.toThrow('another host')
  await expect(collect(one, 'http://school.test/list', LIMITS, site(() => li(1)).tools)).rejects.toThrow('https')
  await expect(collect(spec({ pages: { param: 'page' } }), START, LIMITS, site(() => '<p>x</p>').tools)).rejects.toThrow('no entry')
})

test('the delay a site asks for goes first; one that no run can keep stops', async () => {
  const two = spec({ pages: { param: 'page', from: 1, to: 2 } }), s = site((u) => li(u.slice(-1)), 'User-agent: *\nCrawl-delay: 3')
  await collect(two, START, LIMITS, s.tools); expect(s.waits).toEqual([3000])
  await expect(collect(two, START, LIMITS, site(() => li(1), 'User-agent: *\nCrawl-delay: 60').tools)).rejects.toThrow('longer pause')
})

test('a trial opens a few pages only and keeps the entries it opened', async () => {
  const s = site((u) => u.includes('/p/') ? '<main><b class="code">T</b></main>' : li(1, 2, 3, 4))
  const w = await collect(spec({ pages: { param: 'page' }, detail: { address: 'link', format: 'html_list', source: { item: 'main', columns: { code: { at: '.code' } } } } }), START, LIMITS, s.tools, { trial: true, maxRows: 100 })
  expect(w.rows).toHaveLength(2); expect(s.calls).toHaveLength(4)
})

test('the limits are settings; a source without steps is read as before', () => {
  for (const k of ['layer1.steps_max_pages', 'layer1.steps_pause_ms', 'layer1.steps_dry_run_pages']) { expect(sql).toContain(`'${k}'`); expect(fn).toContain(`n("${k}"`) }
  expect(stepsOf({ source: {} })).toBeNull(); expect(stepsOf(null)).toBeNull()
  expect(fn).toContain('const table = walked || readTable(bytes, spec.format, spec.source || {});')
  expect(fn).toContain('const VERSION = "1.4.0";')
  expect(sql).not.toMatch(/\b(drop|truncate|delete from|cron\.)\b/i)
  expect(sql).toContain('revoke all on function security.layer1_steps_spec_errors_v1(jsonb) from public, anon, authenticated;')
})
