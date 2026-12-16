// Guards: Engine-V74-ReaderNormalisation (PC-V74-PARALLEL-01): the shared reader labels a value with the year it read, builds no impossible date, proves what a date means and where it applies from configuration, and one bad record never removes a valid sibling
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { YEAR, page, FEE, view, DATED, DATED_MDY, RULES, CTX, PAGES } from '../fixtures/reader-typed-candidates/cases.mjs'

const dir = 'supabase/functions/coverage-sweep/'
const load = (f) => import(pathToFileURL(dir + f).href)
const od = await load('ondemand.ts'), cal = await load('ondemand-calendar.ts')
const tc = fs.existsSync(dir + 'typed-candidates.ts') ? await load('typed-candidates.ts') : null
const read = (raw, m) => od.readFields(od.prepareText(raw), m, YEAR, null, raw)
const typed = (raw, m, o = {}) => tc.typedCandidates(o.reading ?? read(raw, m), m, { ...CTX, ...o.ctx }, o.rules ?? RULES, { text: od.prepareText(raw), raw })
const intake = (rows, date) => rows.find((r) => r.field === 'intakes' && r.value.date === date)

test('impossible date: held with its own reason, and the valid row beside it stays', () => {
  const r = typed(PAGES.impossible, DATED)
  expect(r.map((x) => [x.value.date, x.holds])).toEqual([[null, ['not_a_calendar_date']], ['2027-03-01', []]])
})
test('impossible date: the calendar reader refuses it and keeps the valid row', () => {
  expect(cal.readCalendar('Semester 1 starts 30 February 2027\nSemester 2 starts 19 July 2027', YEAR).map((x) => x.date)).toEqual(['2027-07-19'])
})
test('application and event dates are held, whatever period they coincide with', () => {
  const a = typed(PAGES.applicationWindow, DATED), e = typed(PAGES.event, DATED)
  expect(a.length).toBe(2)
  for (const r of a) expect(r).toMatchObject({ disposition: 'hold', holds: ['date_role_application'] })
  expect(e).toHaveLength(1)
  expect(e[0]).toMatchObject({ disposition: 'hold', holds: ['date_role_event'] })
})
test('a table date takes the role of its own column, never of the nearest header word', () => {
  const r = typed(PAGES.mixedHeader, DATED)
  expect(intake(r, '2027-07-16')).toMatchObject({ holds: ['date_role_application'], evidence: { column: 'Applications close' } })
  expect(intake(r, '2027-08-30')).toMatchObject({ disposition: 'candidate', value: { date_role: 'commencement', date_role_basis: 'column' } })
})
test('a column the rules do not name is unproved, even when a start column stands beside it', () => {
  const r = typed(PAGES.census, DATED)
  expect(intake(r, '2027-03-01').disposition).toBe('candidate')
  expect(intake(r, '2027-03-31').holds).toEqual(['date_role_unproved'])
})
test('several dates under a header with no proved column are ambiguous (markdown, merged cells, the same row under two headers)', () => {
  const row = '<tr><td>Semester 1</td><td>1 March 2027</td><td>31 March 2027</td></tr>'
  const pages = [
    page('') + '\n| Period | Start date | Census date |\n|---|---|---|\n| Semester 1 | 1 March 2027 | 31 March 2027 |\n',
    page(`<table><tr><th>Period</th><th colspan="2">Start date</th></tr>${row}</table>`),
    page(`<table><tr><th>Period</th><th>Start date</th><th>Census date</th></tr>${row}</table><table><tr><th>Period</th><th>Census date</th><th>Start date</th></tr>${row}</table>`),
  ]
  for (const p of pages) for (const x of typed(p, DATED)) expect(x.holds).toEqual(['date_role_ambiguous'])
})
test('role is read between dates on one line', () => {
  const r = typed(page('<p>Classes start 1 March 2027, 1 February 2027 applications close</p>'), DATED)
  expect(intake(r, '2027-03-01').disposition).toBe('candidate')
  expect(intake(r, '2027-02-01').holds).toEqual(['date_role_application'])
})
test('offshore campus: the line naming only a skipped location is held, its sibling stays', () => {
  const m = { ...DATED_MDY, intake_locations: { keep: ['Riverside'], skip: ['Partner Institute'] } }
  const r = typed(PAGES.offshore, m)
  expect(intake(r, '2027-03-01')).toMatchObject({ disposition: 'candidate', value: { campuses: ['Riverside'], campus_scope: 'in_scope' } })
  expect(intake(r, '2027-08-30').holds).toEqual(['campus_out_of_scope'])
  const keepOnly = typed(PAGES.offshore, { ...DATED_MDY, intake_locations: { keep: ['Riverside'] } })
  expect(intake(keepOnly, '2027-08-30').holds).toEqual(['campus_unproved'])
})
test('missing configuration holds with its own reason and never guesses', () => {
  const r = typed(PAGES.mixed, { ...DATED, patterns: { ...DATED.patterns, fee: FEE('{year}') }, fee: { period: 'annual' } }, { rules: {} })
  expect(r.find((x) => x.field === 'fees').holds).toEqual(['currency_rule_missing', 'audience_rule_missing', 'fee_role_rule_missing'])
  expect(intake(r, '2027-07-05').holds).toEqual(['date_role_rule_missing', 'audience_rule_missing'])
})
test('mixed batch: valid siblings survive an invalid date, an event and a malformed record', () => {
  const m = { ...DATED, patterns: { ...DATED.patterns, fee: FEE('{year}') }, fee: { period: 'annual' } }
  const f = read(PAGES.mixed, m)
  f.intakes.splice(1, 0, null)
  const r = typed(PAGES.mixed, m, { reading: f })
  expect(r.find((x) => x.field === 'fees')).toMatchObject({ disposition: 'candidate', value: { amount: '42000', currency: 'AUD', basis: 'annual' }, observed_year: { value: 2027, basis: 'quote' } })
  expect(intake(r, '2027-07-05').disposition).toBe('candidate')
  expect(intake(r, '2027-01-21').holds).toEqual(['date_role_event'])
  expect(r.filter((x) => x.holds.includes('record_malformed'))).toHaveLength(1)
  expect(r.filter((x) => x.holds.includes('not_a_calendar_date'))).toHaveLength(1)
})
test('a fee the reader refused for another year is a held record, and no basis is never made annual', () => {
  const p = page('<p>International 2026 fee A$40,000</p>'), m = { ...view, patterns: { fee: FEE('2026') } }
  for (const [fee_status, hold] of [['pattern_year_not_target', 'observed_year_not_target'], ['pattern_year_ambiguous', 'year_ambiguous'], ['year_not_associated', 'year_ambiguous']]) {
    const r = typed(p, m, { reading: { international_view: true, fee: null, fee_status, intakes: [] } })
    expect(r).toHaveLength(1)
    expect(r[0]).toMatchObject({ disposition: 'hold', holds: [hold], value: { amount: null } })
  }
  expect(typed(p, m).map((x) => x.disposition)).toEqual(['hold'])  // whether or not the reader itself refuses the other year
  const b = typed(page('<p>International 2027 fee A$40,000</p>'), { ...view, patterns: { fee: FEE('{year}') } })
  expect(b[0]).toMatchObject({ holds: ['basis_unproved'], value: { amount: '40000', basis: null } })
})
// The reading is written out, so these hold whether or not the reader itself refuses the fee or goes on to a later match.
const feeRead = (amount, quote, over = {}) => ({ international_view: true, intakes: [], fee_status: 'read', fee: { amount, quote, year: YEAR, year_basis: null, year_quote: null, period: 'annual', ...over } })
const FEES = { ...view, patterns: { fee: FEE('{year}') } }
test('a fee is held unless the page prints its amount under its year: pairs, year columns, two years over one amount (s1959 F, the reader\'s own rule)', () => {
  const line = 'International 2026 fee A$40,000 annual; 2027 fee A$42,000 annual'
  const table = '<table><tr><th>International fee</th><th>2026</th><th>2027</th></tr><tr><td>Annual</td><td>A$40,000</td><td>A$42,000</td></tr></table>'
  for (const [html, amount, quote, holds] of [
    [`<p>${line}</p>`, 40000, line, ['year_conflict']], [`<p>${line}</p>`, 42000, line, []], [`<p>${line}</p>`, 42000, '2027 fee A$42,000', []],
    [table, 40000, 'International fee 2026 2027 Annual A$40,000', ['year_conflict']], [table, 40000, '2027 Annual A$40,000', ['year_conflict']], [table, 42000, '2027 Annual A$40,000 A$42,000', []],
    ['<p>International 2026 and 2027 tuition fees A$40,000</p>', 40000, 'International 2026 and 2027 tuition fees A$40,000', ['year_ambiguous']],
    ['<p>Nothing here</p>', 40000, line, ['audience_unproved', 'year_ambiguous', 'fee_role_unproved']],  // a quote that is not on the page: only its own years are left
  ]) expect([amount, quote, typed(page(html), FEES, { reading: feeRead(amount, quote) })[0].holds]).toEqual([amount, quote, holds])
})
// S3-Release-QA, 16 Dec 2026 01:19: a loose fee pattern reads a deposit or a domestic price as the international fee. The typed record says what the amount is for.
test('a fee is a candidate only when the page says the amount is tuition: a deposit, a domestic price or an unnamed amount is held', () => {
  const m = { ...view, fee: { period: 'annual' }, patterns: { fee: 'International students[\\s\\S]{0,200}?A\\$\\s?([0-9,]+)[\\s\\S]{0,40}?{year}' } }, row = (t, c) => `<tr>${c.map((x) => `<${t}>${x}</${t}>`).join('')}</tr>`
  const tab = (h, ...rs) => `<table>${row('th', h)}${rs.map((x) => row('td', x)).join('')}</table>`
  for (const [name, html, amount, holds] of [
    ['deposit on its line', '<p>Deposit A$9,000 (2027)</p><p>Tuition fee A$42,000 (2027)</p>', 9000, ['fee_role_deposit']],
    ['deposit under its heading', '<h2>Deposit</h2><p>A$9,000 (2027)</p>', 9000, ['fee_role_deposit']],
    ['domestic on its line', '<p>Domestic A$9,000 (2027)</p>', 9000, ['fee_role_domestic']],
    ['domestic column', tab(['Fee', 'Domestic', 'International'], ['Annual 2027', 'A$9,000', 'A$42,000']), 9000, ['fee_role_domestic']],
    ['domestic column, row says tuition', tab(['Fee', 'Domestic', 'International'], ['Tuition 2027', 'A$9,000', 'A$42,000']), 9000, ['fee_role_ambiguous']],
    ['a column that names no role', tab(['Fee', 'Bond', 'International'], ['Tuition 2027', 'A$9,000', 'A$42,000']), 9000, ['fee_role_unproved']],
    ['its label under it', '<p>Tuition fee</p><p>A$9,000</p><p>Deposit 2027</p>', 9000, ['fee_role_ambiguous']], ['under a line that has its own amount', '<p>Tuition fee A$42,000</p><p>A$9,000 (2027)</p>', 9000, ['fee_role_ambiguous']],
    ['headings mark what is under them', '<h3>Tuition fee</h3><p>A$42,000 (2027)</p><h3>Deposit</h3><p>A$9,000 (2027)</p>', 42000, []],
    ['two roles, one amount', '<p>Domestic and international A$9,000 (2027)</p>', 9000, ['fee_role_ambiguous']],
    ['amount before its label', '<p>A$42,000 tuition, A$9,000 deposit (2027)</p>', 9000, ['fee_role_ambiguous']],
    ['tuition on its line', '<p>Deposit A$9,000</p><p>Tuition fee A$42,000 (2027)</p>', 42000, []],
    ['international column', tab(['Fee', 'Domestic', 'International'], ['Annual 2027', 'A$9,000', 'A$42,000']), 42000, []],
    ['year column, role in the row', tab(['Fee', '2026', '2027'], ['International', 'A$40,000', 'A$42,000'], ['Domestic', 'A$8,000', 'A$9,000']), 42000, []],
    ['year column, domestic row', tab(['Fee', '2026', '2027'], ['International', 'A$40,000', 'A$42,000'], ['Domestic', 'A$8,000', 'A$9,000']), 9000, ['fee_role_domestic']],
    ['both prices on one line', '<p>2027: Domestic A$9,000 International A$42,000</p>', 42000, []], ['both prices on one line, the domestic one', '<p>2027: Domestic A$9,000 International A$42,000</p>', 9000, ['fee_role_domestic']],
  ]) {
    const p = page(html), quote = `A$${amount.toLocaleString('en-AU')}`
    expect([name, typed(p, m, { reading: feeRead(amount, quote, { year_basis: 'mapping_year_context' }) })[0].holds.filter((h) => !h.startsWith('audience_'))]).toEqual([name, holds])
    for (const x of typed(p, m).filter((k) => k.value.amount === '9000')) expect([name, x.disposition]).toEqual([name, 'hold'])
  }
})
test('a year in brackets straight after an amount is its own, whatever year stands before it', () => {
  const p = page('<p>International 2027 guide: A$40,000 (2026), A$42,000 (2027)</p>')
  expect(typed(p, FEES, { reading: feeRead(40000, 'International 2027 guide: A$40,000') })[0]).toMatchObject({ disposition: 'hold', holds: ['year_conflict'] })
  expect(typed(page('<p>International 2027 fee A$42,000 (2027)</p>'), FEES, { reading: feeRead(42000, 'International 2027 fee A$42,000') })[0].disposition).toBe('candidate')
  expect(typed(page('<p>International 2027 fee A$42,000; 2026 fee A$40,000</p>'), FEES, { reading: feeRead(42000, 'International 2027 fee A$42,000') })[0].disposition).toBe('candidate')
})
test('through the real reader, a mixed-year page never gives a candidate with the other year\'s amount', () => {
  const p = page('<p>International 2026 fee A$40,000 annual; 2027 fee A$42,000 annual</p>'), m = (fee) => ({ ...view, fee: { period: 'annual' }, patterns: { fee } })
  for (const fee of [
    'International[\\s\\S]{0,60}?A\\$([0-9,]+)[\\s\\S]{0,40}?{year}',
    'International 2026 fee A?\\$\\s?(?<amount>[0-9][0-9,]+) annual; (?<year>{year}) fee A?\\$\\s?[0-9][0-9,]+ annual',
    'International[^\\n]{0,30}?A?\\$\\s?([0-9][0-9,]+) annual; {year} fee A?\\$\\s?[0-9][0-9,]+ annual',
  ]) { const r = typed(p, m(fee)); expect(r.length).toBe(1); expect(r[0].disposition).toBe('hold') }
  expect(typed(p, m('{year} fee A?\\$\\s?([0-9][0-9,]+) annual'))[0]).toMatchObject({ disposition: 'candidate', value: { amount: '42000' } })
})
test('a date under another date\'s line, or with its own label under it, never takes the start role from above', () => {
  for (const [html, role] of [
    ['<p>Classes start 1 March 2027</p><p>21 January 2027</p><p>Open day</p>', 'ambiguous'], ['<p>Classes start</p><p>1 March 2027</p><p>21 January 2027</p><p>Upcoming event</p>', 'ambiguous'],
    ['<h3>Classes start</h3><p>1 March 2027</p><h3>Applications close</h3><p>21 January 2027</p>', 'application'],
  ]) { const r = typed(page(html), DATED); expect(intake(r, '2027-03-01').disposition).toBe('candidate'); expect(intake(r, '2027-01-21').holds).toEqual([`date_role_${role}`]) }
})
// S3-Build-Acquisition, 16 Dec 2026 02:12: a page that carries the international marker, or an international data path, can still print a domestic section
test('the audience is proved for each value, never by the page marker alone', () => {
  const D = '<h2>Domestic students</h2><p>Tuition fee 2027: A$9,000</p><p>Classes start 21 January 2027</p>', I = '<h2>International students</h2><p>Tuition fee 2027: A$42,000</p><p>Classes start 5 July 2027</p>'
  const m = { ...view, fee: { period: 'annual' }, patterns: { fee: 'Tuition fee {year}: A[$]([0-9,]+)', intakes: DATED.patterns.intakes } }, N = { ...RULES, fee_role_patterns: ['tuition=tuition'] }
  const run = (html, amount, o = {}) => { const raw = page(html), f = { ...read(raw, m), international_view: true, fee_status: 'read', fee: { amount, quote: `Tuition fee 2027: A$${amount.toLocaleString('en-AU')}`, year: YEAR, year_basis: null, year_quote: null, period: 'annual' } }
    return Object.fromEntries(typed(raw, o.m ?? m, { reading: f, rules: N, ctx: o.ctx }).map((x) => [x.value.date ?? x.value.amount, [x.audience, ...x.holds]])) }
  const ok = ['international'], dom = ['unproved', 'audience_domestic']
  expect(run(I, 42000)).toEqual({ 42000: ok, '2027-07-05': ok })
  expect(run(D + I, 42000)).toEqual({ 42000: ok, '2027-01-21': dom, '2027-07-05': ok })
  expect(run(I + D, 9000)).toEqual({ 9000: dom, '2027-01-21': dom, '2027-07-05': ok })
  // a sentence naming the other audience inside a section never turns the section round
  expect(run(D.replace('<p>Tuition', '<p>International applicants should read the other tab.</p><p>Tuition'), 9000)[9000]).toEqual(['unproved', 'audience_ambiguous'])
  // two tabs side by side say nothing about what stands under them
  expect(run('<p>Domestic</p><p>International</p><p>Tuition fee 2027: A$9,000</p>', 9000)[9000]).toEqual(['unproved', 'audience_ambiguous'])
  // another edition's address is never this year's evidence, whatever years the page prints
  for (const [url, held] of [['https://uni.invalid/courses/data/2026/international/x', true], ['https://uni.invalid/courses/data/2027/international/x', false], ['https://uni.invalid/courses/x-2026', false],
    ['https://uni.invalid/2026/courses/2027/x', true], ['https://uni.invalid/x?students=international&year=2026', true], ['https://uni.invalid/x?year=2027&year=2026', true], ['https://uni.invalid/x?year=2027&code=20261', false],
    ['https://uni.invalid/x?students=international&year=%32%30%32%36', true], ['https://uni.invalid/x?students=international&ref=x?y&year=2026', true], ['https://uni.invalid/courses/%32%30%32%36/x', true], ['https://uni.invalid/x?year=2027&ref=%E0%A4', false]]) expect([url, run(I, 42000, { ctx: { url } })[42000]]).toEqual([url, held ? ['international', 'page_edition_not_target'] : ok])
  // a page that never names an audience has only its own view to go by; one that names it elsewhere, but not over the value, is unproved
  const bare = (body, scope) => { const raw = `<html><body><h1>Synthetic Course</h1>${body}</body></html>`, mm = scope ? { ...m, page_view: { ...m.page_view, html_scope: '.x' } } : m; return typed(raw, mm, { reading: { ...read(raw, m), international_view: true }, rules: N })[0].holds }
  expect(bare('<p>Classes start 5 July 2027</p>')).toEqual([])
  expect(bare('<p>Classes start 5 July 2027</p><p>International students: ask us</p>')).toEqual(['audience_unproved'])
  // S3-Build-Acquisition, 16 Dec 2026 03:12: html_scope selects the fee's block only, so it proves the fee and never a date, named audience or not
  const block = (tail) => { const raw = `<html><body><h1>Synthetic Course</h1><section class="course-fees international"><p>Tuition fee 2027: A$42,000</p><p>Classes start 5 July 2027</p></section><section><p>Tuition fee 2027: A$9,000</p><p>Classes start 21 January 2027</p></section>${tail}</body></html>`
    return Object.fromEntries(typed(raw, { ...m, page_view: { html_scope: '.course-fees.international' } }, { rules: N }).map((x) => [x.value.date ?? x.value.amount, x.holds])) }
  for (const tail of ['', '<p>International students: ask us</p>']) expect([tail, block(tail)]).toEqual([tail, { 42000: [], '2027-01-21': ['audience_unproved'], '2027-07-05': ['audience_unproved'] }])
  const cols = page('<table><tr><th></th><th>International</th><th>Domestic</th></tr><tr><td>Tuition fee 2027</td><td>A$42,000</td><td>A$9,000</td></tr></table>')
  for (const [amount, holds] of [[42000, []], [9000, ['audience_domestic']]]) expect(typed(cols, m, { reading: feeRead(amount, `A$${amount.toLocaleString('en-AU')}`, { year_basis: 'mapping_year_context' }), rules: N })[0].holds).toEqual(holds)
  // an "Item / Date" row keeps its own words when its column names no audience
  expect(typed(page('<table><tr><th>Item</th><th>Date</th></tr><tr><td>Domestic classes start</td><td>1 March 2027</td></tr></table>'), DATED, { rules: { ...N, date_role_patterns: [...RULES.date_role_patterns, 'neutral=dates?'] } })[0].holds).toEqual(['audience_domestic'])
})
// S3-Release-QA AF-1, 16 Dec 2026 03:19: a printed label broken over two lines matches its rule only across the break, and was passed over
test('a label broken over two lines is never passed over: what it stands over is held', () => {
  const body = '<p>Tuition fee 2027: A$9,000</p><p>Classes start 1 March 2027</p>', m = { page_view: { type: 'intl_url' }, fee: { period: 'annual' }, patterns: { fee: 'Tuition fee {year}: A?\\$\\s?([0-9,]+)', intakes: DATED.patterns.intakes } }
  const run = (label, audience_patterns, b = body) => { const raw = `<html><body><h1>International course</h1>${label}${b}</body></html>`
    return typed(raw, m, { reading: { ...read(raw, m), international_view: true }, rules: { ...RULES, fee_role_patterns: ['tuition=tuition fee'], ...(audience_patterns ? { audience_patterns } : {}) } }).map((x) => x.disposition).join() }
  const S = ['international=international\\s+students', 'domestic=commonwealth\\s+supported|domestic\\s+students'], L = ['international=international students', 'domestic=commonwealth supported|domestic students']
  for (const rules of [S, L]) {
    for (const [a, b] of [['Commonwealth', 'supported'], ['Domestic', 'students'], ['International', 'students']]) for (const label of [`<h2>${a}<br>${b}</h2>`, `<p>${a}</p><p>${b}</p>`, `<h2>International students</h2><p>Study with us.</p><h2>${a}<br>${b}</h2>`, `<h2>International students</h2><h2>${a}<br>${b}</h2><p>International students: see the other tab</p>`])
      expect([rules[0], label, run(label, rules)]).toEqual([rules[0], label, 'hold,hold'])
    expect(run('<h2>International students</h2>', rules)).toBe('candidate,candidate')
    expect(run('<h2>Domestic students</h2>', rules)).toBe('hold,hold')
    expect(run('<h2>Domestic<br>students</h2><p>Ask us.</p><h2>International students</h2>', rules)).toBe('candidate,candidate')  // a later whole heading decides
    expect(run('', rules)).toBe('candidate,candidate')  // the page names no audience: its own view decides
  }
  // the same for what a date or an amount is
  const R2 = { ...RULES, date_role_patterns: ['commencement=classes start', 'application=applications close'], fee_role_patterns: ['tuition=tuition fee', 'deposit=acceptance deposit'] }
  for (const label of ['<h3>Applications<br>close</h3>', '<p>Applications</p><p>close</p>']) { const r = typed(page(`<h3>Classes start</h3><p>1 March 2027</p>${label}<p>21 January 2027</p>`), DATED, { rules: R2 }); expect([label, intake(r, '2027-03-01').holds, intake(r, '2027-01-21').holds]).toEqual([label, label.startsWith('<h3>') ? [] : ['date_role_ambiguous'], ['date_role_ambiguous']]) }  // a plain line after a value can be that value's own label
  const under = typed(page('<p>Classes start</p><p>21 January 2027</p><p>Applications</p><p>close</p>'), DATED, { rules: R2 }); expect(under[0].holds).toEqual(['date_role_ambiguous'])
  expect(typed(page('<h3>Tuition fee</h3><p>Acceptance</p><p>deposit</p><p>A$9,000 (2027)</p>'), FEES, { reading: feeRead(9000, 'A$9,000 (2027)'), rules: R2 })[0].holds).toEqual(['fee_role_ambiguous'])
})
test('labels on a line of several dates stand on one side, and a half label never borrows its neighbour\'s', () => {
  const R2 = { ...RULES, date_role_patterns: ['commencement=(?:classes|teaching) (?:starts?|commences?)', 'application=applications? (?:close|deadline)', 'event=(?:upcoming )?events?', 'end=classes end'] }
  const holds = (html) => Object.fromEntries(typed(page(html), DATED, { rules: R2 }).map((x) => [x.value.date, x.holds[0] ?? 'start']))
  expect(holds('<p>Applications close 21 January 2027, classes start 1 March 2027, classes end 5 June 2027</p>')).toEqual({ '2027-01-21': 'date_role_application', '2027-03-01': 'start', '2027-06-05': 'date_role_end' })
  expect(holds('<p>21 January 2027 applications close, 1 March 2027 classes start</p>')).toEqual({ '2027-01-21': 'date_role_application', '2027-03-01': 'start' })
  expect(holds('<p>Applications<br>due 21 January 2027 | Classes start 1 March 2027</p>')['2027-01-21']).toBe('date_role_ambiguous')
  expect(holds('<p>21 April 2027 Upcoming<br>event; 2 May 2027 teaching commences; 8 May 2027 application deadline; 2 July 2027 classes end</p>')['2027-05-08']).toBe('date_role_ambiguous')
  // a heading is known by its place: the same words in a sentence under another heading are not one
  const D = '<h2>Domestic<br>students</h2><p>International</p><p>applicants: see the other tab</p>', I = '<h2>International</h2>', b = (d) => `<p>Classes start ${d} 2027</p>`
  expect(Object.fromEntries(typed(page(D + b('21 January') + I + b('5 July')), DATED).map((x) => [x.value.date, x.holds]))).toEqual({ '2027-01-21': ['audience_ambiguous'], '2027-07-05': [] })
})
test('labels met at random (typed-mixed-pages-check): order of broken labels, a label under its value, a mention above it', () => {
  const N = { ...RULES, audience_patterns: ['international=international (?:students?|applicants?)|for international', 'domestic=domestic|commonwealth supported|australian citizens'], fee_role_patterns: ['tuition=tuition fees?', 'deposit=deposit'] }
  const held = (html, amount) => typed(`<html><body><h1>Synthetic Course</h1>${html}</body></html>`, FEES, { reading: feeRead(amount, `A$${amount.toLocaleString('en-AU')}`, { year_basis: 'mapping_year_context' }), rules: N })[0].holds
  // a broken domestic label is seen although a broken international one stands further down the page
  expect(held('<p>For international applicants</p><p>Tuition fee A$23,100</p><p>Australian<br>citizens</p><p>Tuition fee A$32,900</p><p>For<br>international applicants</p><p>Tuition fee A$41,000</p>', 32900)).toEqual(['audience_ambiguous'])
  // a sentence that mentions an audience does not overrule the label above it; a line that is only the label does
  expect(held('<p>Domestic</p><p>International applicants: see the other tab</p><p>Tuition fee A$9,000</p>', 9000)).toEqual(['audience_ambiguous'])
  expect(held('<p>Domestic</p><p>Ask us</p><p>International students</p><p>Tuition fee A$42,000</p>', 42000)).toEqual([])
  // under a heading, a value whose own label stands under it
  expect(held('<h2>International students</h2><h4>Tuition fee</h4><p>A$42,000</p><p>A$9,000</p><p>Deposit</p>', 9000)).toEqual(['fee_role_ambiguous'])
  expect(held('<h2>International students</h2><h4>Tuition fee</h4><p>A$42,000</p><h4>Deposit</h4><p>A$9,000</p>', 42000)).toEqual([])
  // a label that begins beside its value and ends on the next line
  const d = typed(page('<p>Classes start</p><p>16 March 2027</p><p>13 November 2027 applications<br>close</p>'), DATED, { rules: { ...RULES, date_role_patterns: ['commencement=classes start', 'application=applications close'] } })
  expect(intake(d, '2027-11-13').holds).toEqual(['date_role_ambiguous'])
})
test('a section that prints values keeps its audience to itself (S3-Build-Acquisition 04:12); a section that only introduces the next does not', () => {
  const m = { ...view, patterns: DATED.patterns }, start = (d) => `<p>Classes start ${d} 2027</p>`
  const run = (html) => { const raw = `<html><body><h1>Synthetic Course</h1>${html}</body></html>`; return Object.fromEntries(typed(raw, m, { reading: { ...read(raw, m), international_view: true } }).map((x) => [x.value.date, x.holds])) }
  for (const tag of ['section', 'article']) {
    const I = `<${tag} class="a"><h2>International students</h2>${start('5 July')}</${tag}>`
    expect(run(`${I}<${tag}>${start('21 January')}</${tag}>`)).toEqual({ '2027-07-05': [], '2027-01-21': ['audience_unproved'] })
    expect(run(`${I}<${tag}><h3>International students</h3>${start('21 January')}</${tag}>`)).toEqual({ '2027-07-05': [], '2027-01-21': [] })
  }
  expect(run(`<section><h2>International students</h2><p>Dates and fees</p></section><section>${start('5 July')}</section>`)).toEqual({ '2027-07-05': [] })
  expect(run(`<section><h2>International students</h2><section>${start('1 March')}</section><section>${start('5 July')}</section></section>`)).toEqual({ '2027-03-01': [], '2027-07-05': [] })
})
// Engine-TypedCandidateAdmission (offline preparation): only direct proof may ever be admitted; every other candidate is for the report
test('first-year and annual fees are never mixed, whichever wording a setting counts as annual (Programme Control D-CQU-2)', () => {
  const ALL = ['first_year=first[- ]year|1st[- ]year|year (?:1|one)']  // the platform's own wording
  const run = (line, period, period_patterns, fee_role_patterns = ['tuition=tuition fee', 'neutral=indicative|first[- ]year|annual|per year'], first_year_patterns = ALL) => {
    const raw = `<html><body><h1>Synthetic Course</h1><h2>International students</h2><p>${line}</p></body></html>`
    const c = typed(raw, { ...view, fee: { period }, patterns: {} }, { reading: feeRead(30000, 'A$30,000', { period, year_basis: 'quote', year_quote: '2027' }), rules: { ...RULES, audience_patterns: ['international=international students', 'domestic=domestic'], fee_role_patterns, currency_patterns: ['AUD=A[$]'], period_patterns, first_year_patterns, note_patterns: ['note=superseded'] } }).find((x) => x.field === 'fees')
    return [c.proof.direct, c.value.basis, c.proof.words]
  }
  const FIRST = '2027 indicative first-year tuition fee A$30,000', EACH = '2027 annual tuition fee A$30,000', BOTH = '2027 annual first-year tuition fee A$30,000', NONE = '2027 tuition fee A$30,000'
  const own = ['first_year=first[- ]year', 'annual=annual|per year'], mixed = ['first_year=first[- ]year', 'annual=first[- ]year|annual|per year']
  expect(run(FIRST, 'first_year', own)).toEqual([true, 'first_year', []]); expect(run(EACH, 'annual', own)).toEqual([true, 'annual', []]); expect(run(EACH, 'year', own)[0]).toBe(true)
  for (const [line, period] of [[FIRST, 'annual'], [FIRST, 'year'], [EACH, 'first_year'], [BOTH, 'annual'], [BOTH, 'first_year'], [NONE, 'annual'], [NONE, 'first_year']]) expect([line, period, run(line, period, own)[0]]).toEqual([line, period, false])
  for (const period of ['annual', 'year', 'first_year']) expect([period, run(FIRST, period, mixed)[0]]).toEqual([period, false])  // a setting that counts "first year" as annual proves neither
  for (const period of ['annual', 'year']) {
    expect(run(EACH, period, ['annual=first[- ]year|annual'])[0]).toBe(true); expect(run(FIRST, period, ['annual=first[- ]year|annual'])[0]).toBe(false)
    expect(run(EACH, period, own, undefined, [])).toEqual([false, period, ['(first_year_rule)']])  // no platform wording: nothing is direct, whatever the university's lists name
  }
  expect(run(FIRST, 'annual', ['annual=first[- ]year|annual'], ['tuition=tuition fee', 'first_year=first[- ]year'])[0]).toBe(false)  // as a fee meaning it is held
  // Programme Control #3177: 24 cases where a university's lists claim or miss part of the wording. None is direct for a wrong basis; with the wording in its own list all 24 are right
  const WRONG = ['annual=first[- ]year|1st[- ]year|year 1|annual|per year', 'first_year=year one'], RIGHT = ['first_year=first[- ]year|1st[- ]year|year 1', 'annual=annual|per year']
  for (const said of ['first-year', 'first year', '1st year', '1st-year', 'year 1', 'annual', 'per year']) for (const period of ['annual', 'year', 'first_year']) {
    const line = `2027 ${said} tuition fee A$30,000`, yearly = said === 'annual' || said === 'per year', ok = yearly === (period !== 'first_year')
    expect([said, period, run(line, period, RIGHT)[0]]).toEqual([said, period, ok])
    expect([said, period, run(line, period, WRONG)[0]]).toEqual([said, period, ok && yearly])
  }
  expect(run(FIRST, 'annual', ['annual=first[- ]year|annual', 'first_year=year 1'])[0]).toBe(false)
  expect(run('2027 year 1 tuition fee A$30,000', 'year', ['annual=year 1|annual', 'first_year=first[- ]year'])[0]).toBe(false)
  expect(run('2027 1st year tuition fee A$30,000', 'annual', ['annual=1st year|annual', 'first_year=first[- ]year'])[0]).toBe(false)
})

