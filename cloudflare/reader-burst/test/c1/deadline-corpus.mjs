// Untether-Core C1 deadline operations: invented pages and layouts (no university's words), each read by today's database functions once to record
// today's answer (deadline-goldens.json, made by the read-only SELECT in deadline-goldens.sql), and by the container operations in the spec.
import { DATE_FORMATS } from './term-corpus.mjs'
export { ENGLISH, DATE_FORMATS } from './term-corpus.mjs'

const ROW = ['row={term} applications close {close}', 'term=Term A', 'term=Term B', 'term=Term C', 'start=intake']
const ROW_SCOPED = ['row={term}: {close}', 'scope=Example key dates for international students', 'term=Term A', 'term=Term B', 'start=intake']
const ROW_YEAR = ['row={term} {year} closes {close}', 'term=Term A', 'term=Term B', 'non_target=Term X', 'start=intake']
const ROW_START = ['row={term} | starts {start} | closes {close}', 'term=Term A', 'term=Term B', 'start=row']
const ROW_MARKER = ['row={term} closes {close}', 'term=Term A', 'term=Term B', 'marker=*', 'marker_note=* Closing dates may move', 'exclude=research', 'start=intake']

const page = (...lines) => lines.join('\n')
/** Term-row cases: [id, layout, text, year, terms, start]. */
export const TERM_ROW_CASES = [
  ['basic-a', ROW, page('Example University', '', 'Term A applications close 15 January 2027', 'Term B applications close 30 April 2027', 'Term C applications close 31 August 2027'), 2027, ['Term A'], '2027-02-22'],
  ['basic-ab-conflict', ROW, page('Term A applications close 15 January 2027', 'Term B applications close 30 April 2027'), 2027, ['Term A', 'Term B'], '2027-02-22'],
  ['basic-ab-same', ROW, page('Term A applications close 15 January 2027', 'Term B applications close 15 January 2027'), 2027, ['Term A', 'Term B'], '2027-02-22'],
  ['missing-term', ROW, page('Term A applications close 15 January 2027'), 2027, ['Term B'], '2027-06-01'],
  ['repeated-row', ROW, page('Term A applications close 15 January 2027', 'Term A applications close 20 January 2027'), 2027, ['Term A'], '2027-02-22'],
  ['unknown-term', ROW, page('Term A applications close 15 January 2027', 'Term Z applications close 30 April 2027'), 2027, ['Term A'], '2027-02-22'],
  ['no-rows', ROW, page('Nothing about dates here.'), 2027, ['Term A'], '2027-02-22'],
  ['unproved-date', ROW, page('Term A applications close soon'), 2027, ['Term A'], '2027-02-22'],
  ['case-and-spaces', ROW, page('  term a   APPLICATIONS close   15 January 2027  '), 2027, ['Term A'], '2027-02-22'],
  ['other-format', ROW, page('Term A applications close January 15, 2027'), 2027, ['Term A'], '2027-02-22'],
  ['scoped', ROW_SCOPED, page('Example key dates for domestic students', 'Term A: 1 December 2026', '', 'Example key dates for international students', 'Term A: 15 November 2026', '', 'Term B: 15 March 2027', 'Other heading', 'Term B: 1 April 2027'), 2027, ['Term A', 'Term B'], '2027-02-22'],
  ['scoped-b', ROW_SCOPED, page('Example key dates for international students', 'Term A: 15 November 2026', 'Term B: 15 March 2027'), 2027, ['Term B'], '2027-06-01'],
  ['scope-missing', ROW_SCOPED, page('Term A: 15 November 2026'), 2027, ['Term A'], '2027-02-22'],
  ['scope-twice', ROW_SCOPED, page('Example key dates for international students', 'Term A: 15 November 2026', 'Example key dates for international students', 'Term A: 1 December 2026'), 2027, ['Term A'], '2027-02-22'],
  ['scope-inline-only', ROW_SCOPED, page('See example key dates for international students below', 'Term A: 15 November 2026'), 2027, ['Term A'], '2027-02-22'],
  ['year-rows', ROW_YEAR, page('Term A 2026 closes 15 January 2026', 'Term A 2027 closes 14 January 2027', 'Term X 2027 closes 1 March 2027', 'Term B 2027 closes 30 April 2027'), 2027, ['Term A'], '2027-02-22'],
  ['year-other-only', ROW_YEAR, page('Term A 2026 closes 15 January 2026'), 2027, ['Term A'], '2027-02-22'],
  ['start-row', ROW_START, page('Term A | starts 22 February 2027 | closes 15 January 2027', 'Term B | starts 7 June 2027 | closes 30 April 2027'), 2027, ['Term B'], '2027-06-07'],
  ['start-row-different', ROW_START, page('Term A | starts 22 February 2027 | closes 15 January 2027'), 2027, ['Term A'], '2027-03-01'],
  ['start-row-unproved', ROW_START, page('Term A | starts late February | closes 15 January 2027'), 2027, ['Term A'], '2027-02-22'],
  ['marker-proved', ROW_MARKER, page('Term A closes 15 January 2027*', 'Term B closes 30 April 2027', '* Closing dates may move'), 2027, ['Term A'], '2027-02-22'],
  ['marker-unproved', ROW_MARKER, page('Term A closes 15 January 2027*', 'Term B closes 30 April 2027'), 2027, ['Term A'], '2027-02-22'],
  ['marker-not-used', ROW_MARKER, page('Term B closes 30 April 2027'), 2027, ['Term B'], '2027-06-07'],
  ['excluded-row', ROW_MARKER, page('Term A closes 15 January 2027 for research degrees'), 2027, ['Term A'], '2027-02-22'],
  ['label-unsupported', ROW, page('Term A applications close 15 January 2027'), 2027, ['Term Q'], '2027-02-22'],
  ['duplicate-terms', ROW, page('Term A applications close 15 January 2027'), 2027, ['Term A', 'Term A'], '2027-02-22'],
  ['ab-crossing-lines', ROW, page('Term A applications close 15 January 2027', '', '', 'Term B applications close 15 January 2027'), 2027, ['Term B', 'Term A'], '2027-02-22'],
]

