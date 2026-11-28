// Guards: CF-247 s1378, PC-20261129-0656-DELIVERY and PC-20261129-0803-DELIVERY (TAFE NSW multi-line header positive, body token outside its column negative, Canterbury adjacency held; no paid retry, no new parser) and Standing Authority Charter 23 Nov 2026 item 1 (AER v2 proven-structure PDF readers pre-authorised): a two-row header band that splits a merged header cell under its second rule is one table with its wrapped first-column cell; body rows are proven exactly as before
// s1378: pdf.ts grids. Fixtures are the hash-verified entry_inspect exports decoded by S2-RM-Design (tests/fixtures/entry-matrix/pdf/README.md): TAFE NSW pages 1-3 and Canterbury pages 29-31.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import zlib from 'node:zlib'
import { pdfTables } from '../../supabase/functions/coverage-sweep/pdf.ts'

const fx = (n) => JSON.parse(zlib.gunzipSync(fs.readFileSync(`tests/fixtures/entry-matrix/pdf/${n}.json.gz`))).pages
const HEADER = ['Country / Economy / Jurisdiction', 'Year 10 equivalent', 'Vocational Education and Training (Certificate, Diploma and Advanced Diploma)', 'Higher Education (Diploma, Bachelor and Associate Degree)']

test('TAFE NSW: the wrapped first-column header and the split "Year 12 equivalent" header are one table on each page; the by-country matrix reads in full', () => {
  const pages = fx('tafensw_header')
  for (const p of pages) expect(pdfTables([p]).status).toBe('ok')  // each page was held at "Economy /" before s1378
  const r = pdfTables(pages)
  expect(r.status).toBe('ok')
  expect(r.tables.map((t) => [t.page, t.columns])).toEqual([[1, 4], [2, 4], [3, 4]])
  for (const t of r.tables) expect(t.header).toEqual(HEADER)
  const L = r.text.split('\n')
  expect(L).toContain('§ Note: Year 12 equivalent')  // the merged parent header stays in the text
  expect(L).toContain('| ' + HEADER.join(' | ') + ' |')
})

test('TAFE NSW: DOT\'s exact equivalence cases read from their own cells (Indian State Board HSC 60% VET / 70% HE; IB 22 / 24; Cambridge A Levels; AS not counted)', () => {
  const L = pdfTables(fx('tafensw_header')).text.split('\n')
  const row = (k) => L.find((l) => l.includes(`Country / Economy / Jurisdiction: ${k} |`))
  const india = row('India')
  expect(india).toContain('Vocational Education and Training (Certificate, Diploma and Advanced Diploma): Year 12 in one of the following:')
  expect(india).toMatch(/Vocational Education and Training[^|]*Higher Secondary Certificate \(State Boards\) with an average of 60%/)
  expect(india).toMatch(/Higher Education \(Diploma, Bachelor and Associate Degree\):[^|]*Higher Secondary Certificate \(State Boards\) with an average of 70%/)
  const ib = row('International Baccalaureate Certificate \\(IB\\)'.replace(/\\\\/g, '')) || L.find((l) => l.includes('Country / Economy / Jurisdiction: International Baccalaureate Certificate (IB)'))
  expect(ib).toContain('Vocational Education and Training (Certificate, Diploma and Advanced Diploma): International Baccalaureate Diploma with a minimum score of 22')
  expect(ib).toContain('Higher Education (Diploma, Bachelor and Associate Degree): International Baccalaureate Diploma with a minimum score of 24')
  const cam = row('Cambridge International')
  expect(cam).toContain('Vocational Education and Training (Certificate, Diploma and Advanced Diploma): GCE A-Level* (2 passes with a total score of 3)')
  expect(cam).toContain('Higher Education (Diploma, Bachelor and Associate Degree): GCE A-Level* (3 passes with a total score of 5)')
  expect(L).toContain('§ * Score is based on Advanced Level where A*=6, A=5, B=4, C=3, D=2, E=1. Note: AS subjects are not acceptable.')
})

test('fail closed as before: a body token across a column edge is held, Canterbury page 29 stays held, and its fee tables read as they did', () => {
  const p1 = JSON.parse(JSON.stringify(fx('tafensw_header')[0]))
  const it = p1.items.find((i) => i.s === 'Australian Year 10')
  it.x = 340; it.w = 60  // across the edge at x 362
  const held = pdfTables([p1])
  expect(held.status).toBe('unparsed')
  expect(held.reason).toBe('page 1: "Australian Year 10" crosses a column edge')
  const c = fx('canterbury_p29_31')
  expect(pdfTables([c[0]]).reason).toBe('page 29: "degrees." lies inside the table but outside its columns')
  expect(pdfTables(c).status).toBe('unparsed')
  expect(pdfTables([c[1]]).tables[0].header).toEqual(['Qualification', 'Intakes', 'Duration', 'Points', 'Cost per year (120 points)'])
})

test('every stored real PDF fixture reads exactly as before (no change outside the header band)', () => {
  // the s142 expectations guard each document's text; here only status and table counts, so a change elsewhere fails loudly
  const want = { adelaide: ['ok', 1], auckland_ai: ['ok'], auckland_jz: ['ok'], curtin: ['ok', 5], federation: ['ok', 6], vu: ['ok', 6], wsu: ['ok'], mq_ug: ['unparsed'], unsw: ['unparsed'], uq: ['unparsed'], sydney: ['unparsed'] }
  for (const [n, [status, tables]] of Object.entries(want)) {
    const r = pdfTables(fx(n))
    expect(r.status).toBe(status)
    if (tables !== undefined) expect(r.tables.length).toBe(tables)
  }
})
