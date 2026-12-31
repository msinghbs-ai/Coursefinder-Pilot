// Guards: UI-CompletenessReasons (Platform Admin named approval, 30 Dec 2026, about 08:31; his words 29 Dec 21:01; COORD-S1 release 474): Coverage & completeness shows every missing value under one recorded reason; the four reasons add up to the missing total or no figure is shown; nothing recorded reads as not found yet, never as not published; the reasons are read from the server only when they are asked for.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { REASONS, matchReasons, readReasons, reasonColumns, totalReasons } from '../../src/ui-v1/StudySearchCoverage/reasons.js'
import { csv } from '../../src/ui-v1/StudySearchCoverage/coverage.js'
import { mockAdmin } from './support/admin-mock.mjs'
import { coverageRows, mockCoverage, reasonRows } from './support/coverage-reasons-mock.mjs'

const rows = () => coverageRows('coverage')
const open = async (page, options) => {
  await mockAdmin(page, { rank: 6 })
  const calls = await mockCoverage(page, options)
  await page.goto('/#coverage')
  await expect(page.getByRole('heading', { name: 'Course coverage' })).toBeVisible()
  await expect(page.getByRole('button', { name: /Sample University North/ })).toBeVisible()
  return calls
}
const strip = (page) => page.locator('[data-why-missing]')

test('the four reasons are the approved ones and add up to missing for every provider and field', () => {
  expect(REASONS.map((r) => r.label)).toEqual(['Not published', 'Not found yet', 'Held for a check', 'Wrong and withdrawn'])
  const reasons = readReasons(reasonRows())
  expect(matchReasons(rows(), reasons)).toBe(true)
  const total = totalReasons(reasons, rows().filter((r) => r.scope === 'international'))
  for (let i = 0; i < 7; i++) expect(REASONS.reduce((n, r) => n + total[r.key][i], 0)).toBe(total.missing[i])
  // a value with no recorded outcome is explained as not found yet, and never as not published
  expect(REASONS[1].meaning).toContain('no recorded outcome')
  expect(REASONS[0].meaning).not.toContain('no recorded outcome')
})

test('reasons that do not add up, are short, repeated, or claim more than their part are refused as a whole', () => {
  const broken = (change) => { const r = reasonRows(); change(r); return () => readReasons(r) }
  expect(broken((r) => { r[0].held[2] += 1 })).toThrow()
  expect(broken((r) => { r[1].missing.pop() })).toThrow()
  expect(broken((r) => { r[1].provider_id = r[0].provider_id; r[1].scope = r[0].scope })).toThrow()
  expect(broken((r) => { r[0].not_published_check_again[2] = r[0].not_published[2] + 1 })).toThrow()
  expect(broken((r) => { r[0].not_fetched_page_stored[2] = r[0].not_fetched[2] + 1 })).toThrow()
  expect(broken((r) => { r.pop() })).toThrow()
  // "not published" counted for a field that nobody records it for
  expect(broken((r) => { r[0].not_published[1] = 1; r[0].not_fetched[1] -= 1 })).toThrow()
  expect(broken((r) => { delete r[0].not_published_recorded })).toThrow()
  expect(() => readReasons([])).toThrow()
  // the reasons of another moment do not match the missing totals on the screen
  const moved = rows(); moved[0].filled = [...moved[0].filled]; moved[0].filled[2] += 1
  expect(matchReasons(moved, readReasons(reasonRows()))).toBe(false)
})

test('CSV: the reasons are added only when they are on the screen', () => {
  const series = ['description', 'official_link', 'fees', 'intakes', 'academic_entry', 'english', 'scholarships']
  const ready = rows().map((r) => ({ ...r, readers: null }))
  const plain = csv(ready).split('\r\n'), full = csv(ready, readReasons(reasonRows())).split('\r\n')
  expect(plain[0]).not.toContain('not_published')
  expect(full[0].startsWith(plain[0])).toBe(true)
  expect(full[0].split(',').length - plain[0].split(',').length).toBe(reasonColumns(series).length)
  expect(full[1].split(',').length).toBe(full[0].split(',').length)
})

test('source: the screen counts nothing itself; one read with no provider, course or reason list sent', () => {
  const src = fs.readFileSync('src/ui-v1/StudySearchCoverage/reasons.js', 'utf8')
  expect(src).toContain("client.rpc('admin_coverage_reasons_v1')")
  for (const code of ['READER_NO', 'absent_on_page', 'field_check_ledger', 'evidence_pending']) expect(src).not.toContain(code)
})

