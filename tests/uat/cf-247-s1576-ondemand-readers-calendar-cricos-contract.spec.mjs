// Guards: CF-247 s1576 (D8 acceptance finding, Platform Admin direction 3 Dec 2026 14:36 AEDT): calendar-v1 reads week-grid calendars that print the date
// before the period ("22-Feb-2027 Semester 1 Week 1", Murdoch 2027), and fields-v1 reads a course's CRICOS code the same way as the OnDemand engine
// (readCricosCodes: mapping pattern, cricos meta tag, label window), so the container and the edge engine agree.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

test('calendar-v1.1.0 reads the Murdoch 2027 week grid to the five period starts', async () => {
  const cal = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand-calendar.ts').href)
  expect(cal.CALENDAR_V1).toMatch(/^calendar-v1\.([1-9]|[1-9][0-9])\.[0-9]+$/)  // s1808: v1.2.0 keeps the Murdoch week grid
  const t = ['22-Feb-2027 Semester 1 Week 1 Week 7 Week 8', '26-Jul-2027 Semester 2 Week 1 Assessment', '11-Jan-2027 Week 8 Trimester 1 Week 1',
    '03-May-2027 Week 11 Trimester 2 Week 1 May Trimester (TM) Week 1', '23-Aug-2027 Week 5 Trimester 3 Week 1 September', '01-Mar-2027 Week 2 Semester 1 Week 2'].join('\n')
  expect(cal.readCalendar(t, 2027, []).map((x) => [x.period, x.date])).toEqual([
    ['Semester 1', '2027-02-22'], ['Semester 2', '2027-07-26'], ['Trimester 1', '2027-01-11'], ['Trimester 2', '2027-05-03'], ['Trimester 3', '2027-08-23']])
  // the earlier form still reads
  expect(cal.readCalendar('Semester 1 commences Monday 22 February 2027', 2027, [])).toEqual([
    { period: 'Semester 1', campus: null, date: '2027-02-22', quote: 'Semester 1 commences Monday 22 February 2027' }])
  // a date of another year is never read (C32)
  expect(cal.readCalendar('22-Feb-2026 Semester 1 Week 1', 2027, [])).toEqual([])
})

test('fields-v1 reads the CRICOS code as the engine does, from the page markup too', async () => {
  const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
  const m = { patterns: { cricos: 'CRICOS code[^0-9]{0,40}([0-9]{6}[A-Za-z])' } }
  const raw = '<meta name="cricos" content="119111E"><dt>CRICOS code <span title="The Commonwealth Register of Institutions and Courses for Overseas Students">i</span></dt><dd>119111E</dd>'
  const f = od.readFields(od.plainText(raw), m, 2027, null, raw)
  expect(f.cricos).toBe('119111E')
  expect(f.cricos_codes).toEqual(['119111E'])
  const S = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
  expect(S).toContain('...readFields(text, j.mapping || {}, year, j.url || null, page)')
})

// Guards: s2211 Binding-SharedPageOwnCode, releases 288 §1 and 292 §2.
// Run the container's text preparation before reading the visible label windows.
test('fields-v1 keeps wrapped codes in the label list and preserves the original identity fields', async () => {
  const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
  const read = (raw, mapping = {}) => od.readFields(od.plainText(raw), mapping, 2027, null, raw)
  for (const raw of [
    'CRICOS: 012345A,<br>067890B',
    'CRICOS: 012345A\r\n067890B',
    'CRICOS: 012345A AND 067890B',
    '<table><tr><td>CRICOS: 012345A<br>067890B</td></tr></table>',
  ]) {
    const fields = read(raw)
    expect.soft(fields.cricos_label_list, raw).toEqual(['012345A', '067890B'])
    expect.soft(fields.cricos_codes, raw).toEqual(['012345A'])
    expect.soft(fields.cricos, raw).toBe('012345A')
  }
  for (const raw of [
    '<table><tr><td>CRICOS: 012345A</td><td>1234567</td></tr></table>',
    'CRICOS: 012345A<br>CRICOS Provider Code 0012345',
    'CRICOS: 012345A,<br>Telephone 1234567',
  ]) {
    expect.soft(read(raw).cricos_codes, raw).toEqual(['012345A'])
  }
})

test('a mapping or metadata code cannot supply a missing CRICOS label or change its printed code', async () => {
  const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
  for (const [source, mapping] of [
    ['<meta name="cricos" content="012345A">', {}],
    ['Registration: 012345A', { patterns: { cricos: 'Registration: ([0-9]{6}[A-Z])' } }],
  ]) {
    const read = raw => od.readFields(od.plainText(raw), mapping, 2027, null, raw)
    const unlabelled = read(source + '<p>Course overview</p>')
    expect.soft(unlabelled.cricos, source).toBe('012345A')
    expect.soft(unlabelled.cricos_codes, source).toEqual(['012345A'])
    expect.soft(unlabelled.cricos_label_list, source).toEqual([])

    const labelled = read(source + '<p>CRICOS: 067890B</p>')
    expect.soft(labelled.cricos_codes, source).toEqual(['012345A', '067890B'])
    expect.soft(labelled.cricos_label_list, source).toEqual(['067890B'])
  }
})

// Guards: release 292 §3 (s2211). A page-wide set cannot prove that each printed CRICOS window has a code.
test('the on-demand fee gate refuses an empty CRICOS window on either side of an own-code window', async () => {
  const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
  const { Script } = await import('node:vm')
  // Exercise only the worker's identity checks, stopping before period selection, row creation and admission.
  const worker = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  const start = worker.indexOf('const codes = readCricosCodes(raw, text, nx.mapping,')
  const end = worker.indexOf('const lp = nx.mapping?.fee?.period_by_label', start)
  expect(start).toBeGreaterThanOrEqual(0)
  expect(end).toBeGreaterThan(start)
  const guard = worker.slice(start, end)
  expect(guard).not.toMatch(/\b(?:rpc|fetch|await)\b|rows\.push/)
  const script = new Script('let passed = false; for (const it of items) {\n' + guard + '\npassed = true\n}\npassed')
  const passes = raw => script.runInNewContext({
    raw, text: od.plainText(raw), nx: { mapping: {}, cricos_window: 400 },
    items: [{ course_code: '012345A' }], readCricosCodes: od.readCricosCodes, bump() {},
  }, { timeout: 1000 })

  const own = 'CRICOS: 012345A'
  const blank = 'CRICOS: Pending'
  const gap = '\n' + 'x'.repeat(410) + '\n'
  expect(passes(own)).toBe(true)
  expect(passes(own + gap + own)).toBe(true)
  expect(passes(own + ' | 067890B')).toBe(false)
  expect.soft(passes(own + '\n' + blank), 'last window empty').toBe(false)
  expect.soft(passes(blank + gap + own), 'first window empty').toBe(false)
})
