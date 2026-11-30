// Guards: CF-247 s1415 (PC-20261130-D12-D13-AUTHORISED; first live native L3 reads held 12, 12 and 11 prospectus pages over the bound): a held entry PDF page reaches the model only when it also names at least reading.native_l3_min_countries distinct countries of the reference list; every gated page's count is recorded; with no list or a minimum of 0 the s1411 gate is unchanged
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
  TH: ['Thailand'], KR: ['Korea', 'South Korea'], JP: ['Japan'], NG: ['Nigeria'], KE: ['Kenya'], NZ: ['New Zealand'], AU: ['Australia'], BR: ['Brazil'], CO: ['Colombia'], US: ['United States'] }
const it = (y, s) => ({ x: 10, y, w: 400, s, h: 8 })

test('a country entry table passes; a page that only names a few countries does not; counts are recorded', async () => {
  const L = await load('supabase/functions/coverage-sweep/native-l3.ts', 's1415a')
  const tafe = L.nativeL3Plan(L.nativeL3Pages(TAFE.export.pages[0].pages), 6, C, 5)
  expect(tafe.send).toBe(true)
  expect(tafe.pages).toEqual([1, 2])
  expect(tafe.country_pages['1']).toBeGreaterThanOrEqual(5)
  const marketing = { p: 7, width: 600, height: 800, rules: [], items: [it(700, 'Admission and entry for international students'), it(680, 'Our students come from China, India and Vietnam'), it(660, 'Minimum entry requirements vary by course'), it(640, 'Apply now for 2027 entry')] }
  const pl = L.nativeL3Plan([marketing], 6, C, 5)
  expect([pl.send, pl.reason]).toEqual([false, 'no_country_table_page'])
  expect(pl.country_pages).toEqual({ 7: 3 })
})

test('with no list or a minimum of 0 the s1411 gate is unchanged; Canterbury programme and fee pages still send nothing', async () => {
  const L = await load('supabase/functions/coverage-sweep/native-l3.ts', 's1415b')
  const pages = L.nativeL3Pages(TAFE.export.pages[0].pages)
  expect(L.nativeL3Plan(pages, 6).pages).toEqual(pages.map((p) => p.p))
  expect(L.nativeL3Plan(pages, 6, C, 0).pages).toEqual(pages.map((p) => p.p))
  expect(L.nativeL3Plan(L.nativeL3Pages(CANT.export.pages[0].pages), 6, C, 5).reason).toBe('no_entry_page')
})

test('the worker passes the reference list and the setting, and records the counts; the setting is G2 and returned by the spend check', () => {
  const src = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  expect(src).toContain('const plan = nativeL3Plan(stored.pdfPages as any, Number(bud?.max_pages) || 6, nativeL3Countries(await countryRefs()), Number(bud?.min_countries) || 0);')
  expect(src).toContain('country_pages: plan.country_pages ?? null')
  const sql = fs.readFileSync('supabase/migrations/20261205041000_cf247_s1415_native_l3_country_table_gate.sql', 'utf8')
  expect(sql).toMatch(/^-- Replaces: nothing$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toContain("md5(d) <> '5a936dc7c393716a82f4528f3bf944fc'")
  expect(sql).toContain("'min_countries', security.pipeline_num_v1('reading.native_l3_min_countries', 5)::int")
  expect(sql).toContain("'reading.native_l3_min_countries'")
})
