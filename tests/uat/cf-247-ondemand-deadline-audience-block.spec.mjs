// Guards: CF-247 s2243 Deadline-JoinByAdmittedStart, release 427 §1(b). Only the international block may supply a closing date for an admitted start.
import { test, expect } from '@playwright/test'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { ENGLISH, DATE_FORMATS } from '../../cloudflare/reader-burst/test/c1/term-corpus.mjs'

test('a domestic block cannot supply or compete with the international deadline for the same start', async () => {
  const { central, term } = await loadOps()
  const layout = central.layoutOf([
    'audience_line=International applicants', 'stop=Domestic applicants',
    'block_heading={term} {year}', 'term=Term A', 'line_order=label_date',
    'separator=:', 'deadline_label=Applications close', 'start_label=Starts'
  ], DATE_FORMATS)
  const dates = (...lines) => central.centralDates(lines.join('\n'), layout, 2027, term.names(ENGLISH))
    .map(row => [row.start_date, row.deadline])
  const international = 'International applicants'
  const domestic = 'Domestic applicants'
  const block = day => ['Term A 2027', 'Applications close: ' + day + ' May 2027', 'Starts: 26 July 2027']
  const inside = dates(international, ...block(10), domestic)
  const outside = dates(international, 'See individual courses', domestic, ...block(31))
  const both = dates(international, ...block(10), domestic, ...block(31))
  const expected = [['2027-07-26', '2027-05-10']]
  expect(inside, 'international date within the configured block').toEqual(expected)
  expect.soft(outside, 'no international date before the stop heading').toEqual([])
  expect.soft(both, 'ignore the domestic date after the stop heading').toEqual(expected)
})
