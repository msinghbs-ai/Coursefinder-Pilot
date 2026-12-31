// Guards: CF-247 s2363 FeeSchedule-YearFromTablesStatement (COORD-S1 releases 648 and 651): a stored fee list that names its codes may take its year and audience from the university's own one sentence for the tables that
// follow it, judged by printed places. The worker's own reader on an invented two-column list, and the source contract. Off until the rule is set.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const S = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8'), T = fs.readFileSync('supabase/functions/fee-schedule-etl/tables-statement.ts', 'utf8')
const load = (src, names) => new Function(transformSync(src.replace(/^export /gm, ''), { loader: 'ts' }).code + `\nreturn { ${names} }`)()
const R = load(T, 'tablesStatementRead, tablesStatementConfigured, followsStatement').tablesStatementRead
const P = load(S.slice(S.indexOf('export function schedulePeriodRx'), S.indexOf('export function retainedScheduleYearContext')), 'statementPeriodRx').statementPeriodRx
const dir = 'supabase/migrations/', sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2361_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '')

const c = (x, y, s, w = s.length * 3) => ({ x, y, w, h: 6, s })
const SAY = 'Fees listed in the tables below are for international students starting in 2031.'
// two columns: the sentence at the left, low on the page; one table to its right and higher; one below it; one above it at the left
const table = (x, y, rows, head = 'Fee per sem') => [c(x, y, 'Course name'), c(x + 150, y, 'Code'), c(x + 200, y, head), ...rows.flatMap(([title, k, a], i) => [c(x, y - 14 * (i + 1), title), c(x + 150, y - 14 * (i + 1), k), c(x + 200, y - 14 * (i + 1), a)])]
const pages = (say = SAY, more = [], head) => [{ page: 1, cells: [...table(20, 780, [['Diploma of Before', '000001A', '$15,000']]), c(20, 500, say, 300), ...table(20, 400, [['Diploma of Below', '000002B', '$16,000']]),
  ...table(600, 800, [['Diploma of Beside', '000003C', '$9242'], ['Bachelor of Beside', '000004D', '$17,000']], head), ...more] }, { page: 2, cells: table(20, 800, [['Master of Later', '000005E', '$18,000']]) }]
const rules = (o = {}) => ({ patterns: ['listed in the tables below are for international students starting in {year}'], other: [/\bdomestic\b/i], period: P('semester', { semester: [/fee per sem\b/i] }), header: 'Fee per sem', cells: [/^\$\d{1,3}(,\d{3})+$/, /^\$\d{4}$/], range: [12000, 150000], exclude: [], ...o })
const all = ['000001A', '000002B', '000003C', '000004D', '000005E']
const read = (p, r = rules(), k = all, y = 2031) => { const o = R(p, k, y, r); return { reason: o.reason, context: o.context, rows: o.rows.map((x) => `${x.course_cricos}:${x.amount}`), held: Object.fromEntries(o.held.map((h) => [h.codes[0], h.reason])), rejected: o.rejected.length } }

test('a table beside, below or on a later page follows the sentence; a table before it does not', () => {
  const o = read(pages())
  expect(o.rows).toEqual(['000002B:16000', '000004D:17000', '000005E:18000']); expect(o.held).toEqual({ '000001A': 'ROW_BEFORE_STATEMENT' }); expect(o.context).toBe(SAY + '\nFee per sem')
  expect(o.rejected).toBe(1)  // below the common lower end, and no lowest fee of its own
  expect(read(pages(), rules({ floors: { '000003C': 9000 } })).rows).toContain('000003C:9242')
  expect(read(pages(), rules({ floors: { '000003C': 9500 } })).rows).not.toContain('000003C:9242')
})

test('the sentence stands once, for this year, for international students, about fees', () => {
  for (const [say, reason] of [['Fees are listed here.', 'STATEMENT_NOT_PRINTED'], [SAY.replace('2031', '2030'), 'STATEMENT_OTHER_YEAR'], [SAY.replace('2031.', '2031, not 2030.'), 'STATEMENT_OTHER_YEAR'],
    [SAY.replace('students', 'students') + ' Domestic students pay the same.', 'STATEMENT_NOT_THE_AUDIENCE'], [SAY.replace('Fees', 'Courses'), 'STATEMENT_NOT_ABOUT_FEES']]) expect(read(pages(say))).toMatchObject({ reason, context: null, rows: [] })
  expect(read(pages(SAY, [c(20, 300, SAY, 300)])).reason).toBe('STATEMENT_NOT_ONE')
  // stored in two pieces with a word space between them, it is one sentence; with a column gap it is not
  const at = SAY.indexOf(' are for'), pieces = (gap) => { const p = pages(); p[0].cells = p[0].cells.filter((q) => q.s !== SAY).concat(c(20, 500, SAY.slice(0, at), 100), c(120 + gap, 500, SAY.slice(at + 1), 180)); return p }
  expect(read(pieces(2)).rows).toHaveLength(3); expect(read(pieces(60)).reason).toBe('STATEMENT_NOT_PRINTED')
})

