// Guards: CF-247 s1415 (PC-20261130-D12-D13-AUTHORISED, PC-20261130-GDAM-OPERATIONAL-PRIORITY; first live native L3 reads held 12, 12 and 11 prospectus pages over the bound): a held entry PDF page reaches the model only when its lines have the shape of an entry table (country-and-grade lines, a single-country table under an entry heading, or the continuation of a sent page), never a page that lists many countries without grades; country names match as whole words, longest first; the 6-page bound and the s1411 gate without the list are unchanged; every gated page's measures are recorded
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'

async function load(file, name) {
  const out = path.join(os.tmpdir(), `${name}-${process.pid}.mjs`)
  execFileSync('node_modules/.bin/esbuild', [file, '--bundle', '--format=esm', '--platform=node', `--outfile=${out}`])
  return import(out)
}
const fx = JSON.parse(fs.readFileSync('tests/fixtures/native-l3/positioned-pages-canterbury-tafensw-20261129.json', 'utf8'))
const byId = Object.fromEntries(fx.cases.map((c) => [c.source_id, c]))
const CANT = byId['6a36e432-156b-4959-b328-b3c50110f703'], TAFE = byId['7bdad32f-5001-4d45-81db-575d21b17ec0']
const C = { CN: ['China'], IN: ['India'], NP: ['Nepal'], VN: ['Vietnam', 'Viet Nam'], ID: ['Indonesia'], MY: ['Malaysia'], LK: ['Sri Lanka'], BD: ['Bangladesh'], PK: ['Pakistan'], PH: ['Philippines'],
  TH: ['Thailand'], KR: ['Korea', 'South Korea'], JP: ['Japan'], NG: ['Nigeria'], NE: ['Niger'], GN: ['Guinea'], PG: ['Papua New Guinea'], KE: ['Kenya'], NZ: ['New Zealand'], AU: ['Australia'] }
const page = (p, lines) => ({ p, width: 600, height: 800, rules: [], items: lines.map((s, i) => ({ x: 10, y: 760 - i * 20, w: 500, s, h: 8 })) })

test('a country entry table passes, and a continuation page with qualification-and-grade rows follows it', async () => {
  const L = await load('supabase/functions/coverage-sweep/native-l3.ts', 's1415a')
  const tafe = L.nativeL3Plan(L.nativeL3Pages(TAFE.export.pages[0].pages), 6, C, 3)
  expect(tafe.send).toBe(true)
  expect(tafe.pages).toEqual([1, 2, 3])
  expect(tafe.country_pages['1'].why).toBe('country_table')
  expect(tafe.country_pages['1'].country_grade_lines).toBeGreaterThanOrEqual(3)
  const t1 = page(1, ['Academic entry requirements by country', 'India Indian School Certificate with an average of 65%', 'Nepal Higher Secondary Certificate with a GPA of 2.8', 'Sri Lanka GCE A levels with an average of 60%', 'Vietnam Upper Secondary Graduation with 6.5 average'])
  const t2 = page(2, ['Qualification Minimum', 'Senior Secondary Certificate with 70% average', 'Higher Secondary School Certificate with a GPA of 3.0', 'Diploma of Secondary Education with an average of 65%'])
  const pl = L.nativeL3Plan([t1, t2], 6, C, 3)
  expect(pl.pages).toEqual([1, 2])
  expect([pl.country_pages['1'].why, pl.country_pages['2'].why]).toEqual(['country_table', 'continuation'])
})

test('a sparse single-country table under an entry heading passes', async () => {
  const L = await load('supabase/functions/coverage-sweep/native-l3.ts', 's1415b')
  const p = page(9, ['Nepal: academic entry requirements', 'Foundation: Secondary Education Examination with a GPA of 2.4', 'Diploma: Higher Secondary Certificate with 55% average', 'Bachelor: Higher Secondary Certificate with 65% average'])
  const pl = L.nativeL3Plan([p], 6, C, 3)
  expect([pl.send, pl.country_pages['9'].why]).toEqual([true, 'single_country_table'])
})

test('negatives: a many-country marketing page, a page after a table without grade rows, and Canterbury programme pages send nothing', async () => {
  const L = await load('supabase/functions/coverage-sweep/native-l3.ts', 's1415c')
  const mkt = page(4, ['Admission and entry for international students', 'Our students come from China, India, Nepal, Vietnam, Indonesia, Malaysia, Sri Lanka, Bangladesh, Pakistan and the Philippines', 'Minimum entry requirements vary by course', 'Apply now for 2027 entry'])
  const m = L.nativeL3Plan([mkt], 6, C, 3)
  expect([m.send, m.reason]).toEqual([false, 'no_entry_table_page'])
  expect(m.country_pages['4'].countries).toBe(10)
  expect(m.country_pages['4'].country_grade_lines).toBe(0)
  const t1 = page(1, ['Academic entry requirements by country', 'India Indian School Certificate with an average of 65%', 'Nepal Higher Secondary Certificate with a GPA of 2.8', 'Sri Lanka GCE A levels with an average of 60%'])
  const prose = page(2, ['Entry requirements and how to apply', 'Our admissions team will assess each application individually', 'Contact us to find out more about minimum requirements'])
  const c = L.nativeL3Plan([t1, prose], 6, C, 3)
  expect(c.pages).toEqual([1])
  expect(L.nativeL3Plan(L.nativeL3Pages(CANT.export.pages[0].pages), 6, C, 3).reason).toBe('no_entry_page')
})

test('country names are whole words, longest first; the 6-page bound holds; without the list the s1411 gate is unchanged', async () => {
  const L = await load('supabase/functions/coverage-sweep/native-l3.ts', 's1415d')
  expect([...L.nativeL3CountryHits('Papua New Guinea and Nigeria (China:)', C)].sort()).toEqual(['CN', 'NG', 'PG'])
  expect([...L.nativeL3CountryHits('Chinatown, Indiana and Nigerian students', C)]).toEqual([])
  const rows = (n) => page(n, [`Entry requirements page ${n}`, `India certificate with 6${n}% average`, `Nepal certificate with a GPA of 2.${n}`, `Kenya certificate with an average of 5${n}%`])
  const big = L.nativeL3Plan([1, 2, 3, 4, 5, 6, 7].map(rows), 6, C, 3)
  expect([big.send, big.reason]).toEqual([false, 'entry_pages_over_bound:7>6'])
  const pages = L.nativeL3Pages(TAFE.export.pages[0].pages)
  expect(L.nativeL3Plan(pages, 6).pages).toEqual(pages.map((p) => p.p))
  expect(L.nativeL3Plan(pages, 6, C, 0).pages).toEqual(pages.map((p) => p.p))
})

test('the worker passes the reference list and the setting and records the measures; the setting is G2 and returned by the spend check', () => {
  const src = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  expect(src).toContain('const plan = nativeL3Plan(stored.pdfPages as any, Number(bud?.max_pages) || 6, nativeL3Countries(await countryRefs()), Number(bud?.min_table_lines) || 0);')
  expect(src).toContain('country_pages: plan.country_pages ?? null')
  const sql = fs.readFileSync('supabase/migrations/20261205041000_cf247_s1415_native_l3_country_table_gate.sql', 'utf8')
  expect(sql).toMatch(/^-- Replaces: nothing$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toContain("md5(d) <> '5a936dc7c393716a82f4528f3bf944fc'")
  expect(sql).toContain("'min_table_lines', security.pipeline_num_v1('reading.native_l3_min_table_lines', 3)::int")
  expect(sql).not.toMatch(/min_countries/)
})
