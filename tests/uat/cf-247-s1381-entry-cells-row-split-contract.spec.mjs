// Guards: PC-20261129-PARALLEL-RESET (S2-Build: TAFE entry-cells geometry and qualified three-level override), Standing Authority Charter 23 Nov 2026 item 1 (AER v2 proven-structure PDF readers pre-authorised) and Decision 276 (AER v1 frozen; v2 record sources): a ruled PDF row line with several level cells is read cell by cell; a split grid whose labels are mostly not countries is not read; one-cell tables are unchanged
// s1381: entry-cells.ts entryCellRowSplit / entryCellLines / entryCellRead over pdf.ts pdfTables, on the hash-verified retained geometry in tests/fixtures/entry-matrix/pdf (README):
// TAFE NSW pages 1-3 (run 79797300 fell to the model and timed out on slice 2 of 7), WSU (one-cell table, positive control), VU and Auckland J-Z (negative controls).
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values
import fs from 'node:fs'
import zlib from 'node:zlib'
import { pdfTables } from '../../supabase/functions/coverage-sweep/pdf.ts'
import { entryCellRowSplit, entryCellLines, entryCellRead } from '../../supabase/functions/coverage-sweep/entry-cells.ts'
import { entryMatrixParsed } from '../../supabase/functions/coverage-sweep/entry.ts'

const refs = JSON.parse(fs.readFileSync('tests/fixtures/entry-cells/country-refs.json', 'utf8'))
const Q = JSON.parse(fs.readFileSync('tests/fixtures/entry-cells/qualifications.json', 'utf8')).qualifications
const tables = (n) => pdfTables(JSON.parse(zlib.gunzipSync(fs.readFileSync(`tests/fixtures/entry-matrix/pdf/${n}.json.gz`))).pages)
const at3 = { minLevels: 3, minLines: 20 }, at4 = { minLevels: 4, minLines: 20 }

test('a row line becomes one cell line per level after its section label; a one-cell line or a line with an unlabelled cell is not split', () => {
  const row = '| International Qualifications | Country / Economy / Jurisdiction: Edexcel | Year 10 equivalent: GCE O-Level (4 Passes) | Higher Education (Diploma): GCE A-Level* (3 passes with a total score of 5) |'
  expect(entryCellRowSplit(row)).toEqual([
    { line: '| Country / Economy / Jurisdiction: Edexcel | Year 10 equivalent: GCE O-Level (4 Passes) |', head: 'Country / Economy / Jurisdiction', label: 'Edexcel', level: 'Year 10 equivalent', cell: 'GCE O-Level (4 Passes)', split: true },
    { line: '| Country / Economy / Jurisdiction: Edexcel | Higher Education (Diploma): GCE A-Level* (3 passes with a total score of 5) |', head: 'Country / Economy / Jurisdiction', label: 'Edexcel', level: 'Higher Education (Diploma)', cell: 'GCE A-Level* (3 passes with a total score of 5)', split: true }])
  expect(entryCellRowSplit('| Country: Kenya | Undergraduate: KCSE C+ |')).toEqual([])
  expect(entryCellRowSplit('| Country: Kenya | Undergraduate: KCSE C+ | footnote with no label |')).toEqual([])
  // the one-cell pattern no longer swallows a row's other cells: the Australia row gives three cells, not one
  const au = entryCellLines(tables('tafensw_header').text).lines.filter((l) => l.label === 'Australia')
  expect(au.map((l) => l.level)).toEqual(['Year 10 equivalent', 'Vocational Education and Training (Certificate, Diploma and Advanced Diploma)', 'Higher Education (Diploma, Bachelor and Associate Degree)'])
  expect(au[0].cell).toBe('Australian Year 10 or equivalent')
})

test('TAFE NSW: read at three levels (135 rows, 121 with a printed minimum); every row passes the existing parser and quote gate; not read at four levels', () => {
  const t = tables('tafensw_header')
  expect(entryCellRead(t.text, refs, Q, {}, at4)).toBeNull()
  const r = entryCellRead(t.text, refs, Q, {}, at3)
  expect(r.levels).toHaveLength(3)
  expect(r.answer.rows).toHaveLength(135)
  expect(r.stats.rows_with_minimum).toBe(121)
  expect(r.dropped.map((d) => d.country)).toEqual(['Cambridge International', 'Cambridge International', 'Cambridge International', 'OxfordAQA', 'OxfordAQA', 'OxfordAQA'])
  const p = entryMatrixParsed(r.answer, t.text, Object.assign([], { forms: t.forms }), { qualifications: Q, quoteParts: { window: 400 } })
  expect(p.dropped).toEqual([])
  expect(p.rows.length + (p.qualification_rows || []).length).toBe(135)
  const bd = p.rows.find((x) => x.country_code === 'BD' && x.study_level.startsWith('Vocational'))
  expect(bd).toMatchObject({ min_value: 60, grade_scale: 'percentage' })
})

test('controls on retained evidence: WSU one-cell table unchanged at three and four levels; VU and Auckland J-Z split grids are not read (labels not countries)', () => {
  const wsu = tables('wsu').text
  for (const o of [at3, at4]) { const r = entryCellRead(wsu, refs, Q, {}, o); expect(r.answer.rows).toHaveLength(469); expect(r.stats.rows_with_minimum).toBe(256) }
  for (const n of ['vu', 'auckland_jz']) { expect(entryCellRead(tables(n).text, refs, Q, {}, at3)).toBeNull(); expect(entryCellRead(tables(n).text, refs, Q, {}, at4)).toBeNull() }
})

test('no other retained PDF changes at three or four levels', () => {
  for (const n of ['adelaide', 'auckland_ai', 'canterbury_p29_31', 'curtin', 'federation', 'mq_ug', 'sydney', 'unsw', 'uq']) {
    const t = tables(n).text
    expect(entryCellRead(t, refs, Q, {}, at3)).toBeNull()
    expect(entryCellRead(t, refs, Q, {}, at4)).toBeNull()
  }
})
