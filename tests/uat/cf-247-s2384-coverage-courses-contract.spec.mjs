// Guards: UI-CoverageToCourses (Platform Admin named approval, 1 Jan 2027 09:26; COORD-S1 release 670 section 2): every gap number of Coverage & completeness opens the list of its courses, whose total is that number; a course opens at the empty field of the one existing editor
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { canAdd, courseHref, fieldKey, reasonLabel, shownNumber } from '../../src/ui-v1/StudySearchCoverage/courses.js'
import { readReasons } from '../../src/ui-v1/StudySearchCoverage/reasons.js'
import { mockAdmin } from './support/admin-mock.mjs'
import * as F from './support/admin-fixtures.mjs'
import { coverageRows, mockCoverage, reasonRows } from './support/coverage-reasons-mock.mjs'

const SQL = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2384_coverage_courses.sql')), 'utf8')
const REASONS_SQL = fs.readFileSync('supabase/migrations/20261217230855_cf247_s2324_coverage_reads.sql', 'utf8')
const flat = (s) => s.replace(/--[^\n]*/g, '').replace(/\s+/g, ' ')
const NORTH = '11111111-1111-1111-1111-111111111111'

test('migration: the seven tests, the reasons and the withdrawn and waiting values are word for word those of the reasons read', () => {
  const mine = flat(SQL), theirs = flat(REASONS_SQL)
  const part = (from, to) => { const i = theirs.indexOf(from); expect(i, from).toBeGreaterThan(0); return theirs.slice(i, theirs.indexOf(to, i) + to.length) }
  for (const p of [part("array[nullif(btrim(c.description), '')", 'x.has_scholarship)] as has'), part('down as materialized (', "x.status='withdrawn' ), person"), part('select distinct r.entity_id as course_id', "r.entity_type='course'"),
    part("when h.course_id is not null or (l.outcome='held'", 'as why'), part('left join pipeline.field_check_ledger l', 'h.i=g.i'), part("where co.student_search_enabled", "p.lifecycle_status='active'")]) expect(mine).toContain(p)
})

test('migration: a read only, for the rank of the screen; no writer, nothing dropped, no provider or course named', () => {
  const body = flat(SQL)
  expect(body).toContain('v_rank < 3')
  expect(body.match(/create function/g)).toHaveLength(2)
  expect(body).toContain('from public, anon')
  expect(body).not.toMatch(/\b(insert into|update [a-z]+\.|delete from|drop |create or replace)/i)
})

test('the number on the screen is found for the same providers, field, count and reason; nothing is compared before the reasons are read', () => {
  const rows = coverageRows('coverage'), reasons = readReasons(reasonRows()), pick = { scope: 'international', providers: [NORTH], field: 'fees', count: 'missing', reason: null }
  expect(shownNumber(pick, rows, null)).toBe(80)
  expect(shownNumber({ ...pick, providers: null }, rows, null)).toBe(140)
  expect(shownNumber({ ...pick, count: 'priority_missing' }, rows, null)).toBe(80)
  expect(shownNumber({ ...pick, count: 'one_short' }, rows, null)).toBe(0)
  expect(shownNumber({ ...pick, reason: 'held' }, rows, null)).toBe(null)
  expect(shownNumber({ ...pick, reason: 'held' }, rows, reasons)).toBe(8)
  expect(['fees', 'intakes'].map((_, i) => fieldKey(i + 1, true))).toEqual(['fees', 'intakes'])
})

