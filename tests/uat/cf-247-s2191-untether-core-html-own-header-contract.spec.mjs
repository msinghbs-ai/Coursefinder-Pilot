// Guards: CF-247 s2191 (COORD-S1 release 226 §3, Untether-Core; S1-Acceptance 05:35 (1) to (5)): a web table's rows are placed after their own table's header row (its <thead>, or its first row), so the heading walk reads that table's own header first and then the lines above it; a web table's own lines down to its header row (its title heading printed directly above it, its caption and header cells) prove the year, fee word and period as a PDF header block does; a second table whose own header names another year or period is never read under the first table's header; a table that is not read is another table, and its header cells never prove a read row (s2193, release 230 §2; S1-Acceptance 07:48); PDF and Markdown placement unchanged; no university value in code; Rule 0 §2, §4, §5 and §7.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
const ROWS_SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-rows.ts', 'utf8')
const FEE_SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
const IDX_SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-index.ts', 'utf8')
const HARNESS = fs.readFileSync('cloudflare/reader-burst/test/c1/pinned-fee-offline.ts', 'utf8')
let O
test.beforeAll(async () => { O = await loadOps() })

// invented pages: no university, address, code or amount from the catalogue
const KEYS = { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS }
const CTX = { build: 's2191', maxBytes: 1 << 20, maxPages: 10 }
const request = (html, schedule) => {
  const rules = { field: 'fees', keys: KEYS }
  return { op: 'fee_schedule_block', op_version: 1, job_id: 's2191', item_id: 's2191', evidence: { evidence_id: 's2191', sha256: sha(html), content_type: 'text/html',
    bytes_b64: Buffer.from(html).toString('base64') }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 's2191', schedule: { header: 'CRICOS', ...schedule } } }
}
const table = (head, rows, thead = true) => `<table>${thead ? '<thead>' : ''}<tr>${head.map((h) => `<th>${h}</th>`).join('')}</tr>${thead ? '</thead><tbody>' : ''}`
  + rows.map((r) => `<tr>${r.map((c) => `<td>${c}</td>`).join('')}</tr>`).join('') + `${thead ? '</tbody>' : ''}</table>`
const run = async (html, sc = { fee_year: 2027, fee_period: 'year' }) => {
  const a = await O.ops.runOp(request(html, sc), CTX)
  expect(a.ok).toBe(true)
  return { rows: a.result.rows.map((r) => [r.code, r.amount]), excluded: a.result.excluded.map((x) => [x.code, x.reason]) }
}

// S1-Acceptance (2) and (3): the first table proves 2027 annual in its own header; the second table's own header says 2026 per semester
const TWO = '<html><body><h1>Example Institute course fees</h1>'
  + table(['Course', 'CRICOS code', '2027 International Tuition Fee per year'], [['Bachelor of Alpha', '000001A', '$41,000']])
  + '<p>Continuing students</p>'
  + table(['Course', 'CRICOS code', '2026 Tuition Fee per semester'], [['Master of Beta', '000002B', '$15,750']])
  + '</body></html>'

test('(5): the second table, whose own header names another year and period, is not read under the first table\'s header; the first is read under its own', async () => {
  const r = await run(TWO)
  expect(r.rows).toEqual([['000001A', 41000]])
  expect(r.excluded).toEqual([['000002B', 'OTHER_YEAR']])
})

test('(1): the defect this replaces: placed at its table\'s start, the walk missed the first table\'s own header and bound the second table to it', () => {
  const R = O.fee.compileRules(KEYS)
  const h = O.rows.htmlRows(TWO, /CRICOS/i, false, { footnote: [], bare: [], barePrefix: '' })
  const headings = O.rows.htmlTextLines(TWO)
  const kept = O.fee.parseRows(R, h.rows).rows
  const sc = { fee_year: 2027, fee_period: 'year' }
  // the old place: the number of text lines before each row's <table>
  const starts = [...TWO.matchAll(/<table\b/gi)].map((m) => O.rows.htmlTextLines(TWO.slice(0, m.index)).length)
  const old = O.fee.bindRows(R, kept, { rows: h.rows, headings, place: (l) => starts[h.table[l]], header: (l) => h.header[l] }, sc, null)
  expect(old.rows.map((x) => x.code)).toEqual(['000002B'])
  expect(old.excluded.map((x) => [x.code, x.reason])).toEqual([['000001A', 'NO_PROVEN_HEADING']])
  // the new place: after the row's own header row, with each read table's header block
  const now = O.fee.bindRows(R, kept, { rows: h.rows, headings, place: (l) => h.at[l], header: (l) => h.header[l], tableHeads: h.blocks }, sc, null)
  expect(now.rows.map((x) => x.code)).toEqual(['000001A'])
  expect(now.excluded.map((x) => [x.code, x.reason])).toEqual([['000002B', 'OTHER_YEAR']])
})

