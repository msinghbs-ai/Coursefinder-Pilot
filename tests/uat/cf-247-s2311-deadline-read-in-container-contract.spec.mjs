// Guards: CF-247 s2311 Deadline-ReadInContainer (COORD-S1 releases 494 section 2 and 498): what a page prints about closing dates comes back with its normal container reading, signed with the rule,
// the quote and the place; the database checks the place and compares years, terms, codes and starts. The answers are today's on every recorded comparison page (invented text only).
// The rolled-back proof on the stored pages of every university with such a layout is supabase/tests/s2311_deadline_read_in_container.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { build } from 'esbuild'
import { TERM_ROW_CASES, CENTRAL_CASES, DATE_FORMATS, ENGLISH } from '../../cloudflare/reader-burst/test/c1/deadline-corpus.mjs'
import { pickedCases, inputDigest } from '../../cloudflare/reader-burst/test/c1/term-compare.mjs'
import { checked, yearRows, selectSection, centralDates } from '../../cloudflare/reader-burst/test/c1/closing-rows-compare.mjs'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2311_'))}`, 'utf8')
const GOLD = JSON.parse(fs.readFileSync('cloudflare/reader-burst/test/c1/deadline-goldens.json', 'utf8')), BASE = JSON.parse(fs.readFileSync('cloudflare/reader-burst/test/c1/term_date_join/baseline.json', 'utf8'))
const js = (x) => JSON.parse(JSON.stringify(x))
let C, J, R, N
test.beforeAll(async () => {
  const t = fs.mkdtempSync(path.join(os.tmpdir(), 's2311-')), OPS = 'cloudflare/reader-burst/container/ops', SW = 'supabase/functions/coverage-sweep'
  for (const f of fs.readdirSync(OPS)) fs.copyFileSync(`${OPS}/${f}`, path.join(t, f))
  for (const f of ['d74-proof.ts', 'ondemand.ts', 'page-text.ts', 'page-meta.ts']) fs.copyFileSync(`${SW}/${f}`, path.join(t, f))
  const load = async (f) => { const o = path.join(t, f + '.mjs'); await build({ entryPoints: [path.join(t, f + '.ts')], bundle: true, format: 'esm', platform: 'neutral', outfile: o }); return import(o) }
  C = await load('op-closing-rows'); J = await load('op-term-date-join'); R = await load('op-term-row-deadline'); N = J.names(ENGLISH)
})
const read = (text, rule) => { const a = js(C.closingRows(text, rule)); expect(a.rule).toEqual(rule); const c = checked(a, text, rule); expect(c).not.toBeNull(); return c }

test('term rows: one reading of a page answers every year and intake as today\'s reading does', () => {
  for (const [id, lay, text, year, terms, start] of TERM_ROW_CASES)
    expect([id, js(R.selectRows(yearRows(read(text, { term_row_layout: lay }).term_rows, year), lay, DATE_FORMATS, terms, start, N))]).toEqual([id, GOLD['term_row:' + id]])
})

test('central pages, blocks and audience part: the same dated terms and quotes as today, for the asked year', () => {
  for (const [id, lay, text, year] of CENTRAL_CASES)
    expect([id, js(centralDates(read(text, { central_term_layout: lay }).central, year, DATE_FORMATS, J, N))]).toEqual([id, GOLD['central:' + id]])
})

test('a course\'s own section: every answer and named hold of today\'s reading, month-only rows with it', () => {
  const by = Object.fromEntries(BASE.map((b) => [b.id, b])), holds = new Set()
  for (const c of pickedCases()) {
    expect(inputDigest(c).h).toBe(by[c.id].h)
    const s = js(selectSection(read(c.text, { course_section_layout: c.layout }).sections, J.readerLayout(c.layout), c.input.code, c.input.terms, c.input.start, c.formats, J, N))
    expect([c.id, s]).toEqual([c.id, by[c.id].r]); holds.add(s.hold)
  }
  expect(holds.size).toBeGreaterThan(8)
})