const BLOCK = ['block_heading={term} {year} key dates', 'line_order=label_date', 'separator=: ', 'deadline_label=Applications close', 'start_label=Classes start',
  'term=Term A', 'term=Term B', 'term=Term C']
const BLOCK_DL = ['block_heading=Key dates: {term}', 'line_order=date_label', 'separator= - ', 'deadline_label=Applications close', 'start_label=Classes start', 'term=Term A', 'term=Term B']
const RELATIVE = ['audience_line=International applicants', 'start_heading=Start dates {year}', 'relative_term=Term A', 'relative_term=Term B|Term B start',
  'relative_offset=of the previous year|-1', 'relative_offset=of the same year|0', 'stop=Domestic applicants', 'deny=research']
/** Central cases: [id, layout, text, year]. */
export const CENTRAL_CASES = [
  ['block', BLOCK, page('Example key dates', '', 'Term A 2027 key dates', 'Applications close: 15 January 2027', 'Classes start: 22 February 2027', '', 'Term B 2027 key dates', 'Applications close: 30 April 2027',
    'Classes start: 7 June 2027', 'Term C 2026 key dates', 'Applications close: 30 August 2026', 'Classes start: 20 September 2026'), 2027],
  ['block-conflict', BLOCK, page('Term A 2027 key dates', 'Applications close: 15 January 2027', 'Applications close: 20 January 2027', 'Classes start: 22 February 2027'), 2027],
  ['block-triple', BLOCK, page('Term A 2027 key dates', 'Applications close: 15 January 2027', 'Applications close: 20 January 2027', 'Applications close: 25 January 2027', 'Classes start: 22 February 2027'), 2027],
  ['block-missing-start', BLOCK, page('Term A 2027 key dates', 'Applications close: 15 January 2027', 'Orientation: 15 February 2027'), 2027],
  ['block-twice', BLOCK, page('Term A 2027 key dates', 'Applications close: 15 January 2027', 'Classes start: 22 February 2027', 'Term A 2027 key dates', 'Applications close: 20 January 2027', 'Classes start: 22 February 2027'), 2027],
  ['block-extra-field', BLOCK, page('Term A 2027 key dates', 'Applications close: 15 January 2027: late', 'Applications close: 16 January 2027', 'Classes start: 22 February 2027'), 2027],
  ['block-label-case', BLOCK, page('Term A 2027 key dates', 'APPLICATIONS CLOSE: 15 January 2027', 'classes start: 22 February 2027'), 2027],
  ['block-date-label', BLOCK_DL, page('Key dates: Term A', '15 January 2027 - Applications close', '22 February 2027 - Classes start', 'Key dates: Term B', '30 April 2027 - Applications close', '7 June 2027 - Classes start'), 2027],
  ['block-heading-not-exact', BLOCK, page('  Term A 2027 key dates  ', 'Applications close: 15 January 2027', 'Classes start: 22 February 2027', 'Term A 2027 key dates (updated)', 'Applications close: 15 January 2027', 'Classes start: 22 February 2027'), 2027],
  ['relative', RELATIVE, page('International applicants', 'Term A 15 November of the previous year', 'Term B 30 April of the same year', 'Term B 30 April of the same year for research', 'Domestic applicants', 'Term A 1 December of the previous year',
    '# Start dates', 'Start dates 2027', 'Term A 22 February 2027', 'Term B start 7 June 2027', '# Other'), 2027],
  ['relative-conflict', RELATIVE, page('International applicants', 'Term A 15 November of the previous year', 'Term A 20 November of the previous year', 'Start dates 2027', 'Term A 22 February 2027'), 2027],
  ['relative-start-conflict', RELATIVE, page('International applicants', 'Term A 15 November of the previous year', 'Start dates 2027', 'Term A 22 February 2027', 'Term A 1 March 2027'), 2027],
  ['relative-no-heading', RELATIVE, page('International applicants', 'Term A 15 November of the previous year', 'Start dates 2026', 'Term A 22 February 2026'), 2027],
]
/** Joins for the central cases: [central case id, intake terms, intake start]. */
export const CENTRAL_JOINS = [
  ['block', ['Term A'], '2027-02-22'], ['block', ['Term B'], '2027-06-07'], ['block', ['Term A', 'Term B'], '2027-02-22'], ['block', ['Term C'], '2026-09-20'], ['block', ['Term A'], '2027-03-01'],
  ['block-twice', ['Term A'], '2027-02-22'], ['block-conflict', ['Term A'], '2027-02-22'], ['block-date-label', ['Term B'], '2027-06-07'], ['relative', ['Term A'], '2027-02-22'], ['relative', ['Term B start'], '2027-06-07'],
]