test('browser: opening the page does not read the reasons; Why missing does, and the cards choose the reason', async ({ page }) => {
  const calls = await open(page)
  expect(calls.filter((c) => c === 'reasons')).toEqual([])
  await page.getByRole('button', { name: 'Why missing', exact: true }).click()
  const cards = strip(page).getByRole('group', { name: 'Reason' }).getByRole('button')
  await expect(cards).toHaveCount(4)
  expect(calls.filter((c) => c === 'reasons')).toHaveLength(1)
  // opens on the reason that is ours to close
  await expect(cards.filter({ hasText: 'Not found yet' })).toHaveAttribute('aria-pressed', 'true')
  await expect(strip(page)).toContainText('have no page stored')
  // fees, provider South: 60 missing = 15 not published, 6 held, 39 not found yet
  const south = page.getByRole('row', { name: /Sample University South/ }).getByRole('cell'), fees = south.nth(3)
  await expect(fees).toHaveText('39')
  await expect(fees.locator('[title]')).toHaveAttribute('title', /60 missing · 15 not published · 39 not found yet · 6 held for a check · 0 wrong and withdrawn/)
  await cards.filter({ hasText: 'Not published' }).click()
  await expect(fees).toHaveText('15')
  await expect(strip(page)).toContainText(/to check again, because a newer copy of the page is stored: .*Academic entry \d+/)
  // S1-Acceptance, 30 Dec 2026, 20:31: a page can be stored although nothing was found, so the stored pages stand beside the total
  await expect(cards.filter({ hasText: 'Not found yet' })).toContainText('with a page stored')
  await expect(cards.filter({ hasText: 'Not published' })).toContainText('to check again')
  // a field nobody records this for shows a dash, never a 0 that was not measured
  await expect(south.nth(2)).toHaveText('—')
  await expect(strip(page)).toContainText('Not recorded yet for Official link, Scholarships')
  // the priority three have no reasons of their own
  await page.getByLabel('Field group').selectOption('three')
  await expect(page.getByRole('button', { name: 'Why missing', exact: true })).toHaveCount(0)
  await expect(strip(page)).toHaveCount(0)
})

test('browser: a provider\'s details show the seven fields with the four reasons beside the missing total', async ({ page }) => {
  await open(page)
  await page.getByRole('button', { name: /Sample University South/ }).click()
  const table = page.locator('[data-why-table]')
  await expect(table.getByRole('row')).toHaveCount(8)
  await expect(table.getByRole('row', { name: /^Fees/ })).toContainText('60')
  await expect(page.getByText('The four reasons add up to Missing.')).toBeVisible()
})

test('browser: a count that moved between the two reads is read again once; if it still differs, no figure is shown', async ({ page }) => {
  const moved = () => { const r = reasonRows(); r.forEach((x) => { x.missing[2] += 1; x.not_fetched[2] += 1 }); return r }
  const calls = await open(page, { reasons: (n) => (n === 1 ? moved() : reasonRows()) })
  await page.getByRole('button', { name: 'Why missing', exact: true }).click()
  await expect(strip(page).getByRole('button', { name: /Not published/ })).toBeVisible()
  expect(calls.filter((c) => c === 'reasons')).toHaveLength(2)
  await page.unrouteAll({ behavior: 'ignoreErrors' })
  await page.goto('about:blank')
  await open(page, { reasons: moved })
  await page.getByRole('button', { name: 'Why missing', exact: true }).click()
  await expect(strip(page)).toContainText('they no longer match the missing totals')
  await expect(page.getByRole('row', { name: /Sample University South/ }).getByRole('cell').nth(3)).toHaveText('—')
})

test('browser: a failed read says so and can be tried again; the missing totals stay', async ({ page }) => {
  await open(page, { reasons: (n) => (n === 1 ? { status: 500, json: { code: 'XX000', message: 'x' } } : reasonRows()) })
  await page.getByRole('button', { name: 'Why missing', exact: true }).click()
  await expect(strip(page)).toContainText('The reasons could not be read')
  await strip(page).getByRole('button', { name: 'Try again' }).click()
  await expect(strip(page).getByRole('button', { name: /Not published/ })).toBeVisible()
})

test('phone: the four reasons fit two by two and the page does not scroll sideways @responsive', async ({ page }) => {
  expect(page.viewportSize().width).toBeLessThan(500)
  await open(page)
  await page.getByRole('button', { name: 'Why missing', exact: true }).click()
  const cards = strip(page).getByRole('group', { name: 'Reason' }).getByRole('button')
  await expect(cards).toHaveCount(4)
  const boxes = await cards.evaluateAll((all) => all.map((b) => b.getBoundingClientRect().toJSON()))
  expect(boxes[0].y).toBeCloseTo(boxes[1].y, 0)
  expect(boxes[2].y).toBeGreaterThan(boxes[0].y)
  for (const b of boxes) expect(b.height).toBeGreaterThanOrEqual(44)
  expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(1)
})
