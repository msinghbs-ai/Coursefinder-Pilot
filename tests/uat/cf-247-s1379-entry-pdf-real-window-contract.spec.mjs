// Guards: CF-247 s1379, Platform Admin 29 Nov 2026 11:33 AEDT (Canterbury fee-table rejection, TAFE NSW multi-line header qualification and bounded page-selection fixtures on retained evidence, no paid reread), with s1376 and s1378 and Standing Authority Charter 23 Nov 2026 item 1 (AER v2 proven-structure PDF readers pre-authorised): on the real retained geometry, a programme or fee table never starts or extends an entry run, the TAFE NSW matrix is selected beyond the page cap within a bounded window, and a held page touching it still selects nothing
// s1379: entry-pdf-scope.ts entryProvenPageRuns / entryBoundedWindow over pdf.ts pdfTables. Fixtures are the hash-verified entry_inspect exports in tests/fixtures/entry-matrix/pdf (README): TAFE NSW pages 1-3, Canterbury pages 29-31. The filler pages are plain text pages with no drawn rule (what a prospectus's marketing pages give the reader: no_table).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import zlib from 'node:zlib'
import { pdfTables } from '../../supabase/functions/coverage-sweep/pdf.ts'
import { entryProvenPageRuns, entryBoundedWindow } from '../../supabase/functions/coverage-sweep/entry-pdf-scope.ts'

const fx = (n) => JSON.parse(zlib.gunzipSync(fs.readFileSync(`tests/fixtures/entry-matrix/pdf/${n}.json.gz`))).pages
const at = (pg, p) => ({ ...pg, p })
const text = (p) => ({ p, width: 595, height: 842, items: [{ s: 'Welcome to our campus', x: 60, y: 760, w: 140, h: 10 }, { s: 'Student life and support services', x: 60, y: 740, w: 200, h: 10 }], rules: [] })
const HEADER = ['Country / Economy / Jurisdiction', 'Year 10 equivalent', 'Vocational Education and Training (Certificate, Diploma and Advanced Diploma)', 'Higher Education (Diploma, Bachelor and Associate Degree)']
const tafe = () => fx('tafensw_header')
const cant = () => fx('canterbury_p29_31')

test('Canterbury pages 29-31: the fee tables on 30-31 are proved but never seed; page 29 stays held; nothing is selected', () => {
  const c = cant()
  expect(pdfTables([c[1]]).tables.map((t) => t.header)).toEqual([['Qualification', 'Intakes', 'Duration', 'Points', 'Cost per year (120 points)'], ['Qualification', 'Description', 'Intake', 'Duration', 'Points', 'Tuition fees']])
  expect(pdfTables([c[2]]).tables.map((t) => t.header)).toEqual([['Qualification', 'Description', 'Intake', 'Duration', 'Points', 'Tuition fees']])
  const d = {}
  expect(entryProvenPageRuns(c, pdfTables, d)).toBeNull()
  expect(d).toMatchObject({ outcome: 'no_seed', proven_alone: [30, 31], seeds: [] })
  const w = {}
  expect(entryBoundedWindow([...Array.from({ length: 40 }, (_, i) => text(i + 1)), ...c.map((pg, i) => at(pg, 41 + i))], 40, pdfTables, w)).toBeNull()
  expect(w.outcome).toBe('no_seed')
})

test('a real entry run never extends into a following fee page: TAFE NSW 1-3 then Canterbury fee pages as 4-5 selects 1-3 and leaves 4-5 out', () => {
  const pages = [...tafe(), at(cant()[1], 4), at(cant()[2], 5)]
  expect(pdfTables(pages).status).toBe('ok')  // the reader proves all five together, so only the fee rule stops the run
  const d = {}
  const r = entryProvenPageRuns(pages, pdfTables, d)
  expect(r).toEqual({ pages: [1, 2, 3], runs: [{ first: 1, last: 3 }], left_out: [4, 5], held_left_out: [] })
  expect(d.seeds).toEqual([1])
  const sel = pdfTables(pages.filter((q) => r.pages.includes(q.p)))
  expect(sel.status).toBe('ok')
  expect(sel.tables.map((t) => t.header)).toEqual([HEADER, HEADER, HEADER])
})

test('bounded window on real pages: the TAFE NSW matrix past a 40-page cap is selected as pages 41-43 (with or without fee pages after it), read in full, and never above the cap', () => {
  const lead = Array.from({ length: 40 }, (_, i) => text(i + 1))
  const t = tafe().map((pg, i) => at(pg, 41 + i))
  for (const tail of [[], cant().slice(1).map((pg, i) => at(pg, 44 + i))]) {
    const all = [...lead, ...t, ...tail]
    const d = {}
    const w = entryBoundedWindow(all, 40, pdfTables, d)
    expect(d.outcome).toBe('window_selected')
    expect(w.pages).toEqual([41, 42, 43])
    expect(w.held_left_out).toEqual([])
    const read = pdfTables(all.filter((q) => w.pages.includes(q.p)))
    expect(read.status).toBe('ok')
    expect(read.tables.map((x) => [x.page, x.header])).toEqual([[41, HEADER], [42, HEADER], [43, HEADER]])
    expect(read.text).toContain('Higher Secondary Certificate (State Boards) with an average of 70%')
  }
  const tight = {}
  expect(entryBoundedWindow([...lead, ...t], 2, pdfTables, tight)).toBeNull()
  expect(tight.outcome).toBe('window_exceeds_cap')
  const inside = {}
  expect(entryBoundedWindow([...tafe(), ...lead.map((pg, i) => at(pg, 4 + i))], 40, pdfTables, inside)).toBeNull()
  expect(inside.outcome).toBe('window_inside_cap')
})

test('fail closed on real pages: Canterbury\'s held page 29 placed just before the TAFE NSW run selects nothing', () => {
  const all = [...Array.from({ length: 39 }, (_, i) => text(i + 1)), at(cant()[0], 40), ...tafe().map((pg, i) => at(pg, 41 + i))]
  expect(pdfTables([all[39]]).status).toBe('unparsed')
  const d = {}
  expect(entryBoundedWindow(all, 40, pdfTables, d)).toBeNull()
  expect(d).toMatchObject({ outcome: 'held_page_touches_run', touching_held: [40] })
})

test('one programme word alone keeps an entry header: "Minimum points" seeds and continues a run; two or more (Intakes, Duration, Points, Cost) do not', () => {
  const pg = (p) => ({ p, width: 595, height: 842, items: [], rules: [{ o: 'h', y: 500, a: 50, b: 550 }] })
  const header = { 1: ['Country', 'Qualification', 'Minimum points'], 2: ['Country', 'Qualification', 'Minimum points'], 3: ['Qualification', 'Intakes', 'Duration', 'Points'] }
  const read = (ps) => ({ status: 'ok', tables: ps.map((q) => ({ page: q.p, header: header[q.p] })) })
  expect(entryProvenPageRuns([pg(1), pg(2), pg(3)], read)).toEqual({ pages: [1, 2], runs: [{ first: 1, last: 2 }], left_out: [3], held_left_out: [] })
})