test('two tables that each prove their own header: each row is read under its own table\'s header, never the one before', async () => {
  const html = '<body>' + table(['Course', 'CRICOS code', '2027 International Tuition Fee per year'], [['Bachelor of Alpha', '000001A', '$41,000']])
    + table(['Course', 'CRICOS code', 'Indicative 2027 international fee per year'], [['Master of Gamma', '000003C', '$43,000']], false) + '</body>'
  const R = O.fee.compileRules(KEYS)
  const h = O.rows.htmlRows(html, /CRICOS/i, false, { footnote: [], bare: [], barePrefix: '' })
  const headings = O.rows.htmlTextLines(html)
  const out = O.fee.bindRows(R, O.fee.parseRows(R, h.rows).rows, { rows: h.rows, headings, place: (l) => h.at[l], header: (l) => h.header[l], tableHeads: h.blocks },
    { fee_year: 2027, fee_period: 'year' }, null)
  // each row's heading lies inside its own table's header block
  expect(out.rows.map((x) => [x.code, x.heading.start >= h.blocks[h.table[x.line]].start && x.heading.end <= h.blocks[h.table[x.line]].end, h.table[x.line]]))
    .toEqual([['000001A', true, 0], ['000003C', true, 1]])
})

test('(4): a title heading directly above the table prints the year, the header row the period: the two prove the table as one block', async () => {
  const head = ['CRICOS', 'Course Name', 'Location', 'Annual Fee (8 subjects*)']
  const body = [['000004D', 'Bachelor of Delta', 'Campus A', '$33,600']]
  // today's year and audience gate (yearContext, unchanged) needs one proving heading in the document; it sits below the table, where the walk never reads
  const foot = '<p>All 2027 international tuition fees are annual fees.</p>'
  const titled = '<body><div class="intro"><h2>Studying on campus: International tuition fees for 2027</h2></div><div class="wrap">' + table(head, body) + '</div>' + foot + '</body>'
  expect(await run(titled)).toEqual({ rows: [['000004D', 33600]], excluded: [] })
  const h = O.rows.htmlRows(titled, /CRICOS/i, false, { footnote: [], bare: [], barePrefix: '' })
  const headings = O.rows.htmlTextLines(titled)
  expect(headings.slice(h.blocks[0].start, h.blocks[0].end)).toEqual(['Studying on campus: International tuition fees for 2027', ...head])
  expect(h.at).toEqual([h.blocks[0].end])
  // text between the heading and the table: the heading is not the table's title, so it joins no block, and nothing proves the table
  const apart = '<body><h2>Studying on campus: International tuition fees for 2027</h2><p>Fees are indicative.</p>' + table(head, body) + foot + '</body>'
  expect(await run(apart)).toEqual({ rows: [], excluded: [['000004D', 'NO_PROVEN_HEADING']] })
  // a heading never joins across an earlier table
  const across = '<body><h2>International tuition fees for 2027</h2>' + table(['Note'], [['x']]) + table(head, body) + foot + '</body>'
  expect(await run(across)).toEqual({ rows: [], excluded: [['000004D', 'NO_PROVEN_HEADING']] })
})

