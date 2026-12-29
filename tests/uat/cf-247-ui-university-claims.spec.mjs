// Guards: UI-UniversityClaims (Platform Admin named approval, 30 Dec 2026, about 08:31; his words 21 Dec 20:28 "Your claim is not visible under coverage and completeness?"; COORD-S1 release 474): Coverage & completeness shows which lane works a university now, on which field and since when; no claim shows as "Nobody"; a failed read never shows "Nobody" or an old claim.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { claimText, readClaims, since } from '../../src/ui-v1/StudySearchCoverage/claims.js'
import { mockAdmin } from './support/admin-mock.mjs'
import { mockCoverage, providerId } from './support/coverage-reasons-mock.mjs'

const claim = (n, lane, field, claimed_at) => ({ provider_id: providerId(n), lane, field, claimed_at })
const open = async (page, claims) => {
  await mockAdmin(page, { rank: 3 })
  const calls = await mockCoverage(page, { claims })
  await page.goto('/#coverage')
  await expect(page.getByRole('button', { name: /Sample University North/ })).toBeVisible()
  return calls
}
const row = (page, name) => page.getByRole('row', { name })

test('the time is Melbourne time; the day is named when it is not today', () => {
  const now = new Date('2026-12-30T01:00:00Z')  // 12:00 in Melbourne
  expect(since('2026-12-29T22:02:00Z', now)).toBe('09:02')
  expect(since('2026-12-29T12:30:00Z', now)).toBe('29 Dec, 23:30')
  expect(claimText({ lane: 'Lane A', field: 'English', at: '2026-12-29T22:02:00Z' }, now)).toBe('Lane A · English · since 09:02')
})

test('claims are grouped by university, oldest first; a malformed list is refused as a whole', () => {
  const map = readClaims([claim(1, 'Lane B', 'Fees', '2026-12-29T23:00:00Z'), claim(1, 'Lane A', 'English', '2026-12-29T22:00:00Z')])
  expect(map.get(providerId(1)).map((c) => c.lane)).toEqual(['Lane A', 'Lane B'])
  expect(readClaims([]).size).toBe(0)
  for (const wrong of [null, {}, [{}], [claim(1, '', 'Fees', '2026-12-29T23:00:00Z')], [claim(1, 'Lane A', 'Fees', 'soon')], [{ ...claim(1, 'Lane A', 'Fees', '2026-12-29T23:00:00Z'), provider_id: 'x' }]]) expect(() => readClaims(wrong)).toThrow()
})

test('source: no lane name is written into the screen', () => {
  const src = ['claims.js', 'claims.jsx', 'dashboard.jsx', 'index.jsx'].map((f) => fs.readFileSync('src/ui-v1/StudySearchCoverage/' + f, 'utf8')).join('\n')
  for (const lane of ['S1-Uni', 'S3-Field', 'S1-Build', 'COORD']) expect(src.replace(/^\s*\/\/.*$/gm, '')).not.toContain(lane)
})

test('browser: a claimed university names the lane, field and time; an unclaimed one says Nobody; the details list every claim', async ({ page }) => {
  await open(page, [claim(1, 'Lane B', 'Fees', '2026-12-28T23:00:00Z'), claim(1, 'Lane A', 'English', '2026-12-27T22:00:00Z')])
  await expect(row(page, /Sample University North/).locator('[data-claim=open]')).toHaveText('Working now: Lane A · English · since 28 Dec, 09:00 · and 1 more')
  await expect(row(page, /Sample University South/).locator('[data-claim=none]')).toHaveText('Working now: Nobody')
  // read as written, not as a capital heading
  await expect(page.locator('[data-claim=open]')).toHaveCSS('text-transform', 'none')
  // the total row has no claim of its own
  await expect(page.locator('[data-claim]')).toHaveCount(2)
  await page.getByRole('button', { name: /Sample University North/ }).click()
  await expect(page.locator('[data-claims] li')).toHaveText(['Lane A · English · since 28 Dec, 09:00', 'Lane B · Fees · since 29 Dec, 10:00'])
})

test('browser: when the claims cannot be read, no university says Nobody and the coverage figures stay', async ({ page }) => {
  await open(page, { status: 500, json: { code: 'XX000', message: 'x' } })
  await expect(page.locator('[data-claim]')).toHaveCount(0)
  await expect(row(page, /Sample University South/)).toContainText('80')
  await page.getByRole('button', { name: /Sample University South/ }).click()
  await expect(page.locator('[data-claims-unread]')).toHaveText('Not available. The claims could not be read.')
})

test('phone: a long claim wraps inside its column and the page does not scroll sideways @responsive', async ({ page }) => {
  expect(page.viewportSize().width).toBeLessThan(500)
  await open(page, [claim(1, 'A lane with a rather long name', 'Academic entry requirements', '2026-12-28T23:00:00Z')])
  const box = row(page, /Sample University North/).getByRole('rowheader'), line = box.locator('[data-claim=open]')
  await expect(line).toBeVisible()
  const [outer, inner] = [await box.boundingBox(), await line.boundingBox()]
  expect(inner.x + inner.width).toBeLessThanOrEqual(outer.x + outer.width + 1)
  expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(1)
})
