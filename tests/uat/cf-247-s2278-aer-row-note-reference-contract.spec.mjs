// Guards: CF-247 s2278 AER-RowNoteReference (COORD-S1 releases 253 and 450 section 4): a by-country row whose cell only points at a note takes that note's own words from the same document.
import '../fixtures/aer-minimum-rules.mjs'
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import zlib from 'node:zlib'
import { pathToFileURL } from 'node:url'

const load = (f) => import(pathToFileURL(`supabase/functions/coverage-sweep/${f}`).href)
let M, E, P
test.beforeAll(async () => { M = await load('aer-table-map.ts'); E = await load('entry.ts'); P = await load('pdf.ts') })

// invented lands, awards and notes
const REFS = [['AA', 'Aland'], ['BB', 'Bland'], ['CC', 'Cland'], ['DD', 'Dland']].map(([a2, name]) => ({ a2, a3: a2 + 'X', name, official: null }))
const COND = 'Needs this award and a second paper.', NO = 'Not taken for entry.'
const NOTES = { pointer: 'Look at {label}', labels: ['Remark 1', 'Remark 2'], shown: [COND], refused: [NO], stop: ['Printed by'] }
const MAP = { shape: 'pdf_rows', country: { from: 'column', header: 'Land' }, levels: [{ header_contains: 'Score', study_level: 'Undergraduate' }], qualification_header: 'Award', notes: NOTES }
const row = (land, award, cell) => `| Land: ${land} | Award: ${award} | Score: ${cell} |`
const doc = (rows, notes = [`Remark 1 ${NO}`, `Remark 2 ${COND}`, 'Printed by the office']) => ['| Land | Award | Score |', '| --- | --- | --- |', ...rows, ...notes].join('\n')
const ROWS = [row('Aland', 'First Paper', 'Look at Remark 1'), row('Bland', 'Second Paper', 'Look at Remark 2'), row('Cland', 'Third Paper', 'an average of 65%')]
const read = (text, map = MAP) => {
  const r = M.aerPdfRowsRead(text, [], map, REFS, [])
  const p = E.entryMatrixParsed(r.answer, r.text, Object.assign([], { forms: [] }), { rowNotes: map.notes != null })
  return { r, p, rows: p.rows.map((x) => [x.country_code, x.qualification_name, x.min_grade, x.min_value, x.grade_scale]), why: r.dropped.map((d) => [d.country, d.reason]), done: M.aerTableMapCompleteness(r).status }
}

test('the note\'s words replace the pointer: no number, scale none, the row\'s own line as its quote; "not accepted" gives no row and is named', () => {
  const a = read(doc(ROWS))
  expect(a.rows).toEqual([['BB', 'Second Paper', COND, null, 'none'], ['CC', expect.any(String), expect.stringContaining('65%'), 65, 'percentage']])
  expect(a.p.dropped).toEqual([])
  expect(a.p.rows[0].quote).toBe(ROWS[1])
  expect(a.p.rows[0].conditions.note).toEqual({ label: 'Remark 2', line: `Remark 2 ${COND}` })
  expect(a.r.dropped).toEqual([{ reason: 'no_minimum_published', country: 'Aland', quote: ROWS[0], note: { label: 'Remark 1', line: `Remark 1 ${NO}`, not_accepted: true } }])
  expect(a.done).toBe('complete')
})

test('a note that begins like a refusal and goes on is the whole note, never the refusal; a note printed over several lines is read whole', () => {
  const long = `${NO} A second paper opens it.`, notes = { ...NOTES, shown: [long] }
  for (const printed of [[`Remark 2 ${long}`], [`Remark 2 ${NO}`, 'A second paper opens it.'], [`Remark 2: ${NO}`, 'A second', 'paper opens it.']]) {
    const a = read(doc([ROWS[1]], [...printed, 'Printed by the office']), { ...MAP, notes })
    expect(a.rows, printed.join('/')).toEqual([['BB', 'Second Paper', long, null, 'none']])
  }
  // the line under a refusal belongs to it: without a person having read the whole, it is held
  const b = read(doc([ROWS[0]], [`Remark 1 ${NO}`, 'Except with a second paper.', `Remark 2 ${COND}`]))
  expect(b.why).toEqual([['Aland', 'note_not_read_by_a_person']])
  // no stop line in the mapping: the footer counts as the last note's, so it is held rather than cut
  const { stop, ...open } = NOTES
  expect(read(doc([ROWS[1]]), { ...MAP, notes: open }).why).toEqual([['Bland', 'note_not_read_by_a_person']])
})