// release 228 §2 (S1-Acceptance 06:45 (2), (3)): a second table whose own header proves nothing never takes the first table's header cells
const FIRST = table(['Course', 'CRICOS code', '2027 Indicative Annual Tuition Fee'], [['Bachelor of Alpha', '000001A', '$41,000']])
for (const own of ['Semester Tuition Fee', '2027 Semester Tuition Fee', 'Domestic Tuition Fee', 'Study Abroad Tuition Fee', 'Total Course Tuition Fee', 'Tuition Fee']) {
  test(`release 228 §2: a second table headed "${own}" reads nothing from the first table's header ("2027 Indicative Annual Tuition Fee")`, async () => {
    const html = '<html><body><h1>Example Institute international course fees</h1>' + FIRST + '<p>Other students</p>'
      + table(['Course', 'CRICOS code', own], [['Master of Beta', '000002B', '$15,750']])
      + '<p>All 2027 international tuition fees are annual fees.</p></body></html>'  // the document's year and audience gate, below the tables (as in (4))
    const r = await run(html)
    expect(r.rows).toEqual([['000001A', 41000]])
    expect(r.rows.some(([c]) => c === '000002B')).toBe(false)
    expect(r.excluded.map(([c]) => c)).toEqual(['000002B'])
  })
}

test('release 228 §2: a title printed above several tables still counts for each of them; another table\'s header cells never do', async () => {
  const title = '<html><body><h2>International tuition fees for 2027 (annual)</h2>'
  const two = title + table(['Course', 'CRICOS code', 'Fee'], [['Bachelor of Alpha', '000001A', '$41,000']]) + '<p>Postgraduate</p>'
    + table(['Course', 'CRICOS code', 'Fee'], [['Master of Beta', '000002B', '$43,000']]) + '<p>All 2027 international tuition fees are annual fees.</p></body></html>'
  expect((await run(two)).rows).toEqual([['000001A', 41000], ['000002B', 43000]])
  // the walk passes the first table's header cells (neither heading nor boundary) and accepts no window that takes them in
  const R = O.fee.compileRules(KEYS)
  const html = '<body><h1>Example Institute international course fees</h1>' + FIRST + table(['Course', 'CRICOS code', 'Semester Tuition Fee'], [['Master of Beta', '000002B', '$15,750']]) + '</body>'
  const h = O.rows.htmlRows(html, /CRICOS/i, false, { footnote: [], bare: [], barePrefix: '' })
  const headings = O.rows.htmlTextLines(html)
  expect(h.blocks.map((b) => headings.slice(b.head, b.end))).toEqual([['Course', 'CRICOS code', '2027 Indicative Annual Tuition Fee'], ['Course', 'CRICOS code', 'Semester Tuition Fee']])
  const P = { rows: h.rows, headings, place: (l) => h.at[l], header: (l) => h.header[l], tableHeads: h.blocks }
  const sc = { fee_year: 2027, fee_period: 'year' }
  const windows = O.fee.provenWindows(R, headings, sc, h.blocks)
  expect(O.fee.nearestHeading(R, P, windows, sc, 1).heading).toBe(null)
  expect(O.fee.nearestHeading(R, P, windows, sc, 0).heading).not.toBe(null)
  expect(FEE_SRC).toContain('if (inForeign(i)) continue;')
  expect(ROWS_SRC).toContain('head: htmlTextLines(html.slice(0, from)).length')
})