const sql = (s) => `'${String(s).replace(/'/g, "''")}'`
const arr = (a) => `array[${a.map(sql).join(', ')}]::text[]`
const jlist = (a) => `${sql(JSON.stringify(a))}::jsonb`
/** The read-only SELECT that records today's answers: pure IMMUTABLE functions on these invented inputs, nothing read from or written to a table. */
export function goldenSql() {
  const fmts = jlist(DATE_FORMATS)
  const tr = TERM_ROW_CASES.map(([id, lay, text, year, terms, start]) => `(${sql(id)}, ${jlist(lay)}, ${sql(text)}, ${year}, ${arr(terms)}, ${sql(start)}::date)`)
  const ce = CENTRAL_CASES.map(([id, lay, text, year]) => `(${sql(id)}, ${jlist(lay)}, ${sql(text)}, ${year})`)
  return `with f(fmts) as (select ${fmts}),
tr(id, lay, txt, yr, terms, st) as (values\n${tr.join(',\n')}),
ce(id, lay, txt, yr) as (values\n${ce.join(',\n')}),
a as (select 'term_row:' || tr.id k, security.term_rows_select_v1(security.term_rows_read_v1(tr.txt, security.term_row_layout_v1(tr.lay) || jsonb_build_object('date_formats', f.fmts, 'source', tr.lay), tr.yr),
        security.term_row_layout_v1(tr.lay) || jsonb_build_object('date_formats', f.fmts, 'source', tr.lay), tr.terms, tr.st) v from tr, f
      union all
      select 'central:' || ce.id, coalesce((select jsonb_agg(to_jsonb(c)) from security.central_term_dates_v1(ce.txt, security.reader_layout_v1(ce.lay) || jsonb_build_object('date_formats', f.fmts), ce.yr) c), '[]'::jsonb) from ce, f)
select jsonb_object_agg(k, v) from a;`
}
