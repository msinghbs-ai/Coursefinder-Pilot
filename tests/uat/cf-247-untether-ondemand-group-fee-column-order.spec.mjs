// Guards: release 416 §1, FeeSchedule-GroupRow. A whole-course total must belong to the column printed for the registered length, even after a repeated heading.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { transformSync } from 'esbuild'

const loadReader = name => import('data:text/javascript;base64,' + Buffer.from(transformSync(
  fs.readFileSync('supabase/functions/fee-schedule-etl/' + name + '.ts', 'utf8'),
  { loader: 'ts', format: 'esm' }
).code).toString('base64'))
const { htmlRowsWithHeads } = await loadReader('html-rows')
const { readGroupRows } = await loadReader('group-rows')

const heading = '<tr><th>Group</th><th>Long</th><th>Short</th></tr>'
const reversed = '<tr><th>Group</th><th>Short</th><th>Long</th></tr>'
const first = '<tr><td>North</td><td>$210,000</td><td>$105,000</td></tr>'
const second = '<tr><td>South</td><td>$110,000</td><td>$220,000</td></tr>'

function read(html) {
  const { rows, heads } = htmlRowsWithHeads(html, /^Group\b/i, false)
  return readGroupRows({ rows, heads, codes: ['111111A', '222222B'], cells: [/^\$\d{3},\d{3}$/],
    range: [1000, 900000], rules: {
      rowCodes: new Map([['111111A', 'North'], ['222222B', 'South']]),
      columns: [{ weeks: 208, rx: /^Long$/, entry: '208=^Long$' },
                { weeks: 104, rx: /^Short$/, entry: '104=^Short$' }]
    } })
}

function columns(result, code) {
  return result.rows.filter(r => r.course_cricos === code)
    .map(r => [r.group_weeks, r.group_column, r.group_cell, r.amount]).sort((a, b) => a[0] - b[0])
}
const north = [[104, 'Short', 3, 105000], [208, 'Long', 2, 210000]]
const south = [[104, 'Short', 2, 110000], [208, 'Long', 3, 220000]]

test('two tables may put the same lengths in opposite orders', () => {
  const result = read('<table>' + heading + first + '</table><table>' + reversed + second + '</table>')
  expect(columns(result, '111111A')).toEqual(north)
  expect(columns(result, '222222B')).toEqual(south)
  expect(result.held).toEqual([])
})

test('a second heading in one table must never inherit the first column order', () => {
  const result = read('<table>' + heading + first + reversed + second + '</table>')
  expect(columns(result, '111111A')).toEqual(north)
  const actual = columns(result, '222222B')
  if (actual.length === 0) {
    expect(result.held.some(h => h.codes.includes('222222B') && h.reason.trim().length > 0)).toBe(true)
  } else {
    expect(actual).toEqual(south)
  }
})