test('another audience or year after the sentence holds what comes after it; the same words before it do not', () => {
  for (const words of ['Domestic students', 'Fees for 2030']) {
    expect(read(pages(SAY, [c(600, 830, words)])).held).toMatchObject({ '000004D': 'OTHER_AUDIENCE_OR_YEAR_AFTER_STATEMENT', '000005E': 'OTHER_AUDIENCE_OR_YEAR_AFTER_STATEMENT' })
    expect(read(pages(SAY, [c(20, 600, words)])).rows).toHaveLength(3)
  }
})

test('the amount stands under the registration\'s own heading, which states the period', () => {
  expect(read(pages(SAY, [], 'Fee per week')).held).toMatchObject({ '000004D': 'AMOUNT_HEADING_NOT_ABOVE_AMOUNT' })
  expect(read(pages(SAY, [c(800, 779, 'Total')])).held).toMatchObject({ '000004D': 'AMOUNT_HEADING_NOT_ABOVE_AMOUNT' })
  expect(read(pages(), rules({ period: P('semester') })).reason).toBe('STATEMENT_PERIOD_UNPROVED'); expect(read(pages(), rules({ header: undefined })).reason).toBe('STATEMENT_NEEDS_AMOUNT_HEADING')
  expect(P('semester').test('Fee per semester')).toBe(true); expect(P('first_year')).toBe(null)
})

test('a code printed twice, inside other text, or with two amounts is held', () => {
  expect(read(pages(SAY, [c(20, 200, '000004D')])).held).toMatchObject({ '000004D': 'CODE_NOT_UNIQUE_IN_LIST' }); expect(read(pages(SAY, [c(840, 772, '$1,000,000')])).held).toMatchObject({ '000004D': 'ROW_AMOUNT_NOT_ONE' })
  expect(read(pages(), rules(), ['999999Z']).held).toEqual({ '999999Z': 'CODE_NOT_PRINTED' }); expect(read(pages(SAY, [c(20, 200, 'see 000009J here')]), rules(), ['000009J']).held).toEqual({ '000009J': 'CODE_NOT_A_CELL_OF_ITS_OWN' })
})

test('a list that names no codes, a rule without the year, no words for another audience, or a copy without printed places is not read', () => {
  expect(read(pages(), rules(), []).reason).toBe('STATEMENT_LIST_NAMES_NO_CODES'); expect(read(pages(), rules({ patterns: ['tables below'] })).reason).toBe('STATEMENT_RULE_NEEDS_YEAR')
  expect(read(pages(), rules({ patterns: ['\\mtables[[:space:]]+below\\M .* in {year}'] })).rows).toHaveLength(3); expect(read(pages(), rules({ patterns: ['(tables {year}'] })).reason).toBe('STATEMENT_RULE_INVALID')
  expect(read(pages(), rules({ other: [] })).reason).toBe('STATEMENT_NEEDS_OTHER_AUDIENCE_WORDS'); expect(read([{ page: 1 }]).reason).toBe('STATEMENT_NEEDS_PRINTED_PLACES'); expect(read([]).reason).toBe('STATEMENT_NEEDS_PRINTED_PLACES')
})

test('the worker uses it only where it is set, on a stored copy with named codes that proves no year itself; otherwise as before', () => {
  for (const w of ['const byStatement = !core && !groupMode && retainedOnly && !!sc.codes?.length && !splitBlockConfigured(readRules.splitBlock) && tablesStatementConfigured(readRules.tablesStatement)', '&& !retainedScheduleYearContext(',
    'readRules.splitBlock!) : stated?.context ? stated : null;', 'if (stated.length) r.tablesStatement = stated;', '{ tables_statement: stated.reason }', 'return { numPages: pdf.numPages, pages, places };']) expect(S).toContain(w)
  expect(T.replace(/\/\/.*$/gm, '')).not.toMatch(/https?:|\b\d{6}[A-Z]\b|\b20[0-9]{2}\b/)
})

test('one rule key, no value set, every list\'s rules digest unchanged', () => {
  expect(code).toContain("('fees', 'schedule_tables_statement_patterns'"); expect(code).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set/)
  for (const w of ['s2363 read-back: the rules digest of a fee list changed', 's2363 read-back: the new rule key has a value', 'an authorised key scope for fees is open']) expect(code).toContain(w)
})