test('every other case is held by name, never guessed', () => {
  const held = (text, map) => { const a = read(text, map); expect(a.rows).toEqual([]); expect(a.done).toBe('incomplete'); return a.why[0][1] }
  expect(held(doc([ROWS[1]], ['Printed by the office']))).toBe('note_missing')
  expect(held(doc([ROWS[1]], [`Remark 2 ${COND}`, `Remark 2 ${NO}`]))).toBe('note_doubled')
  expect(held(doc([ROWS[1]], [`Remark 21 ${COND}`]))).toBe('note_missing')  // the exact label
  expect(held(doc([ROWS[1]], ['Remark 2']))).toBe('note_empty')
  expect(held(doc([ROWS[1]], ['| Remark 2 | x |']))).toBe('note_missing')  // only text outside the tables
  expect(held(doc([row('Bland', 'Second Paper', 'Look at Remark 3')]))).toBe('note_label_not_mapped')
  expect(held(doc([row('Bland', 'Second Paper', 'an average of 65%, Look at Remark 2')]))).toBe('note_beside_other_words')
  expect(held(doc([row('Bland', 'Second Paper', 'Look at Remark 1 and Remark 2')]))).toBe('note_beside_other_words')
  const n65 = 'Needs an average of 65% and a second paper.', long = `Needs ${'a second paper and '.repeat(12)}a third.`
  expect(held(doc([ROWS[1]], [`Remark 2 ${n65}`]), { ...MAP, notes: { ...NOTES, shown: [n65] } })).toBe('note_prints_a_minimum')
  expect(held(doc([ROWS[1]], [`Remark 2 ${long}`]), { ...MAP, notes: { ...NOTES, shown: [long] } })).toBe('note_too_long')
  expect(held(doc(['| Land: Bland | Score: Look at Remark 2 |']))).toBe('note_row_without_qualification')
  expect(held(doc([row('Nowhere', 'Second Paper', 'Look at Remark 2')]))).toBe('unknown_country')
})

test('with no notes in the mapping a pointer gives no row, as before; the parser takes a note\'s words only from a read with notes, and only when the page prints them', () => {
  const { notes, ...plain } = MAP, b = read(doc(ROWS), plain)
  expect(b.rows.map((r) => r[0])).toEqual(['CC'])
  expect(b.r.dropped.map((d) => [d.reason, 'note' in d])).toEqual([['no_minimum_published', false], ['no_minimum_published', false]])
  const a = read(doc(ROWS)), one = { rows: [a.r.answer.rows[0]] }, parse = (x, page, opts) => E.entryMatrixParsed(x, page, Object.assign([], { forms: [] }), opts)
  expect(parse(one, a.r.text, {}).dropped[0].reason).toBe('grade_not_in_quote')
  expect(parse(one, ROWS[1], { rowNotes: true }).dropped[0].reason).toBe('grade_not_in_quote')
  const other = structuredClone(one); other.rows[0].min_grade = 'Needs nothing.'
  expect(parse(other, a.r.text, { rowNotes: true }).dropped[0].reason).toBe('grade_not_in_quote')
  const label = structuredClone(one); label.rows[0].conditions.note.label = 'Remark 9'
  expect(parse(label, a.r.text, { rowNotes: true }).dropped[0].reason).toBe('grade_not_in_quote')
})