// release 230 §2 (S1-Acceptance 07:48), Untether-Core s2193: a table that is not read (its header does not match the registration) is another table too;
// its header cells are passed by the walk and prove nothing, so a skipped "2027 … Annual Tuition Fee" table above never makes a semester table's row a 2027 annual fee
test('release 230 §2: a skipped table\'s header cells above the read table never prove its rows', async () => {
  const skipped = table(['Course Name', '2027 International Annual Tuition Fee (online)'], [['Bachelor of Alpha (online)', '$30,000']])
  const read = table(['CRICOS Code', 'Course', 'Semester Tuition Fee'], [['000002B', 'Master of Beta', '$15,750']])
  const html = '<html><body><h1>Example Institute international course fees</h1>' + skipped + read
    + '<p>All 2027 international tuition fees are annual fees.</p></body></html>'
  const r = await run(html)
  expect(r.rows).toEqual([])
  expect(r.excluded.map(([c]) => c)).toEqual(['000002B'])
  const h = O.rows.htmlRows(html, /CRICOS/i, false, { footnote: [], bare: [], barePrefix: '' })
  const headings = O.rows.htmlTextLines(html)
  expect(h.tablesRead).toBe(1)
  expect(h.others.map((b) => headings.slice(b.head, b.end))).toEqual([['Course Name', '2027 International Annual Tuition Fee (online)']])
  expect(h.others.every((b) => b.skipped === true && b.start === b.head)).toBe(true)
  // a skipped block adds no window of its own (provenWindows reads the same windows with or without it); the walk passes its lines and any window over them
  const R = O.fee.compileRules(KEYS), sc = { fee_year: 2027, fee_period: 'year' }
  const P = { rows: h.rows, headings, place: (l) => h.at[l], header: (l) => h.header[l], tableHeads: [...h.blocks, ...h.others] }
  const windows = O.fee.provenWindows(R, headings, sc, P.tableHeads)
  expect(windows).toEqual(O.fee.provenWindows(R, headings, sc, h.blocks))
  expect(O.fee.nearestHeading(R, P, windows, sc, 0).heading).toBe(null)
  // the same read table under its own proving title still reads, with the skipped table above it
  const titled = '<html><body>' + skipped + '<h2>International tuition fees for 2027 (annual)</h2>' + table(['CRICOS Code', 'Course', 'Annual Tuition Fee'], [['000002B', 'Master of Beta', '$31,500']]) + '</body></html>'
  expect((await run(titled)).rows).toEqual([['000002B', 31500]])
  expect(ROWS_SRC).toContain('if (end > head) others.push({ start: head, end, head, skipped: true });')
  expect(FEE_SRC).toContain('if (b.skipped || !(b.end > b.start) ||')
})

test('placement: a row sits after its own <thead>, or after its first row when there is none; a table whose header does not match is no block', () => {
  const html = '<p>Intro line</p>' + table(['Course', 'CRICOS', 'Fee'], [['Alpha', '000001A', '$41,000'], ['Beta', '000002B', '$42,000']])
    + table(['Name', 'Value'], [['x', 'y']]) + table(['Course', 'CRICOS', 'Fee'], [['Gamma', '000003C', '$43,000']], false)
  const h = O.rows.htmlRows(html, /CRICOS/i, false, { footnote: [], bare: [], barePrefix: '' })
  const lines = O.rows.htmlTextLines(html)
  expect(h.tablesRead).toBe(2)
  expect(h.blocks.map((b) => lines.slice(b.start, b.end))).toEqual([['Course', 'CRICOS', 'Fee'], ['Course', 'CRICOS', 'Fee']])
  expect(h.at).toEqual([h.blocks[0].end, h.blocks[0].end, h.blocks[1].end])
  expect(lines[h.at[0]]).toBe('Alpha')
  expect(lines[h.at[2]]).toBe('Gamma')
})

test('source: generic markup only; PDF and Markdown keep their own placement and no header blocks; the harness proof walks the same blocks', () => {
  expect(IDX_SRC).toContain('rows = h.rows; headings = htmlTextLines(text); place = (l) => h.at[l]; header = (l) => h.header[l] ?? null; tableHeads = [...h.blocks, ...h.others];')
  expect(IDX_SRC).toContain('const binding = fee.bindRows(R, read.rows, { rows, headings, place, header, tableHeads, ...(cells ? { placed: { cells, page } } : {}) }, sc, proof);')
  expect(IDX_SRC).toContain('rows = d.pages.flatMap((p) => p.rows); headings = rows; place = (l) => l; header = (l) => fee.headerAbove(R, rows, l);')
  expect(FEE_SRC).toContain('const windows = provenWindows(R, P.headings, sc, P.tableHeads);')
  expect(HARNESS).toContain('const windows = fee.provenWindows(R, headings, sc, tableHeads);')
  expect(HARNESS).toContain('const P = { rows: rs, headings, place, header, tableHeads };')
  for (const src of [ROWS_SRC, FEE_SRC]) {
    expect(src).not.toMatch(/\b(January|February|March|April|May|June|July|August|September|October|November|December)\b/)
    expect(src).not.toMatch(/\b20[2-3]\d\b/)
    expect(src).not.toMatch(/\$\d[\d,]{2,}/)
  }
})