test('a course opens at the empty value of the existing editor; without the editing role, or for a scholarship, there is no edit button', () => {
  expect(courseHref('c1', 'fees')).toBe('#courses?id=c1&edit=tuition')
  expect(courseHref('c1', 'entry')).toBe('#courses?id=c1&edit=entry')
  expect(courseHref('c1', 'scholarships')).toBe('#courses?id=c1')
  expect(canAdd({ can_edit: true }, 'fees')).toBe(true)
  for (const list of [null, {}, { can_edit: false }, { can_edit: 'yes' }]) expect(canAdd(list, 'fees')).toBe(false)
  expect(canAdd({ can_edit: true }, 'scholarships')).toBe(false)
  expect(reasonLabel('not_published')).toBe('Not published')
  // the values the address may name are the editor's own rows
  const editor = fs.readFileSync('src/RecordEditor.jsx', 'utf8')
  for (const at of ['url', 'intakes', 'english', 'tuition', 'description']) expect(editor).toContain(`{...ed('${at}')}`)
  expect(editor).toContain('<div data-edit-row="entry"><CourseEntryRequirements')
  const list = fs.readFileSync('src/ui-v1/StudySearchCoverage/courseList.jsx', 'utf8') + fs.readFileSync('src/ui-v1/StudySearchCoverage/courses.js', 'utf8')
  expect([...list.matchAll(/rpc\('([a-z0-9_]+)'/g)].map((m) => m[1])).toEqual(['admin_coverage_courses_v1'])
})

// The list of sample courses as the server pages it. `gone`: courses whose value was added.
async function mockCourses(page, { total = 80, canEdit = true, gone = new Set(), asked = [] } = {}) {
  await page.route('**/rest/v1/rpc/admin_coverage_courses_v1', (route) => {
    const a = route.request().postDataJSON().p_args
    asked.push(a)
    const all = Array.from({ length: a.reason === 'held' ? 8 : total }, (_, i) => ({ course_id: `c${i + 1}`, course: `Bachelor of Sample ${String(i + 1).padStart(3, '0')}`, code: `00${100 + i}A`, provider_id: NORTH, provider: 'Sample University North',
      reason: a.reason || ['not_fetched', 'not_published'][i % 2], waits_for_person: false, page_stored: true, checked_at: '2026-12-30T01:00:00Z', check_again: i === 1, page_url: 'https://north.example/course', page_captured_at: '2026-12-29T01:00:00Z' }))
      .filter((c) => !gone.has(c.course_id) && (!a.find || (c.course + c.code).toLowerCase().includes(a.find.toLowerCase())))
    return route.fulfill({ json: { ...a, yr: 2027, total: all.length, can_edit: canEdit, items: all.slice(a.offset, a.offset + a.limit) } })
  })
  return asked
}
const open = async (page, options = {}, coverage = {}) => {
  await mockAdmin(page, { rank: 6 })
  const calls = await mockCoverage(page, coverage)
  const asked = await mockCourses(page, options)
  await page.goto('/#coverage')
  await expect(page.getByRole('button', { name: /Sample University North/ })).toBeVisible()
  return { calls, asked }
}
const list = (page) => page.locator('[data-course-list]')
const north = (page) => page.getByRole('row').filter({ hasText: 'Sample University North' })

test('browser: a missing number opens its courses; pages and search are the server’s; each line has code, reason and page; the editor link names the field', async ({ page }) => {
  const { asked } = await open(page)
  await page.getByRole('group', { name: 'Cell values' }).getByRole('button', { name: 'Missing', exact: true }).click()
  await north(page).getByRole('button', { name: /^80,/ }).click()
  await expect(list(page).locator('[data-list-total]')).toHaveText('80 courses')
  await expect(list(page).locator('[data-list-moved]')).toHaveCount(0)
  expect(asked[0]).toEqual({ scope: 'international', field: 'fees', count: 'missing', limit: 25, offset: 0, provider_ids: [NORTH] })
  const first = list(page).locator('[data-course-line]').first()
  await expect(first).toContainText('00100A')
  await expect(first).toContainText('Not found yet')
  await expect(first.getByRole('link', { name: 'Page checked' })).toHaveAttribute('href', 'https://north.example/course')
  await expect(first.locator('[data-add-value]')).toHaveAttribute('href', '#courses?id=c1&edit=tuition')
  await list(page).getByRole('button', { name: 'Next' }).click()
  await expect(list(page).locator('[data-course-line]').first()).toContainText('Sample 026')
  await list(page).getByLabel('Find a course').fill('Sample 003')
  await expect(list(page).locator('[data-course-line]')).toHaveCount(1)
  expect(asked.at(-1)).toMatchObject({ find: 'Sample 003', offset: 0 })
  await page.screenshot({ path: 'uat-artifacts/s2384-desktop-list.png' })
})

test('browser: a reason’s number opens the courses of that reason, from the table and from a provider’s details', async ({ page }) => {
  const { asked } = await open(page)
  await page.getByRole('button', { name: 'Why missing', exact: true }).click()
  await page.getByRole('group', { name: 'Reason' }).getByRole('button', { name: /Held for a check/ }).click()
  await north(page).getByRole('button', { name: /^8,/ }).first().click()
  await expect(list(page).locator('[data-list-total]')).toHaveText('8 courses')
  await expect(list(page).getByLabel('Reason')).toHaveValue('held')
  await page.getByRole('button', { name: 'Close' }).click()
  await page.getByRole('button', { name: /Sample University North · View provider details/ }).click()
  await page.locator('[data-why-table]').getByRole('row').filter({ hasText: 'Fees' }).getByRole('button').first().click()
  await expect(list(page).locator('[data-list-total]')).toHaveText('80 courses')
  expect(asked.at(-1)).toMatchObject({ field: 'fees', count: 'missing', provider_ids: [NORTH] })
})

test('browser: a value added in the course’s tab takes the course off the list, and the numbers are read again', async ({ page }) => {
  const gone = new Set()
  const { calls } = await open(page, { gone })
  await page.getByRole('group', { name: 'Cell values' }).getByRole('button', { name: 'Missing', exact: true }).click()
  await north(page).getByRole('button', { name: /^80,/ }).click()
  await expect(list(page).locator('[data-course-line="c1"]')).toBeVisible()
  const before = calls.filter((c) => c === 'coverage').length
  gone.add('c1')
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
  await expect(list(page).locator('[data-course-line="c1"]')).toHaveCount(0)
  await expect(list(page).locator('[data-list-total]')).toHaveText('79 courses')
  // the sample coverage still says 80: the screen says so, and has read the numbers again once
  await expect(list(page).locator('[data-list-moved]')).toContainText('it says 80 and the list has 79')
  expect(calls.filter((c) => c === 'coverage')).toHaveLength(before + 1)
})

test('browser: without the editing role the list has no edit button; a list that cannot be read says so', async ({ page }) => {
  await open(page, { canEdit: false })
  await page.getByRole('group', { name: 'Cell values' }).getByRole('button', { name: 'Missing', exact: true }).click()
  await north(page).getByRole('button', { name: /^80,/ }).click()
  await expect(list(page).locator('[data-course-line]')).toHaveCount(25)
  await expect(list(page).locator('[data-add-value]')).toHaveCount(0)
  await page.route('**/rest/v1/rpc/admin_coverage_courses_v1', (route) => route.fulfill({ status: 403, json: { code: '42501', message: 'no' } }))
  await list(page).getByRole('button', { name: 'Next' }).click()
  await expect(list(page).getByRole('alert')).toContainText('does not have access')
})

test('browser: the address of Coverage opens the course with that value’s editor open; a person who cannot edit sees the value and no editor', async ({ page }) => {
  for (const canEdit of [true, false]) {
    await mockAdmin(page, { rank: 6 })
    await page.route('**/rest/v1/rpc/admin_course_edit_read', (route) => route.fulfill({ json: { ...F.courseEdit, can_edit: canEdit, course: { ...F.courseEdit.course, lifecycle_status: 'active' } } }))
    await page.goto('about:blank')
    await page.goto('/#courses?id=0b1fb6d4-c02f-47c7-98d0-9f0d57240fd5&edit=description')
    const row = page.locator('[data-edit-row="description"]')
    await expect(row).toBeInViewport()
    await expect(row.locator('textarea')).toHaveCount(canEdit ? 1 : 0)
    await expect(page.locator('[data-edit-row="english"] input')).toHaveCount(0)
  }
})

test('browser: 412 px: a number opens its courses and nothing overflows @responsive', async ({ page }) => {
  expect(page.viewportSize().width).toBe(412)
  await open(page)
  await page.getByRole('button', { name: /Sample University North · View provider details/ }).click()
  await page.locator('dialog').getByRole('row').filter({ hasText: 'Fees' }).first().getByRole('button').first().click()
  await expect(list(page).locator('[data-list-total]')).toHaveText('80 courses')
  const fits = await page.evaluate(() => { const b = document.querySelector('[data-course-list]').parentElement; return b.scrollWidth <= b.clientWidth + 1 && document.documentElement.scrollWidth <= window.innerWidth + 1 })
  expect(fits).toBe(true)
  const box = await list(page).locator('[data-add-value]').first().boundingBox()
  expect(box.height).toBeGreaterThanOrEqual(44)
  await page.screenshot({ path: 'uat-artifacts/s2384-phone-list.png' })
})