test('a real stored guide: twelve pointing rows, six take the condition, six are not accepted', () => {
  const t = P.pdfTables(JSON.parse(zlib.gunzipSync(fs.readFileSync('tests/fixtures/entry-matrix/pdf/adelaide.json.gz')).toString()).pages)
  const at = (l) => t.text.split('\n').find((s) => s.startsWith(l)).slice(l.length + 1)
  const names = [['BD', 'Bangladesh'], ['BT', 'Bhutan'], ['BR', 'Brazil'], ['CO', 'Colombia'], ['IR', 'Iran'], ['NP', 'Nepal'], ['KH', 'Cambodia'], ['MN', 'Mongolia'], ['MM', 'Myanmar'], ['NG', 'Nigeria'], ['PK', 'Pakistan'], ['SA', 'Saudi Arabia']]
  const map = { shape: 'pdf_rows', country: { from: 'column', header: 'Country' }, levels: [{ header_contains: 'Minimum Entry Requirements', study_level: 'Undergraduate' }], qualification_header: 'Qualifications',
    notes: { pointer: 'See {label}', labels: ['Note A', 'Note B'], refused: [at('Note A')], shown: [at('Note B')], stop: ['Australian University Provider Number'] } }
  const r = M.aerPdfRowsRead(t.text, t.forms, map, names.map(([a2, name]) => ({ a2, a3: a2 + 'X', name, official: null })), [])
  const p = E.entryMatrixParsed(r.answer, r.text, Object.assign([], { forms: [] }), { rowNotes: true })
  const by = p.rows.filter((x) => x.conditions.note)
  expect(by.map((x) => x.country_code).sort()).toEqual(['BD', 'BR', 'BT', 'CO', 'IR', 'NP'])
  expect(by.every((x) => x.min_grade === at('Note B') && x.min_value === null && x.grade_scale === 'none' && x.quote.includes('See Note B') && x.qualification_name)).toBe(true)
  expect(r.dropped.filter((d) => d.note?.not_accepted).map((d) => d.country).sort()).toEqual(['Cambodia', 'Mongolia', 'Myanmar', 'Nigeria', 'Pakistan', 'Saudi Arabia'])
})

test('the mapping is checked the same way in both places; the container asks for notes only from its mapping; the migration only edits the check', () => {
  const bad = (x) => M.aerTableMappingProblem({ ...MAP, ...x }), n = (x) => bad({ notes: { ...NOTES, ...x } })
  expect(M.aerTableMappingProblem(MAP)).toBeNull()
  expect(n({ pointer: 'Look' })).toContain('notes.pointer'); expect(n({ pointer: '{label} {label}' })).toContain('notes.pointer')
  expect(n({ labels: [] })).toContain('notes.labels'); expect(n({ labels: ['Remark 1', 'Remark 1 '] })).toContain('notes.labels')
  expect(n({ shown: undefined, refused: undefined })).toContain('shown or refused'); expect(n({ refused: [COND.toUpperCase()] })).toContain('not both'); expect(n({ stop: [1] })).toContain('lists of 1 to 20')
  expect(bad({ qualification_header: '' })).toContain('qualification_header'); expect(bad({ level_header: 'Course' })).toContain('no level_header')
  const sv = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
  expect(sv).toContain('...(opts0.parse || {}), rowNotes: j.mapping?.notes != null }')
  expect(sv.split('rowNotes').length).toBe(2)
  expect(fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')).not.toContain('rowNotes')
  const code = ['aer-table-map.ts', 'entry.ts'].map((f) => fs.readFileSync(`supabase/functions/coverage-sweep/${f}`, 'utf8').split('\n').filter((l) => !/^\s*\/\//.test(l)).join('\n').replace(/\/\/ .*$/gm, '')).join('\n')
  expect(code).not.toMatch(/see note|not accepted for|direct entry/i)
  const f = fs.readdirSync('tests/fixtures/migration-parts/reader_build_20261230b').find((x) => x.includes('_s2278_')), m = fs.readFileSync(`tests/fixtures/migration-parts/reader_build_20261230b/${f}`, 'utf8')
  expect(m).toContain("is distinct from 'bca88507094264262b3a529bca0abc43'")
  expect(m.match(/^-- Replaces: (.*)$/m)[1]).toContain('aer_table_mapping_save_v1'); expect(m).toContain('-- Retires: nothing')
  expect(m.replace(/^--.*$/gm, '')).not.toMatch(/\b(drop|delete|truncate|grant|insert)\b/i)
})
