// Guards: CF-247 s2373 English-PolicyColumnByHeading (COORD-S1 release 662 section 7): an English score of a policy table whose heading names the test is read by the reader container from the stored page's real cells
// (operation english_policy_table), by column and row, and only compared in the database; every doubt is a hold by name, and a quote in pieces is read as before.
// Source contract on the migration (no database) and the operation itself, run as the container runs it, on invented pages. The rolled-back database proof is supabase/tests/s2373_english_policy_column.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const dir = 'supabase/migrations/', sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2373_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
// invented tests: the operation knows none of its own
const T = [{ code: 'ALFA', name: 'Alfa Academic' }, { code: 'BETA_IBT', name: 'Beta iBT' }, { code: 'GAMMA', name: 'Gamma Upper' }]
const four = (o, n) => `${o} Overall with<br>${n} Speaking<br>${n} Writing<br>${n} Reading<br>${n} Listening`
const row = (label, ...cells) => `<tr><td>${label}</td>${cells.map((c) => (c.startsWith('<td') ? c : `<td>${c}</td>`)).join('')}</tr>`
const HEAD = '<tr><th>Arts courses</th><th>Alfa (Academic)</th><th>Beta iBT<sup>*</sup></th><th>Gamma Upper</th></tr>'
const page = (rows, { head = HEAD, top = '', end = '' } = {}) => `<html><body><h1>English</h1>${top}<table>${head}${rows}</table>${end}</body></html>`
const GOOD = row('All others', '6.0 Overall with<br>6.0 Writing', '72 Total', 'Not accepted') + row('Law<br>Music', four('6.5', '6.0'), four('79', '18'), four('60', '50'))

async function ask(html, table, input = {}, type = 'text/html') {
  const { ops, contract } = await loadOps(), r = { field: 'english', keys: { 'english.observation_minimum_patterns': ['minimum {n} in each'], 'english.other_audience_patterns': ['(?:home|local) students'] } }
  const a = await ops.runOp({ job_id: 'j', item_id: 'i', op: 'english_policy_table', op_version: 1, evidence: { evidence_id: 'e', sha256: await contract.sha256Hex(html), content_type: type, text: html }, rules: r, rule_digest: await contract.ruleDigest(r),
    input: { ask: 'score', test: 'ALFA', tests: T, table, year: 2031, year_quote: null, audience_quote: null, years_aside: [], other_audience_quotes: [], ...input } }, { build: 'b', maxBytes: 1e6, maxPages: 1 })
  return a
}
const hold = async (...x) => { const a = await ask(...x); return a.ok ? a.result.hold : a.refusal }
const LAW = { heading: 'Alfa (Academic)', row: 'Law Music' }

test('the score is the one cell under the heading that names the test, in the row that names the courses', async () => {
  for (const [t, heading, overall, each, col] of [['ALFA', 'Alfa (Academic)', 6.5, 6, 1], ['BETA_IBT', 'Beta iBT*', 79, 18, 2], ['BETA_IBT', 'beta  ibt *', 79, 18, 2], ['GAMMA', 'Gamma Upper', 60, 50, 3]]) {
    const a = await ask(page(GOOD), { heading, row: 'Law Music' }, { test: t })
    expect(a.result, heading).toMatchObject({ hold: null, test: t, overall, components: { listening: each, reading: each, speaking: each, writing: each }, table: { col } })
    expect(a.unbacked_values).toEqual([])
    for (const id of ['passage', 'overall', 'listening', 'reading', 'speaking', 'writing']) expect(a.spans.map((s) => s.id)).toContain(id)
  }
})

test('the places are those of the stored page text, as the database compares them', async () => {
  const a = await ask(page(GOOD), LAW), p = a.spans.find((s) => s.id === 'passage')
  expect(p.text.startsWith('Arts courses Alfa (Academic)')).toBe(true); expect(p.text).toMatch(/6\.0 Listening$/); expect(p.end - p.start).toBe([...p.text].length)
})

