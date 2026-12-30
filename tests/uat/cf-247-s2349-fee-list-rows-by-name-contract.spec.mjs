// Guards: CF-247 s2349 FeeSchedule-RegisterWithoutCricos, part (b) (COORD-S1 release 573 section 5): the worker reads a fee list whose rows carry the course's name and no code, under the one year
// column its registration names; every doubt is held with its reason, and every other list is read as before.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { readTitleRows, titleYearContext } from '../../supabase/functions/fee-schedule-etl/title-rows.ts'
import { applyChunks } from '../../supabase/functions/fee-schedule-etl/apply-chunks.ts'

const row = (...c) => '<tr>' + c.map((x) => `<td>${x}</td>`).join('') + '</tr>', table = (...r) => '<table>' + r.join('') + '</table>'
const HEAD = row('Course', '2026 Fees', '2027 Fees')
const read = (html, column = '2027 Fees') => readTitleRows({ html, column, cells: [/^\$\s?\d{1,3}(,\d{3})+$/], range: [1000, 200000], exclude: [/not offered/i] })

test('a row is its name and the amount of the named year, and its quote is the whole printed row', () => {
  const r = read(table(HEAD, row('Bachelor of One (BOne)', '$41,910', '$44,006'), row('Bachelor of Two &amp; More', '$38,252', '$40,165')))
  expect(r.rows).toEqual([{ course_cricos: '', title: 'Bachelor of One (BOne)', amount: 44006, raw: 'Bachelor of One (BOne) $41,910 $44,006' }, { course_cricos: '', title: 'Bachelor of Two & More', amount: 40165, raw: 'Bachelor of Two & More $38,252 $40,165' }])
  expect(r.held).toEqual([]); expect(r.tables).toBe(1); expect(r.heading).toBe('Course 2026 Fees 2027 Fees')
  expect(read(table(HEAD, row('Bachelor of One', '$41,910', '$44,006')), '2026 Fees').rows[0].amount).toBe(41910)
})

for (const [name, html, reason] of [
  ['a range', table(HEAD, row('A', '$32,400 - $42,230', '$34,020 - $44,342')), 'AMOUNT_UNREAD'], ['an empty cell', table(HEAD, row('A', '$41,910', '')), 'AMOUNT_UNREAD'],
  ['words beside the amount', table(HEAD, row('A', '$41,910', '$94,605 (240 points)')), 'AMOUNT_UNREAD'], ['a missing cell', table(HEAD, row('A', '$44,006')), 'ROW_CELLS_DIFFER_FROM_HEADER'],
  ['the year in two columns', table(row('Course', '2027 Fees short', '2027 Fees long'), row('A', '$41,910', '$44,006')), 'YEAR_COLUMN_NOT_ONE'], ['an amount out of range', table(HEAD, row('A', '$100,000', '$900,000')), 'AMOUNT_OUT_OF_RANGE'],
  ['a name the university sets aside', table(HEAD, row('A, not offered', '$41,910', '$44,006')), 'TITLE_EXCLUDED'],
  ['a name on two rows', table(HEAD, row('Music', '$41,910', '$44,006')) + table(HEAD, row('Music', '$31,910', '$34,006')), 'NAME_ON_TWO_ROWS'],
]) test('held with its reason: ' + name, () => {
  const r = read(html); expect(r.rows).toEqual([]); expect(r.held.map((h) => h.reason)).toEqual([reason])
})

test('a table that does not print the named column is not read at all', () => {
  const r = read(table(row('Course', 'Home fees'), row('A', '$9,000'))); expect(r).toEqual({ rows: [], held: [], tables: 0, heading: null })
})

test('the receipt cites the line that names the international audience, the fee and the period, then the heading; nothing less proves it', () => {
  const ok = { lines: ['Menu', 'International students', 'The annual tuition fees an international student pays for one year.'], heading: 'Course 2026 Fees 2027 Fees', year: 2027, period: /\b(annual|per year)\b/i, audience: [], other: [/\bdomestic\b/i] }
  expect(titleYearContext(ok)).toBe('The annual tuition fees an international student pays for one year.\nCourse 2026 Fees 2027 Fees')
  for (const x of [{ heading: null }, { heading: 'Course 2026 Fees' }, { heading: 'Domestic 2026 Fees 2027 Fees' }, { period: null }, { lines: ['International tuition fees'] }, { lines: ['Annual tuition fees'] },
    { lines: ['Annual tuition fees for international students in 2026'] }, { lines: ['Annual tuition fees for domestic and international students'] }]) expect(titleYearContext({ ...ok, ...x }), JSON.stringify(x)).toBe(null)
  expect(titleYearContext({ ...ok, lines: ['Annual fees, students on a visa'], audience: [/on a visa/i] })).toContain('on a visa')
})

test('the list is written in parts, a row by name its own key, and every other list as before', () => {
  const rows = ['b', 'a', 'c'].map((title) => ({ course_cricos: '', title }))
  expect(applyChunks(rows, 2, (x) => x.title).map((c) => c.length)).toEqual([2, 1]); expect(applyChunks(rows, 2).length).toBe(1)
  const w = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
  for (const k of ['!retainedOnly || !capture ? "not_a_stored_copy_read"', '"split_block_configured" : null', 'named ? applyChunks(rowsOut, chunkRows, (x) => x.title) : applyChunks(rowsOut, chunkRows)']) expect(w).toContain(k)
  expect(w).not.toContain('`layer2/AU/fee-schedules/'); expect(w.match(/layer2\/\$\{sc\.country \?\? "AU"\}\/fee-schedules\//g)?.length).toBe(3)
})
