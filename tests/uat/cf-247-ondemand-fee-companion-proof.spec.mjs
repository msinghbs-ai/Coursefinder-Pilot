// Guards: CF-247 release 261 §2 and release 271 §4. Stored fee schedules need audience proof for this list and an unambiguous printed year.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

function helpers() {
  const src = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
  const start = src.indexOf('function htmlTextLines')
  const end = src.indexOf('// PR-B B1 (CF-247', start)
  const codeCell = src.match(/^const CODE_CELL = .+$/m)?.[0]
  expect(start).toBeGreaterThan(-1)
  expect(end).toBeGreaterThan(start)
  expect(codeCell).toBeTruthy()
  const ts = codeCell + '\n' + src.slice(start, end).replace(/export function/g, 'function')
  const { code } = transformSync(ts, { loader: 'ts' })
  return new Function(code + '\nreturn { htmlTextLines, audienceCompanionCheck, retainedScheduleYearContext }')()
}

const quote = 'Tuition fees for international students'
const listUrl = 'https://college.example/files/fees.pdf'
const companionUrl = 'https://college.example/study/fees.html'
const doc = [/\binternational students\b/i]
const other = [/\bdomestic\b/i]
const heading = 'Course Fees_2027 per year'
function check(h, text, href) {
  const html = '<p>' + text + ' <a href="' + href + '">Download</a></p>'
  return h.audienceCompanionCheck({
    quote, companionLines: h.htmlTextLines(html), companionHtml: html, companionUrl,
    listUrl, listTitle: 'Example annual schedule', feeYear: 2027,
    listLines: ['Course fees 2027 per year'], documentAudience: doc, otherAudience: other
  })
}

test('a shortened audience quote cannot hide a conflicting year or a domestic restriction on the same line', () => {
  const h = helpers()
  expect(check(h, quote, listUrl).ok).toBe(true)
  expect.soft(check(h, quote + ' in 2028', listUrl).ok).toBe(false)
  expect.soft(check(h, quote + ' and domestic students', listUrl).ok).toBe(false)
})

test('a relative link must identify the list from the stored linking page', () => {
  const h = helpers()
  expect(new URL('fees.pdf', companionUrl).href).not.toBe(listUrl)
  expect(check(h, quote, 'fees.pdf').ok).toBe(false)
  expect(check(h, quote, '../files/fees.pdf').ok).toBe(true)
})

test('the printed underscore year needs audience proof and cannot conceal a conflicting year', () => {
  const h = helpers()
  const context = (line, proof) => h.retainedScheduleYearContext([line], { fee_year: 2027, fee_period: 'year' }, doc, other, {}, undefined, proof)
  expect(context(heading, null)).toBeNull()
  expect.soft(context(heading, quote)).toBe(quote + '\n' + heading)
  expect(context('Tuition fees per year 2027 Course Fees_2028', quote)).toBeNull()
})