test('every doubt is a hold by name, never the score of another column or row', async () => {
  const cases = [
    [GOOD, { heading: 'Delta', row: 'Law Music' }, 'TABLE_HEADING_NOT_ON_COPY'], [GOOD, { heading: 'Beta iBT*', row: 'Law Music' }, 'TABLE_HEADING_NAMES_ANOTHER_TEST'], [GOOD, { heading: 'Arts courses', row: 'Law Music' }, 'TABLE_HEADING_NAMES_NO_TEST'],
    [GOOD, { ...LAW, row: 'Law' }, 'TABLE_ROW_NOT_ON_COPY'], [GOOD + GOOD, LAW, 'TABLE_ROW_NOT_UNIQUE'],
    [GOOD, { ...LAW, row: 'All others' }, 'QUOTE_SCORE_NOT_READ'],                                    // two parts printed: the other two are never invented
    [row('Law', '', four('79', '18'), 'x'), { ...LAW, row: 'Law' }, 'TABLE_CELL_EMPTY'],                  // an empty cell: the next column's score never moves over
    [row('Law', `<td colspan="2">${four('6.5', '6.0')}</td>`, 'x'), { ...LAW, row: 'Law' }, 'TABLE_CELL_SPANS_COLUMNS'],
    [row('Art', `<td rowspan="2">${four('6.5', '6.0')}</td>`, 'x', 'y') + '<tr><td>Law</td><td>x</td><td>y</td></tr>', { ...LAW, row: 'Law' }, 'TABLE_CELL_SPANS_ROWS'],
    [row('Law', `<td hidden>${four('6.5', '6.0')}</td>`, 'x', 'y'), { ...LAW, row: 'Law' }, 'TABLE_CELL_HIDDEN'],
    [GOOD, { heading: 'Alfa (Academic)' }, 'REQUEST_IDENTITY_MISSING'], [GOOD, { row: 'Law Music' }, 'REQUEST_IDENTITY_MISSING']]
  for (const [rows, table, want] of cases) expect(await hold(page(rows), table), `${want} ${JSON.stringify(table)}`).toBe(want)
  const two = '<tr><th>Arts courses</th><th>Alfa (Academic)</th><th>Alfa (Academic)</th></tr>', both = '<tr><th>Arts courses</th><th>Alfa or Beta iBT</th></tr>'
  expect(await hold(page(row('Law Music', four('6.5', '6.0'), four('7.0', '6.0')), { head: two }), LAW)).toBe('TABLE_HEADING_NOT_UNIQUE')
  expect(await hold(page(row('Law Music', four('6.5', '6.0')), { head: both }), { ...LAW, heading: 'Alfa or Beta iBT' })).toBe('TABLE_HEADING_NAMES_ANOTHER_TEST')
  expect(await hold(page(GOOD), LAW, { quote: ['x'] })).toBe('REQUEST_IDENTITY_MISSING'); expect(await hold(page(GOOD), LAW, { ask: 'own_page' })).toBe('REQUEST_IDENTITY_MISSING')
  expect(await hold(page(GOOD), LAW, {}, 'text/plain')).toBe('CONTENT_TYPE_UNSUPPORTED')
})

test('a second table with other rows does not disturb, the same row in two tables is held', async () => {
  const more = (rows, first) => `<table>${HEAD.replace('Arts courses', first)}${rows}</table>`
  expect(await hold(page(GOOD, { end: more(row('Dance', four('7.0', '7.0'), 'x', 'y'), 'Research') }), LAW)).toBe(null)
  expect(await hold(page(GOOD, { end: more(row('Law Music', four('7.0', '7.0'), 'x', 'y'), 'Research') }), LAW)).toBe('TABLE_ROW_NOT_UNIQUE')
})

test('year and audience are checked as for a quote', async () => {
  expect(await hold(page(GOOD, { top: '<p>For 2030</p>' }), LAW)).toBe('ANOTHER_YEAR_PRINTED')
  expect(await hold(page(GOOD, { top: '<p>For 2031</p>' }), LAW)).toBe('YEAR_PRINTED_NOT_QUOTED')
  expect((await ask(page(GOOD, { top: '<p>For 2031, all from abroad</p>' }), LAW, { year_quote: 'For 2031', audience_quote: 'all from abroad' })).result).toMatchObject({ hold: null, year: 2031, audience: true })
  expect(await hold(page(row('Home students', 'x', 'y', 'z') + GOOD, { top: '<p>all from abroad</p>' }), LAW, { audience_quote: 'all from abroad' })).toBe('ANOTHER_AUDIENCE_AT_SCORE')
})

test('the image carries the operation, and the migration is exact replacements with nothing dropped, set or written', () => {
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('op-english-policy-table.ts')
  expect((code.match(/'[0-9a-f]{32}'/g) || []).length).toBe(10); expect(code).toContain('is not found exactly once')
  expect(code).not.toMatch(/\b(drop|truncate|delete from|insert into|update)\b/i); expect(code).not.toMatch(/\b20[2-9][0-9]\b|\bIELTS\b|\bTOEFL\b|\bPTE\b/)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})