test('every quote stands at its place counted in characters; a moved place, a changed date or another rule is not used; no layout gives no answer', () => {
  const rule = { term_row_layout: ['row=Intake {term} closes {close}', 'term=T1', 'start=intake'] }, text = 'A page \u{1F600} of one course\r\n  Intake T1   closes 3 May 2030 \r\nend'
  const a = js(C.closingRows(text, rule)), row = a.term_rows.rows[0]
  expect(row).toEqual({ line: 2, quote: 'Intake T1 closes 3 May 2030', term: 'T1', close: '3 May 2030', at: [26, 55] })
  expect([...text].slice(...row.at).join('')).toBe('Intake T1   closes 3 May 2030')
  const bent = (f) => { const b = js(a); f(b); return checked(b, text, rule) }
  expect(checked(a, text, rule)).not.toBeNull()
  expect([bent((b) => { b.term_rows.rows[0].at[0]++ }), bent((b) => { b.term_rows.rows[0].close = '4 May 2030' }), bent((b) => { b.rule.term_row_layout[1] = 'term=T2' }), bent((b) => { b.problem = 'TOO_LARGE' })]).toEqual([null, null, null, null])
  expect([C.closingRows(text, null), C.closingRows(text, {}), C.closingRows(text, []), C.closingRows(text, { term_row_layout: [] })]).toEqual([null, null, null, null])
  expect(C.closingRows(Array(500).fill('Intake T1 closes 3 May 2030').join('\n'), rule)).toEqual({ rule, problem: 'TOO_LARGE' })
})

test('a central page printing two years keeps each year\'s block apart, and a block with no year in its heading serves the year asked', () => {
  const lay = ['block_heading={term}, {year}', 'line_order=date_label', 'separator= — ', 'deadline_label=Closes', 'start_label=Starts', 'term=T1']
  const text = ['T1, 2030', '3 May 2030 — Closes', '1 June 2030 — Starts', 'T1, 2031', '4 May 2031 — Closes', '2 June 2031 — Starts'].join('\n'), c = read(text, { central_term_layout: lay }).central
  expect([2030, 2031, 2032].map((y) => centralDates(c, y, DATE_FORMATS, J, N).map((d) => d.deadline))).toEqual([['2030-05-03'], ['2031-05-04'], []])
  const plain = read(text.replace(/, 203\d/g, ''), { central_term_layout: ['block_heading={term}', ...lay.slice(1)] }).central
  expect(plain.blocks.map((b) => b.year)).toEqual([null, null])
})

test('the reading job carries the rule only where a university has one; both routes hand it on; the image holds the operation', () => {
  const sv = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8'), gw = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
  expect(sv).toContain('const closing = prepared && !isPdf ? closingRows(prepared.text, j.closing_rows) : null'); expect(sv).toContain('...(closing ? { closing_rows: closing } : {})'); expect(sv.match(/withClosing\(readPageText\(/g)).toHaveLength(2)
  expect(gw.match(/closing_rows: m\.settings\.closing_rows\[it\.provider_id\]/g)).toHaveLength(2)
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('COPY cloudflare/reader-burst/container/ops/op-closing-rows.ts ./reader/')
  expect(M).toContain("if p_route in ('fields_v1', 'page_text_v1') then"); expect(M).toContain("- 'own_code_pairs' - 'closing_rows')"); expect(M).toContain("'a12_closing_rows'"); expect(M).toContain("p_key in ('closing_date', 'closing_rows') then 'deadline'"); expect(M).toContain("'international_view', 'own_label') then 'page'"); expect(M).toContain("'fee_refused', 'own_pair') then 'fees'")
})

test('the new database functions search no page text; today\'s readings stay for a page not yet read with the rule; four functions change, in place, each statement found once', () => {
  const made = M.slice(M.indexOf('create or replace function security.closing_rows_rule_v1'), M.indexOf('do $edit$')), code = made.replace(/^\s*--.*$/gm, '').replace(/'(?:[^']|'')*'/g, "''")
  expect(code).not.toMatch(/regexp_|\bsimilar to\b|!?~\*?\s/i); expect(code).not.toMatch(/\b(insert|update|delete|truncate)\b/i)
  expect(M).toMatch(/coalesce\(security\.closing_term_rows_v1\([\s\S]*?security\.term_rows_read_v1\(p\.printed/); expect(M).toMatch(/coalesce\(security\.closing_sections_select_v1\([\s\S]*?security\.course_section_term_proof_v1\(r\.printed/)
  expect(M).toContain("where v_cr->'central' is null"); expect(M.match(/is not found exactly once/g)).toHaveLength(13); expect(M).not.toMatch(/\bdrop\b/i)
  expect(M.match(/FUNCTION|function security\.closing_/g).length).toBeGreaterThanOrEqual(5)
})
