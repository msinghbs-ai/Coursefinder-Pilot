// Guards: CF-247 s1376, PC-20261129-0501-DELIVERY and PC-20261129-0656-DELIVERY (programme and fee tables are not entry seeds; S2-AER leads one reader candidate: a bounded page window chosen by proof, local and global caps unchanged, no guessed pages, Canterbury adjacency and header-band cases fail closed) and Standing Authority Charter 23 Nov 2026 item 1 (AER v2 proven-structure PDF readers pre-authorised): when the container returned pages beyond entry.pdf_max_pages, the s1372 selection runs over all of them and is kept only when it fits the cap and reaches past it
// s1376: entry-pdf-scope.ts entryBoundedWindow. Documents are composed from the stored real-page fixtures (Federation, Macquarie, Sydney) and prose pages, in the shape
// of Newcastle (74 pages) and UNSW College (84 pages): no entry table in the first 40 pages, the table after them.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import zlib from 'node:zlib'
import { pdfTables } from '../../supabase/functions/coverage-sweep/pdf.ts'
import { entryBoundedWindow, entryProvenPageRuns } from '../../supabase/functions/coverage-sweep/entry-pdf-scope.ts'

const fx = (n) => JSON.parse(zlib.gunzipSync(fs.readFileSync(`tests/fixtures/entry-matrix/pdf/${n}.json.gz`))).pages
const at = (ps, from) => ps.map((p, k) => ({ ...p, p: from + k }))
const prose = (p) => ({ p, width: 595, height: 842, rules: [], items: [{ x: 50, y: 700, w: 400, h: 10, s: 'Welcome to our university, a great place to begin your journey.' }] })
const proseRun = (from, n) => Array.from({ length: n }, (_, k) => prose(from + k))
const read = (f) => fs.readFileSync(f, 'utf8')

test('the entry table after the first 40 pages is selected by proof, read under the cap, and reads as the table alone', () => {
  const fed = fx('federation')
  const doc = [...proseRun(1, 40), ...at(fed, 41), prose(47), ...proseRun(48, 27)]  // 74 pages, like Newcastle
  expect(doc.length).toBe(74)
  const d72 = {}
  expect(entryProvenPageRuns(doc.slice(0, 40), pdfTables, d72)).toBeNull()  // what the capped read sees today
  expect(d72.outcome).toBe('no_seed')
  const d = {}
  const pw = entryBoundedWindow(doc, 40, pdfTables, d)
  expect(d.outcome).toBe('window_selected')
  expect(pw.pages).toEqual([41, 42, 43, 44, 45, 46])
  expect(pw.pages.length).toBeLessThan(41)
  const together = pdfTables(doc.filter((q) => pw.pages.includes(q.p)))
  expect(together.status).toBe('ok')
  expect(together.text).toBe(pdfTables(fed).text)
})

test('bounded by the same cap: a window larger than the cap, one already inside the cap, or no page beyond the cap selects nothing', () => {
  const fed = fx('federation')
  const d1 = {}
  expect(entryBoundedWindow([...proseRun(1, 4), ...at(fed, 5)], 4, pdfTables, d1)).toBeNull()  // six table pages, cap four
  expect(d1.outcome).toBe('window_exceeds_cap')
  const d2 = {}
  expect(entryBoundedWindow([prose(1), ...at(fed, 2), ...proseRun(8, 40)], 40, pdfTables, d2)).toBeNull()  // s1372 already tried pages 2-7
  expect(d2.outcome).toBe('window_inside_cap')
  const d3 = {}
  expect(entryBoundedWindow([prose(1), ...at(fed, 2)], 40, pdfTables, d3)).toBeNull()
  expect(d3.outcome).toBe('no_pages_over_cap')
})

