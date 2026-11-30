// Guards: CF-247 s1375, PC-20261129-0203-DELIVERY (minimal held-reason instrumentation of the s1372 page selection: proven runs, adjacency, scoped failure, dropped-page count; no new parser, no cap increase, no unchanged retry) and DR-19 (name the cause by state and reason from recorded evidence)
// s1375: entryProvenPageRuns fills an optional diagnostic without changing its return value or any decision; the worker records it in the held run's result (previous_results)
// and leaves the error text, and so the reader template security.reader_aer_template_v1 derives from it, unchanged.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import zlib from 'node:zlib'
import { pdfTables } from '../../supabase/functions/coverage-sweep/pdf.ts'
import { entryProvenPageRuns } from '../../supabase/functions/coverage-sweep/entry-pdf-scope.ts'

const fx = (n) => JSON.parse(zlib.gunzipSync(fs.readFileSync(`tests/fixtures/entry-matrix/pdf/${n}.json.gz`))).pages
const at = (ps, from) => ps.map((p, k) => ({ ...p, p: from + k }))
const prose = (p) => ({ p, width: 595, height: 842, rules: [], items: [{ x: 50, y: 700, w: 400, h: 10, s: 'Welcome to our university, a great place to begin your journey.' }] })
const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')

test('s1375: a selection records outcome selected, its proven pages and seeds; the return value is the same with or without the diagnostic', () => {
  const fed = fx('federation'), held = fx('mq_ug')[0], heldLater = fx('sydney')[0]
  const doc = [...at([held], 1), prose(2), ...at(fed, 3), prose(9), ...at([heldLater], 10)]
  const d = {}
  const withDiag = entryProvenPageRuns(doc, pdfTables, d)
  expect(withDiag).toEqual(entryProvenPageRuns(doc, pdfTables))
  expect(d.outcome).toBe('selected')
  expect(d.seeds).toEqual([3])
  expect(d.proven_alone).toContain(3)
  expect(d.proven_alone).not.toContain(1)
})

test('s1375: no page proving an entry table alone records no_seed (the NZSE-shaped case), and nothing is selected', () => {
  const held = fx('mq_ug')[0]
  const doc = [...at([held], 1), prose(2), prose(3)]
  const d = {}
  expect(entryProvenPageRuns(doc, pdfTables, d)).toBeNull()
  expect(entryProvenPageRuns(doc, pdfTables)).toBeNull()
  expect(d.outcome).toBe('no_seed')
  expect(d.seeds).toEqual([])
  expect(d.proven_alone).toEqual([])
})

test('s1375: a held page touching a run records held_page_touches_run with that page, and still fails closed', () => {
  const fed = fx('federation'), held = fx('mq_ug')[0]
  const doc = [...at([held], 1), ...at(fed, 2)]
  const d = {}
  expect(entryProvenPageRuns(doc, pdfTables, d)).toBeNull()
  expect(entryProvenPageRuns(doc, pdfTables)).toBeNull()
  expect(d.outcome).toBe('held_page_touches_run')
  expect(d.touching_held).toEqual([1])
})

test('s1375: the worker records pdf_scope in the held result, counts pages over the cap, and leaves the error text and read decisions unchanged', () => {
  expect(IX).toContain('const returned = Array.isArray(routed) ? routed.length : null;')
  expect(IX).toContain('entryProvenPageRuns(pages, pdfTables, d1372)')
  expect(IX).toContain('d1372.outcome = "scoped_read_held"')
  expect(IX).toContain('pages_over_cap: returned === null ? null : Math.max(0, returned - pagesRead)')
  expect(IX).toContain('pdf: { status: stored.pdf.status, tables: stored.pdf.tables.length }, pdf_scope: stored.scopeDiag } });')
  // the held error text is exactly as before (the reader lifecycle derives its template from it)
  expect(IX).toContain('await rec({ p_error: `held_unparsed: PDF ${stored.pdf.reason}${gridAll && gridAll.status !== "ok" ? `; grid ${gridAll.reason}` : ""}`.slice(0, 400)')
  // no cap change and no new read: the page cap is still the setting, and the selection still needs the same proven reader to prove the pages together
  expect(IX).toContain('Number(q.p) <= pdfMaxPages')
  expect(IX).toContain('if (st.status === "ok") { pages = sp; t = { ...st, reason: `proven entry pages')
  expect(IX).toContain('const WORKER = "coverage-sweep-worker-v1.0.78";')
})
