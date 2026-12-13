// Guards: parts K and L (Platform Admin approval by name 12 Dec 2026 09:22): the fields_v1 reader reads the fee inside the international section, not only the first fee match, for every university; it reads IELTS labelled scores ("IELTS overall minimum - 6", "IELTS section minimum - 6") generically; and it gives an explicit reason for every empty field; each tested on the Newcastle audit fixture
// CF-247 s1932. supabase/functions/coverage-sweep/ondemand.ts (readFields, readFeeInternational, internationalAt, readIelts, nullReasons), used byte for byte by the reader container and the edge reader
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const ondemand = () => import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
const fx = JSON.parse(fs.readFileSync('tests/fixtures/newcastle-audit/page-72e476db.json', 'utf8'))

test('K: the Newcastle audit page reads its fee from the international section, not the summary box printed before the marker', async () => {
  const { readFields } = await ondemand()
  const r = readFields(fx.text, fx.mapping, fx.year, null, '')
  expect(r.international_view).toBe(true)
  expect(r.fee_status).toBe(fx.expected.fee_status)
  expect(r.fee.amount).toBe(fx.expected.fee_amount)
  expect(fx.text).toContain(r.fee.quote.replace(' AUD', '\nAUD'))  // the page's own words
  expect(fx.text.indexOf('Full-time International student')).toBeGreaterThan(fx.text.indexOf('Indicative fee'))  // the first match is before the marker
})

test('K: a page whose only fee match is outside the international section is held, never read', async () => {
  const { readFields } = await ondemand()
  const dom = fx.text.slice(0, fx.text.indexOf('Select your study options'))
  const r = readFields(dom, fx.mapping, fx.year, null, '')
  expect(r.fee).toBe(null)
  expect(r.fee_status).toBe('not_international_view')
  // a domestic label after the marker closes the international section
  const closed = fx.text.replace('Apply now', 'Domestic students\nApply now')
  expect(readFields(closed, fx.mapping, fx.year, null, '').fee?.amount ?? null).toBe(null)
})

test('K: a fee printed beside the marker reads as before, and a range is never read', async () => {
  const { readFields } = await ondemand()
  const m = { page_view: { type: 'click', marker: 'International' }, fee: { period: 'year' }, patterns: { fee: '{year} fee:?\\s*AUD\\s*([0-9][0-9,]+)' } }
  expect(readFields('International students\n2027 fee: AUD 41,000 per year', m, 2027).fee.amount).toBe(41000)
  expect(readFields('International students\n2027 fee: AUD 41,000 - $45,000', m, 2027).fee_status).toBe('fee_range')
})

test('L: labelled IELTS scores are read on the Newcastle audit page, and the readers before stay as they were', async () => {
  const { readIelts, readFields } = await ondemand()
  const r = readFields(fx.text, fx.mapping, fx.year, null, '')
  expect(r.ielts.overall).toBe(fx.expected.ielts_overall)
  expect(r.ielts.lowest_band).toBe(fx.expected.ielts_lowest_band)
  expect(readIelts('IELTS overall minimum - 7\nIELTS section minimum - 6.5')).toMatchObject({ overall: 7, lowest_band: 6.5 })
  expect(readIelts('IELTS (Academic): Overall band score required: 6.5, no band less than 6.0')).toMatchObject({ overall: 6.5, lowest_band: 6 })
  expect(readIelts('6.5 IELTS')).toEqual({ overall: 6.5, lowest_band: null, quote: '6.5 IELTS' })
  expect(readIelts('IELTS test centres are open')).toBe(null)
})

test('L: every empty field has a reason', async () => {
  const { readFields } = await ondemand()
  const r = readFields('A page with nothing on it', { patterns: {} }, 2027, null, '')
  for (const k of ['fee', 'intakes', 'ielts', 'cricos', 'delivery', 'closing_date', 'official_link']) expect(r.null_reasons[k], k).toBeTruthy()
  expect(r.null_reasons.fee).toBe('no_fee_pattern')
  expect(r.null_reasons.ielts).toBe('no_ielts_label')
  const full = readFields(fx.text, fx.mapping, fx.year, null, '')
  expect(full.null_reasons.fee).toBeUndefined()
  expect(full.null_reasons.ielts).toBeUndefined()
})

test('no university value in the reader: the fixture holds the page, the code holds only how to read', () => {
  const src = fs.readFileSync('supabase/functions/coverage-sweep/ondemand.ts', 'utf8')
  const k = src.slice(src.indexOf('CF-247 s1932 (part K'), src.indexOf('export function feeRangeRefused'))
  expect(k).not.toMatch(/Newcastle|Full-time International|48,?700/i)
})