test('fail closed beyond the cap as inside it: a held page touching the run (Canterbury adjacency) or a held table (header band) selects nothing', () => {
  const fed = fx('federation'), held = fx('mq_ug')[0], heldTable = fx('sydney')[0]
  const d1 = {}
  expect(entryBoundedWindow([...proseRun(1, 40), ...at([held], 41), ...at(fed, 42)], 40, pdfTables, d1)).toBeNull()
  expect(d1.outcome).toBe('held_page_touches_run')
  expect(d1.touching_held).toEqual([41])
  const d2 = {}
  expect(entryBoundedWindow([...proseRun(1, 40), ...at(fx('sydney'), 41)], 40, pdfTables, d2)).toBeNull()  // tables the reader holds: no seed
  expect(d2.outcome).toBe('no_seed')
  expect(entryBoundedWindow([...proseRun(1, 40), ...at(fed, 41), ...at([heldTable], 47)], 40, pdfTables)).toBeNull()
})

test('the worker tries it only after s1253 and s1372 held, only on pages the container returned beyond the cap, and records its outcome', () => {
  const idx = read('supabase/functions/coverage-sweep/index.ts')
  const a = idx.indexOf('const pr = entryProvenPageRuns(pages, pdfTables, d1372)'), b = idx.indexOf('pw = entryBoundedWindow(all, pdfMaxPages, pdfTables, d1376)')
  expect(a).toBeGreaterThan(0)
  expect(b).toBeGreaterThan(a)
  expect(idx).toContain('if (t.status !== "ok" && Array.isArray(routed) && routed.length > pagesRead) {')
  expect(idx).toContain('const sw = all.filter((q: any) => pw.pages.includes(q.p)), sx = pdfTables(sw); if (sx.status === "ok") { pages = sw;')
  expect(idx).toContain('s1372: d1372, s1376: d1376 }')
  // the local read is unchanged: it still parses at most entry.pdf_max_pages pages
  expect(idx).toContain('return pdfPages(doc, OPS, pdfMaxPages)')
  const sc = read('supabase/functions/coverage-sweep/entry-pdf-scope.ts')
  expect(sc).not.toMatch(/fetch\(|\.rpc\(|openrouter|upload\(/i)
})

// Canterbury pages 30 and 31 as decoded by S2-RM-Design from run 46176516237 (PC-20261129-0656-DELIVERY): proven ruled tables whose headers are a programme and a fee
// table, [Qualification, Intakes, Duration, Points, Cost per year (120 points)] and [Qualification, Description, Intake, Duration, Points, Tuition fees]
const ruled = (p, header, row) => {
  const cols = header.map((_, k) => [40 + k * 100, 140 + k * 100])
  return { p, width: 600, height: 800, rules: [700, 680, 660].flatMap((y) => cols.map(([a, b]) => ({ o: 'h', y, a, b }))),
           items: [...header.map((s, k) => ({ x: cols[k][0] + 3, y: 688, w: 60, h: 8, s })), ...row.map((s, k) => ({ x: cols[k][0] + 3, y: 668, w: 40, h: 8, s }))] }
}

test('s1376: a programme or fee table that names "qualification" never starts a run; real entry tables still do (VU, Federation, Curtin, WSU, Adelaide, Auckland)', () => {
  const can30 = ruled(30, ['Qualification', 'Intakes', 'Duration', 'Points', 'Cost per year (120 points)'], ['BSc', 'Feb', '3 years', '360', '$40,000'])
  const can31 = ruled(31, ['Qualification', 'Description', 'Intake', 'Duration', 'Points', 'Tuition fees'], ['BA', 'Arts', 'Jul', '3 years', '360', '$35,000'])
  expect(pdfTables([can30]).status).toBe('ok')  // the reader proves them; they are simply not entry tables
  const d = {}
  expect(entryProvenPageRuns([can30, can31], pdfTables, d)).toBeNull()
  expect(d.outcome).toBe('no_seed')
  expect(d.proven_alone).toEqual([30, 31])
  // beyond the cap the same: a fee table past page 40 opens no window
  const d2 = {}
  expect(entryBoundedWindow([...proseRun(1, 40), { ...can30, p: 41 }, { ...can31, p: 42 }], 40, pdfTables, d2)).toBeNull()
  expect(d2.outcome).toBe('no_seed')
  for (const [n, len] of [['vu', 6], ['federation', 6], ['curtin', 5], ['wsu', 10], ['adelaide', 1], ['auckland_ai', 2]]) {
    const pr = entryProvenPageRuns([prose(1), ...at(fx(n), 2)], pdfTables)
    expect(pr.runs).toEqual([{ first: 2, last: 1 + len }])
  }
})
