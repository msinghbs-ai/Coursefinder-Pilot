// Guards: CF-247 s1581 (SS-Pilot finding 3 Dec 2026 17:55; ONDEMAND workflow v1.2 §23.2): one text preparation (prepareText, text-prep-v2) for the edge
// engine and the reader container, with each table row on one line; readFields says why nothing was read (no_fee_pattern, no_intake_pattern); intake
// patterns by kind (dated, row, named), year-anchored (C32); a month-only kind is refused pending the Platform Admin's decision; mappings qualify
// against the pilot's parsed evidence before admission.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
const M = fs.readFileSync('supabase/migrations/20261213045000_cf247_s1581_mapping_intakes_qualify.sql', 'utf8')
const MURDOCH_V1 = {
  patterns: { intake: '(Semester|Trimester) ([0-9]), {year}\\s+(Murdoch|Mandurah|Rockingham)[^\\n]{0,40}?\\bYes\\b' },
  intake_locations: { keep: ['Murdoch', 'Mandurah', 'Rockingham'], skip: ['OUA', 'Singapore', 'Dubai'] },
  calendar: { year: 2027, periods: { 'Semester 1': '2027-02-22', 'Semester 2': '2027-07-26' } },
}

test('a table row is one line, so the Murdoch v1 intake pattern reads the start-dates table (pilot parity)', () => {
  const html = fs.readFileSync('tests/fixtures/ondemand/murdoch-start-dates-table.html', 'utf8')
  const t = od.prepareText(html)
  expect(t).toContain('Semester 1, 2027 Murdoch Yes Yes No')
  expect(t.split('\n')).toContain('Semester 2, 2027 Murdoch Yes Yes No')
  const r = od.readIntakesV2(t, MURDOCH_V1, 2027)
  expect(r.status).toBe('read')
  // the pilot read Semester 1 and Semester 2 2027 at Murdoch (2028 rows are another year; Singapore is skipped)
  expect(r.rows.map((x) => [x.period, x.campus, x.date])).toEqual([['Semester 1', 'Murdoch', '2027-02-22'], ['Semester 2', 'Murdoch', '2027-07-26']])
  expect(od.plainText).toBe(od.prepareText)
})

test('markdown tables and entities prepare the same way', () => {
  expect(od.prepareText('| Semester 1, 2027 | Murdoch | Yes |\n|---|---|---|\n| **A$1,000** | x |')).toBe('Semester 1, 2027 Murdoch Yes\nA$1,000 x')
  expect(od.prepareText('<p>2027&nbsp;&#36;37,800 &amp; more</p>')).toBe('2027 $37,800 & more')
})

test('nothing read is never silent: no_fee_pattern, no_intake_pattern, no_match', () => {
  const f = od.readFields('Start date February, July', {}, 2027, null, '')
  expect(f.fee_status).toBe('no_fee_pattern')
  expect(f.fee_refused).toBe('no_fee_pattern')
  expect(f.intake_status).toBe('no_intake_pattern')
  expect(f.intake_month_only_seen).toBe(true)
  expect(od.readFields('nothing here', MURDOCH_V1, 2027, null, '').intake_status).toBe('no_match')
})

test('intake kinds: dated takes the page date; named takes the calendar date only (Rule B); a month-only kind cannot be saved', () => {
  const m = { patterns: { intakes: [
    { kind: 'dated', re: '(?<period>Session) (?<num>\\d) \\((?<day>\\d{1,2}) (?<month>[A-Za-z]{3,9}) (?<year>{year})\\)' },
    { kind: 'named', re: '(?<period>(?:Autumn|Spring|Summer) Session) (?<year>{year})' },
  ] }, calendar: { year: 2027, periods: { 'Autumn Session': '2027-02-22' } } }
  const r = od.readIntakesV2('North Ryde: Session 1 (22 February 2027) Session 2 (26 July 2027)\nAutumn Session 2027 Spring Session 2027', m, 2027)
  expect(r.rows.map((x) => [x.kind, x.period, x.date])).toEqual([['dated', 'Session 1', '2027-02-22'], ['dated', 'Session 2', '2027-07-26'],
    ['named', 'Autumn Session', '2027-02-22'], ['named', 'Spring Session', null]])
  expect(M).toContain("a month-only pattern waits for the Platform Admin decision (C32 / Rule B)")
  expect(M).toContain("not security.pattern_year_anchored_v1(x->>'re')")
})

test('qualification against the pilot: no fee may differ; coverage and intake agreement by setting; a passing draft is saved qualified', () => {
  expect(M).toContain("security.pipeline_num_v1('mapping.qualify_fee_disagree_max', 0)")
  expect(M).toContain("security.pipeline_num_v1('mapping.qualify_intake_agree_min', 0.9)")
  expect(M).toContain("security.uni_adapter_mapping_save_v1(p_provider, v.mapping, 'qualified'")
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
