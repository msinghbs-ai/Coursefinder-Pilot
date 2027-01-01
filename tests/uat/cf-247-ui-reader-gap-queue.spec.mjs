// Guards: UI-ReaderGapQueue (Platform Admin 1 Jan 2027 20:14; READER-GAP-QUEUE-V743 section 4; COORD-S1 release 695): the grid shows the server's own states, causes and next steps for every institution and field, country by country; a half-read or malformed list is never shown; only the server's rank opens it.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { countryName, FIELDS, grid, loadReaders, readPage, STATES } from '../../src/ui-v1/StudySearchCoverage/readers.js'
import { mockAdmin } from './support/admin-mock.mjs'
import { mockCoverage, providerId } from './support/coverage-reasons-mock.mjs'

const AT = '2027-01-01T11:00:00Z', NAMES = Object.keys(FIELDS)
const cell = (n, country, institution, field, state, more = {}) => ({ country, provider_id: providerId(n), institution, institution_type: 'university', courses: 100 - n, field, state, queue: { works: 'done', no_setting: 'config', waits_for_review: 'review', not_published: 'closed' }[state] || 'build',
  cause: state === 'works' ? 'read' : 'sample cause ' + field, next_step: state === 'works' ? null : 'sample step ' + field, waiting: 7, pages: 12, switched_on: null, newest_draft: null, owner: null, claimed_at: null, since: null, last_read: state === 'works' ? AT : null, last_change: null, red: !['works', 'not_published', 'waits_for_review'].includes(state), ...more })
const ROWS = [
  ...NAMES.map((f) => cell(1, 'AU', 'Sample University North', f, f === 'fee' ? 'works' : f === 'start' ? 'waits_for_review' : f === 'campus' ? 'not_published' : 'no_setting', f === 'start' ? { owner: 'Lane A', claimed_at: '2026-12-28T23:00:00Z' } : {})),
  ...NAMES.map((f) => cell(3, 'NZ', 'Sample Institute East', f, 'no_setting')),
]
const answer = (rows, args) => ({ read_at: AT, cells: rows.length, total: rows.length, rows: rows.slice(args.offset, args.offset + args.limit) })
const open = async (page, { rank = 3, readers = (args) => answer(ROWS, args) } = {}) => {
  await mockAdmin(page, { rank })
  const calls = await mockCoverage(page, { readers })
  await page.goto('/#coverage')
  await expect(page.getByRole('button', { name: /Sample University North/ }).first()).toBeVisible()
  return calls
}
const box = (page) => page.locator('[data-missing-readers]')

test('a malformed line, a missing field and a list that moves between two pages are refused as a whole', async () => {
  expect(grid(readPage(answer(ROWS, { offset: 0, limit: 2000 })).rows).lines.map((l) => l.name)).toEqual(['Sample University North', 'Sample Institute East'])
  for (const wrong of [null, {}, { read_at: AT, cells: 1, total: 1, rows: [{}] }, answer([{ ...ROWS[0], red: null }], { offset: 0, limit: 9 }), answer([{ ...ROWS[0], waiting: -1 }], { offset: 0, limit: 9 })]) expect(() => readPage(wrong)).toThrow()
  expect(() => grid(readPage(answer(ROWS.slice(1), { offset: 0, limit: 2000 })).rows)).toThrow()
  const client = (f) => ({ rpc: (_, { p_args }) => ({ abortSignal: async () => ({ data: f(p_args) }) }) })
  const paged = (args) => answer(ROWS, { ...args, limit: 5 })
  expect((await loadReaders(client(paged))).lines).toHaveLength(2)
  let n = 0
  await expect(loadReaders(client((args) => ({ ...paged(args), total: ROWS.length + n++ })))).rejects.toThrow()
})

test('a country is named without a list in the code; every state has a name and a meaning', () => {
  expect(countryName('NZ', [])).toBe('New Zealand'); expect(countryName('XX', [{ iso: 'XX', name: 'Sample land' }])).toBe('Sample land')
  for (const s of Object.values(STATES)) { expect(s.label).toBeTruthy(); expect(s.meaning).toBeTruthy() }
  const src = ['readers.js', 'readers.jsx'].map((f) => fs.readFileSync('src/ui-v1/StudySearchCoverage/' + f, 'utf8')).join('\n')
  expect(src).not.toMatch(/'(AU|NZ|CA)'|Australia|Canada/); expect(src).not.toMatch(/\.(insert|update|delete|upsert)\(/)
})

test('browser: nothing is read until asked; the grid by country, its counts, and a cell with cause, courses, owner and next step', async ({ page }) => {
  const calls = await open(page)
  expect(calls.filter((c) => c.startsWith('readers'))).toEqual([])
  await box(page).getByRole('button', { name: 'Show the list' }).click()
  await expect(page.locator('[data-readers-count]')).toContainText('1 of 22 cells work at 2 institutions')
  await expect(page.locator('[data-readers-count]')).toContainText('20 open, 19 marked !')
  await expect(box(page).getByRole('rowheader', { name: /Australia/ })).toBeVisible(); await expect(box(page).getByRole('rowheader', { name: /New Zealand/ })).toBeVisible()
  await box(page).getByRole('button', { name: 'Sample University North, Start date: In review' }).click()
  const d = page.locator('[data-reader-cell]')
  await expect(d).toContainText('sample cause start'); await expect(d).toContainText('sample step start'); await expect(d).toContainText('Lane A · since 29 Dec, 10:00'); await expect(d.locator('div', { hasText: 'Courses without this value' })).toContainText('7')
  await page.getByRole('button', { name: 'Close' }).click()
  await box(page).getByLabel('Show cells').selectOption('works')
  await expect(box(page).locator('[data-state]')).toHaveCount(1); await expect(box(page).getByRole('rowheader', { name: /New Zealand/ })).toHaveCount(0)
})

test('browser: the page\'s country filter applies to the grid', async ({ page }) => {
  await open(page)
  await box(page).getByRole('button', { name: 'Show the list' }).click()
  await page.getByLabel('Country', { exact: true }).selectOption('AU')
  await expect(page.locator('[data-readers-count]')).toContainText('1 of 11 cells work at 1 institution')
})

test('browser: below the server\'s rank the list is not offered; refused or failed it says so and shows no cell', async ({ page }) => {
  await open(page, { readers: () => ({ status: 403, json: { code: '42501', message: 'x' } }) })
  await box(page).getByRole('button', { name: 'Show the list' }).click()
  await expect(box(page).getByRole('alert')).toHaveText('Your session does not have access to this list.')
  await expect(box(page).locator('[data-state]')).toHaveCount(0)
  const src = fs.readFileSync('src/ui-v1/StudySearchCoverage/index.jsx', 'utf8')
  expect(src).toContain('const READERS_RANK = 3'); expect(src).toContain('readers: Number(rank) >= READERS_RANK')
})

test('phone: the grid scrolls in its own box, not the page @responsive', async ({ page }) => {
  expect(page.viewportSize().width).toBeLessThan(500)
  await open(page)
  await box(page).getByRole('button', { name: 'Show the list' }).click()
  await expect(box(page).locator('[data-state]').first()).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(1)
})