test('direct proof: the audience and the meaning are named where the value stands; nearness, a mention or a negation is never enough', () => {
  const m = { ...view, fee: { period: 'annual' }, patterns: {} }, N = { ...RULES, audience_patterns: ['international=international(?: students?)?', 'domestic=domestic(?: students?)?|commonwealth supported'], fee_role_patterns: ['tuition=tuition fees?', 'deposit=deposit'], first_year_patterns: ['first_year=first[- ]year|1st[- ]year|year (?:1|one)'], period_patterns: ['annual=per year', 'semester=per semester'], note_patterns: ['note=superseded|withdrawn|no longer (?:valid|current|apply)|correction|example only|not (?:yet )?(?:current|valid|final|confirmed)|(?:above|below|preceding|previous|following) (?:fees?|dates?|amounts?|values?|figures?|prices?|course)|(?:fees?|dates?|amounts?|values?|figures?|prices?) (?:above|below)'] }
  const run = (html, ctx = {}) => { const raw = `<html><body><h1>Synthetic Course</h1>${html}</body></html>`, c = typed(raw, m, { reading: feeRead(42000, 'A$42,000', { year_basis: 'mapping_year_context' }), rules: N, ctx })[0]; return [c.disposition, c.proof.direct, c.proof.audience, c.proof.role] }
  const F = '<p>Tuition fee per year A$42,000</p>'
  for (const [name, html, want] of [
    ['heading, label on the line', `<h2>International students</h2>${F}`, ['candidate', true, 'heading', 'line']], ['both on the line', '<p>International students tuition fee per year: A$42,000</p>', ['candidate', true, 'own', 'line']],
    ['column', '<table><tr><th></th><th>International</th><th>Domestic</th></tr><tr><td>Tuition fee per year</td><td>A$42,000</td><td>A$9,000</td></tr></table>', ['candidate', true, 'own', 'line']], ['the page names no audience', F, ['candidate', false, 'page', 'line']],
    ['one word, alone in a heading', `<h2>International</h2>${F}`, ['candidate', true, 'heading', 'line']], ['one word inside another heading', `<h2>International rankings</h2>${F}`, ['candidate', false, 'heading', 'line']], ['one word beside its value', '<table><tr><th></th><th>Tuition fee per year</th></tr><tr><td>International</td><td>A$42,000</td></tr></table>', ['candidate', true, 'own', 'column']],
    ['one word inside a course name on the line', '<p>International Business tuition fee: A$42,000</p>', ['candidate', false, 'own', 'line']], ['a word of the heading no list names', `<h2>International students fees 2027</h2>${F}`, ['candidate', false, 'heading', 'line']],
    ['a plain line above', `<p>International students</p>${F}`, ['candidate', false, 'label', 'line']], ['a mention between heading and value', `<h2>International students</h2><p>International students welcome</p>${F}`, ['candidate', false, 'label', 'line']],
    ['the meaning only from a heading', '<h2>International students</h2><h3>Tuition fee</h3><p>A$42,000 per year</p>', ['candidate', false, 'heading', 'heading']],
    ['a negated heading', `<h2>Not available to international students</h2>${F}`, ['candidate', false, 'heading', 'line']], ['a negated line', '<p>Tuition fee for non international students: A$42,000</p>', ['candidate', false, 'own', 'line']],
    ['domestic', `<h2>Domestic students</h2>${F}`, ['hold', false, 'heading', 'line']],
  ]) expect([name, run(html)]).toEqual([name, want])
  expect(run(`<h2>International students</h2>${F}`, { mapping_digest: null }).slice(0, 2)).toEqual(['hold', false])
})
test('a page that names no audience is direct proof only through a view the mapping declares, never through a word such as a course title', () => {
  const raw = '<html><body><h1>Master of International Business</h1><div id="fees"><p>Tuition fee 2027: A$42,000 per year</p></div></body></html>', full = { ...RULES, audience_patterns: ['international=international students', 'domestic=domestic students'], fee_role_patterns: ['tuition=tuition fee'], first_year_patterns: ['first_year=first[- ]year|1st[- ]year|year (?:1|one)'], period_patterns: ['annual=per year'], note_patterns: ['note=superseded|withdrawn|no longer (?:valid|current|apply)|correction|example only|not (?:yet )?(?:current|valid|final|confirmed)|(?:above|below|preceding|previous|following) (?:fees?|dates?|amounts?|values?|figures?|prices?|course)|(?:fees?|dates?|amounts?|values?|figures?|prices?) (?:above|below)'] }
  const run = (page_view, url) => { const c = typed(raw, { page_view, fee: { period: 'annual' }, patterns: { fee: 'Tuition fee {year}: A[$]([0-9,]+)' } }, { rules: full, ctx: { url } })[0]; return [c.disposition, c.proof.direct, c.proof.audience] }
  const data = { type: 'data_path', template: '/data/{year}/intl/{slug}' }
  expect(run({ marker: 'International' }, 'https://u.invalid/c')).toEqual(['candidate', false, 'page'])
  expect(run({ type: 'intl_url' }, 'https://u.invalid/c')).toEqual(['candidate', false, 'page'])
  expect(run(data, 'https://u.invalid/data/2027/intl/mib')).toEqual(['candidate', true, 'view'])
  for (const u of ['https://u.invalid/data/2027/dom/mib', 'https://u.invalid/c', null]) expect([u, run({ ...data, marker: 'International' }, u)[1]]).toEqual([u, false])
})
test('direct proof leaves no word over, names what is left, and never rests on a link or a button', () => {
  const m = { ...view, fee: { period: 'annual' }, patterns: {} }, who = ['international=international students?', 'domestic=domestic students?|commonwealth supported']
  const run = (html, fees = ['tuition=tuition fees?']) => { const raw = `<html><body><h1>Synthetic Course</h1>${html}</body></html>`, c = typed(raw, m, { reading: feeRead(42000, 'A$42,000', { year_basis: 'mapping_year_context' }), rules: { ...RULES, audience_patterns: who, fee_role_patterns: fees, first_year_patterns: ['first_year=first[- ]year|1st[- ]year|year (?:1|one)'], period_patterns: ['annual=per year', 'semester=per semester'], note_patterns: ['note=superseded|withdrawn|no longer (?:valid|current|apply)|correction|example only|not (?:yet )?(?:current|valid|final|confirmed)|(?:above|below|preceding|previous|following) (?:fees?|dates?|amounts?|values?|figures?|prices?|course)|(?:fees?|dates?|amounts?|values?|figures?|prices?) (?:above|below)'] } })[0]; return [c.proof.direct, c.proof.words] }
  const H = '<h2>International students</h2>', F = '<p>Tuition fee per year: A$42,000</p>'
  expect(run(H + F)).toEqual([true, []])
  for (const [html, words] of [[`${H}<p>Tuition fee per unit, per year: A$42,000</p>`, ['per', 'unit']], [`${H}<p>Tuition fee scholarship per year: A$42,000</p>`, ['scholarship']], [`<h2>International students fees 2027</h2>${F}`, ['fees']], [`<h2>Are you an international student?</h2>${F}`, ['Are', 'you', 'an', '?']],
    [`${H}<h3>Humanitarian visa holders</h3>${F}`, ['Humanitarian', 'visa', 'holders']], [`${H}<p>Humanitarian visa holders</p>${F}`, ['Humanitarian', 'visa', 'holders']], [`<h2>International studentship</h2>${F}`, ['~hip']]]) expect([html, ...run(html)]).toEqual([html, false, words])
  // S3-Release-QA D2 to D7 and D13 (Admin #3036), and close variants: a heading that turns, a sentence under it, a note after the value or on the next line
  for (const h of ['Unavailable to international students', 'International students are ineligible', 'International students are excluded', 'International students*', 'International students?']) expect([h, run(`<h2>${h}</h2>${F}`)[0]]).toEqual([h, false])
  for (const x of ['These figures apply to local residents only', 'These figures apply to local residents only.', 'Humanitarian visa holders are assessed separately.']) expect([x, run(`${H}<p>${x}</p>${F}`)[0]]).toEqual([x, false])
  for (const x of [' (example only)', ' (superseded)', '*', '<br>(example only)', '<br>* example only', '<br>for local residents only']) expect([x, run(`${H}<p>Tuition fee per year: A$42,000${x}</p>`)[0]]).toEqual([x, false])
  // S3-Release-QA V4-1 to V4-11 (Admin #3079): any line of the value's block, before or after it, and labels the page hides
  for (const x of ['The following figures apply only to local residents.', 'Example figures are not applicable to this course.', 'Not available in 2027', 'Only students taking a different course qualify.']) expect([x, run(`${H}<p>${x}</p>${F}`)[0]]).toEqual([x, false])
  for (const x of ['These values were superseded.', 'For the preceding course only.']) { expect([x, run(`${H}${F}<p>${x}</p>`)[0]]).toEqual([x, false]); expect([x, run(`${H}${F}<h2>About</h2><p>${x}</p>`)]).toEqual([x, [false, ['(note)']]]); expect([x, run(`<section>${H}${F}</section><p>${x}</p>`)[0]]).toEqual([x, false]); expect([x, run(`<main>${H}${F}</main><p>${x}</p>`)[0]]).toEqual([x, false]) }
  for (const a of ['hidden', 'aria-hidden="true"', 'style="display: none"', "style='color:red;visibility:hidden'"]) for (const h of [`<h2 ${a}>International students</h2>${F}`, `<div ${a}><div>x</div>${H}${F}</div>`]) expect([h, run(h)[1].includes('(hidden)')]).toEqual([h, true])
  expect(run(`<!-- ${H} -->${F}`)[0]).toBe(false)
  expect(run(`<div class="hidden-xs" data-hidden="no">${H}${F}</div>`)).toEqual([true, []])
  // the fee's basis is proved where the amount stands
  for (const [x, w] of [['Tuition fee: A$42,000', ['(basis)']], ['Tuition fee per semester: A$42,000', ['(basis)']], ['Tuition fee per year, per semester: A$42,000', ['(basis)']]]) expect([x, ...run(`${H}<p>${x}</p>`)]).toEqual([x, false, w])
  expect(run(`<h2>International students fees 2027</h2>${F}`, ['tuition=tuition fees?', 'neutral=fees?'])).toEqual([true, []])
  for (const x of ['<h3><button>International students</button></h3>', '<h3><a href="?i=1">International students</a></h3>', '<h3><span role="switch">International students</span></h3>', '<a href="?i=1">International students</a>']) expect([x, ...run(x + F)]).toEqual([x, false, ['(control)']])
  expect(run(`<details open><summary>International students</summary>${F}</details>`)).toEqual([true, []]); expect(run(`<details><summary>International students</summary>${F}</details>`)).toEqual([false, ['(hidden)']])
})
test('a campus the mapping both keeps and skips is unproved; a campus the record names needs no list entry', () => {
  const run = (keep, skip) => { const c = intake(typed(page('<p>Classes start 1 March 2027 North</p>'), { ...DATED, intake_locations: { keep, skip } }), '2027-03-01'); return [c.value.campus_scope, c.holds.includes('campus_unproved'), c.proof.words.includes('North')] }
  expect(run(['North'], ['North'])).toEqual(['unproved', true, true])
  expect(run(['North'], ['South'])).toEqual(['in_scope', false, false])
})
test('a currency sign that begins inside a word is another currency, also when the quote begins there', () => {
  const run = (printed, quote, sign = 'AUD=AUD|A[$]') => { const c = typed(page(`<p>Tuition fee ${printed}</p>`), { ...view, fee: { period: 'annual' }, patterns: {} }, { reading: feeRead(29000, quote, { year_basis: 'mapping_year_context' }), rules: { ...RULES, currency_patterns: [sign] } })[0]; return [c.value.currency, c.holds.filter((h) => h.startsWith('currency'))] }
  for (const [p, q] of [['A$29,000', 'A$29,000'], ['AUD$29,000', 'AUD$29,000'], ['AUD 29,000', 'AUD 29,000'], ['29,000AUD', '29,000AUD'], ['A$29,000', 'Tuition fee A$29,000']]) expect([p, ...run(p, q)]).toEqual([p, 'AUD', []])
  for (const [p, q] of [['CA$29,000', 'CA$29,000'], ['USA$29,000', 'Tuition fee USA$29,000'], ['CA$29,000', 'A$29,000'], ['CAD$29,000', 'CAD$29,000']]) expect([p, ...run(p, q)]).toEqual([p, null, ['currency_unproved']])
  expect(run('US$29,000', '$29,000', 'AUD=[$]')).toEqual([null, ['currency_unproved']])
  // the code printed against the amount decides, not one mentioned elsewhere in the quote
  for (const p of ['USD $29,000 (AUD equivalent shown separately)', 'CAD $29,000 (AUD)', '$29,000 USD, not AUD']) expect([p, ...run(p, p)]).toEqual([p, null, ['currency_conflict']])
  for (const p of ['AUD $29,000', '$29,000 AUD', 'FEE AUD $29,000']) expect([p, ...run(p, p)]).toEqual([p, 'AUD', []])
})
test('several dates on one line: the end of a range is never a start, and a plain list shares its label', () => {
  const holds = (html, rules = RULES) => Object.fromEntries(typed(page(html), DATED, { rules }).map((x) => [x.value.date, x.holds]))
  for (const join of ['to', '-', '–', 'until', 'to Friday']) expect([join, holds(`<p>Classes start 1 March 2027 ${join} 5 June 2027</p>`)]).toEqual([join, { '2027-03-01': [], '2027-06-05': ['date_role_ambiguous'] }])
  expect(holds('<p>Start dates: 1 March 2027, 5 July 2027 and 4 October 2027</p>')).toEqual({ '2027-03-01': [], '2027-07-05': [], '2027-10-04': [] })
  expect(holds('<p>Classes start 1 March 2027, campus tour 5 June 2027</p>')).toEqual({ '2027-03-01': [], '2027-06-05': ['date_role_ambiguous'] })
})
test('a column heading that says nothing about the date is configuration, and counts only as the whole heading', () => {
  const t = (head) => `<table><tr><th>Item</th><th>${head}</th></tr><tr><td>Classes start</td><td>1 March 2027</td></tr><tr><td>Applications close</td><td>21 January 2027</td></tr></table>`, N = { ...RULES, date_role_patterns: [...RULES.date_role_patterns, 'neutral=dates?'] }
  const get = (head, rules) => { const r = typed(page(t(head)), DATED, { rules }); return [intake(r, '2027-03-01').holds, intake(r, '2027-01-21').holds] }
  expect(get('Date', N)).toEqual([[], ['date_role_application']])
  for (const [head, rules] of [['Date', RULES], ['Census date', N], ['Date of census', N]]) expect([head, get(head, rules)]).toEqual([head, [['date_role_unproved'], ['date_role_unproved']]])
})
test('a date printed in several places keeps a role only when every place agrees', () => {
  const start = '<p>Classes start 1 March 2027</p>', event = '<h2>Upcoming events</h2><p>1 March 2027</p>'
  expect(typed(page(start + start), DATED)[0].disposition).toBe('candidate')
  for (const p of [start + event, event + start]) expect(typed(page(p), DATED)[0].holds).toEqual(['date_role_ambiguous'])
  expect(typed(page('<p>Classes start 1 March 2027</p><h2>Upcoming events</h2><p>21 March 2027</p>'), DATED).map((x) => x.holds)).toEqual([[], ['date_role_event']])
})
test('a stated month never takes a calendar date of another month (Rule B)', () => {
  const m = (months) => ({ ...view, year_context: [{ source: 'text', re: '{year}' }], patterns: { intakes: [{ kind: 'month', re: '(?<month>February|March) {year}' }] }, calendar: { year: YEAR, months, periods: { 'Semester 1': '2027-03-01' } } })
  const p = page('<div>Start dates</div><div>February 2027</div>'), q = page('<div>Start dates</div><div>March 2027</div>')
  expect(typed(p, m({ February: 'Semester 1' }))[0].holds).toEqual(['calendar_month_mismatch'])
  expect(typed(p, m({ March: 'Semester 1' }))[0].holds).toEqual(['date_not_resolved'])
  expect(typed(q, m({ March: 'Semester 1' }))[0]).toMatchObject({ disposition: 'candidate', value: { date: '2027-03-01', date_role_basis: 'official_calendar' } })
})
test('lineage is carried, and what the caller did not send is named', () => {
  const m = { ...DATED }
  const [a] = typed(page('<p>Classes start 1 March 2027</p>'), m)
  expect(a).toMatchObject({ v: 'typed-candidate-v1', evidence: { evidence_id: 'e-1', role: 'course_page', quote: '1 March 2027', line: 'Classes start 1 March 2027' }, mapping: { version: 7, digest: 'd-1' }, reader: { build: 'b-1' }, missing: [] })
  const [b] = typed(page('<p>Classes start 1 March 2027</p>'), m, { ctx: { mapping_digest: undefined } })
  expect(b).toMatchObject({ disposition: 'hold', holds: ['lineage_missing'], missing: ['mapping_digest'] })
  for (const k of ['provider_id', 'evidence_id', 'source_sha256', 'evidence_role', 'mapping_id', 'mapping_version', 'reader_build'])
    expect(typed(page('<p>Classes start 1 March 2027</p>'), m, { ctx: { [k]: undefined } })[0]).toMatchObject({ disposition: 'hold', holds: ['lineage_missing'], missing: [k] })
  const [c] = typed(page('<p>Classes start 1 March 2027</p>'), m, { ctx: { course_id: undefined } })
  expect(c).toMatchObject({ missing: [], identity: { course_id: null } })
})
test('the container names the evidence and the source hash itself, never from the job settings', () => {
  const src = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
  expect(src).toMatch(/\{ \.\.\.\(j\.typed\.context \|\| \{\}\), url: j\.url \|\| null, source_sha256: want, evidence_id: rid \|\| undefined, target_year: year \}/)
})
test('the older reading keeps its shape, and the module holds no catalogue value', () => {
  const r = read(page('<p>Classes start 1 March 2027</p>'), DATED)
  expect(r.intakes).toEqual([{ period: '1 March', campus: '', date: '2027-03-01', year: 2027, kind: 'dated', quote: '1 March 2027' }])
  const src = fs.readFileSync(dir + 'typed-candidates.ts', 'utf8')
  expect(src).not.toMatch(/https?:\/\/|curtin|sturt|jilin|\bAUD\b|\bCRICOS\b.*\d{6}/i)
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('coverage-sweep/typed-candidates.ts ./reader/')
})
test('the gateway passes typed settings for the item\'s own university only, and names the university, the evidence and the build itself', () => {
  const w = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
  expect(w).toContain('m.route === "fields_v1" && it.provider_id && m.settings?.typed?.[it.provider_id] ? { typed:')
  expect(w).toMatch(/context: \{ \.\.\.\(m\.settings\.typed\[it\.provider_id\]\.context \|\| \{\}\), provider_id: it\.provider_id, evidence_id: it\.evidence_id, reader_build:/)
})
