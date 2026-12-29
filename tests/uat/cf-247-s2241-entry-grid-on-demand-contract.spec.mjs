// Guards: CF-247 s2241 Reader-EntryGridOnDemand with Reader-GridHeadings and Reader-PanelCountryHeading (COORD-S1 release 352 §1, §2, §4, approved by name under item 2; ordered by releases 419 §2 and 421 §4): the container route entry_tables_v1 reads a stored PDF with the aligned grid reader pdf-grid-v1 (same settings, same writer) when the job switches it on; the grid takes the left-most label column as the course (other label columns kept beside it), its wrapped lines and CRICOS codes by row; heading_panels reads a heading that is a country's name alone only with the mapping's panel_heading_alone; RULE 0 §5 and §7, G3 untouched.
// Charles Sturt's International Admissions Matrix (stored copy 66d8fc89, tests/fixtures/entry-matrix/pdf/csu.json.gz) was held before ("%)" above the
// table); every figure below was checked against the printed rows. UNSW, Sydney and UQ stay exactly as before (cf-247-f-aer-08-* specs, unchanged).
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import zlib from 'node:zlib'
import { execFileSync } from 'node:child_process'

async function load(file, name) {
  const out = path.join(os.tmpdir(), `s2241-${name}-${process.pid}.mjs`)
  execFileSync('node_modules/.bin/esbuild', [file, '--bundle', '--format=esm', '--platform=node', `--outfile=${out}`, '--log-level=error'])
  return import(out)
}
const pages = (f) => JSON.parse(zlib.gunzipSync(fs.readFileSync(`tests/fixtures/entry-matrix/pdf/${f}.json.gz`))).pages
const refs = JSON.parse(fs.readFileSync('tests/fixtures/entry-cells/country-refs.json', 'utf8'))
const Q = JSON.parse(fs.readFileSync('tests/fixtures/entry-cells/qualifications.json', 'utf8'))
const LIST = JSON.parse(fs.readFileSync('tests/fixtures/entry-cells/grid-heading-list.json', 'utf8'))
const SERVER = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const DOCKER = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
const GATEWAY = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const MIG = fs.readFileSync('tests/fixtures/migration-parts/reader_build_20261230/20261217230605_cf247_s2241_entry_grid_on_demand.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2241_entry_grid_on_demand.sql', 'utf8')

const COURSES = ['B Agriculture', 'B Agricultural Business Management', 'B Agricultural Science', 'B Animal Science', 'B Business', 'B Business Studies',
  'B Communication and Media', 'B Dental Science', 'Bachelor of Engineering (Honours)', 'B Environmental Science and Management', 'B Equine Science',
  'B Information Technology (with specialisations)', 'B Nursing', 'B Occupational Therapy', 'B Oral Health (Therapy and Hygiene)', 'B Paramedicine',
  'B Pharmacy', 'B Physiotherapy', 'B Theology']

test('Charles Sturt: the matrix is proven; the course is the left-most label column, its wrapped lines join it, the campus stays beside it', async () => {
  const g = await load('supabase/functions/coverage-sweep/pdf-grid.ts', 'grid')
  const r = g.pdfGrids2(pages('csu'))
  expect(r.status).toBe('ok')
  expect(r.tables.map((t) => [t.page, t.rows, t.heads.length, t.labelHead])).toEqual([[1, 12, 23, 'Course'], [2, 7, 23, 'Course']])
  expect([...new Set(r.tables.flatMap((t) => t.cells.map((c) => c.label)))]).toEqual(COURSES)
  // a rotated heading line longer than five columns is still a heading line on the headings' baseline (page 1 lost its first line before)
  expect(r.tables.map((t) => t.heads[14])).toEqual(['OSSD with University Preparation Courses (2003 and onwards)', 'OSSD with University Preparation Courses (2003 and onwards)'])
  const cell = (label, head) => r.tables.flatMap((t) => t.cells).find((c) => c.label === label && c.head === head)
  // a row whose label stands a line above its values ("min" over "90*"): one row, the two lines one cell
  expect([cell('B Dental Science', 'ATAR').value, cell('B Dental Science', 'CRICOS').value, cell('B Dental Science', 'ATAR').more]).toEqual(['min 90*', '074610F', 'Or'])
  expect([cell('B Agricultural Business Management', 'CRICOS').value, cell('B Agricultural Business Management', 'ATAR').more]).toEqual(['057781F', 'WW'])
  expect(cell('B Nursing', 'India – State Boards').value).toBe('70')
  expect(cell('B Physiotherapy', 'ATAR').value).toBe('80*')
  // no campus in any course label, no section read from the label columns
  expect(r.tables.flatMap((t) => t.cells).every((c) => c.section === '' && c.moreHead === 'Campus')).toBe(true)
})

test('Charles Sturt: rows for one course and one column each, India and Nepal by name, every quote on the proven grid text', async () => {
  const g = await load('supabase/functions/coverage-sweep/pdf-grid.ts', 'grid2')
  const rd = await load('supabase/functions/coverage-sweep/entry-grid.ts', 'rd2')
  const e = await load('supabase/functions/coverage-sweep/entry.ts', 'e2')
  const grid = g.pdfGrids2(pages('csu'))
  const aliases = e.entryCountryAliases(['UK=GB'])
  const read = rd.entryGridRead(grid.tables, refs, Q.qualifications, rd.entryGridHeadingList(LIST), aliases)
  const p = e.entryMatrixParsed(read.answer, grid.text, Object.assign([], { forms: [] }), { countryAliases: aliases, qualifications: Q.qualifications, globalTokens: Q.global_tokens })
  const by = {}; for (const x of p.rows) by[x.country_code] = (by[x.country_code] || 0) + 1
  expect(p.rows.length).toBe(316)
  expect([by.IN, by.NP]).toEqual([37, 38])  // 19 courses x 2 India columns, one N/A**; 19 x 2 Nepal columns
  expect(p.rows.every((x) => grid.text.includes(x.quote))).toBe(true)
  const row = (course, head) => p.rows.find((x) => x.course_name === course && x.qualification_name === head)
  const pct = 'Nepal Higher Secondary Education Certificate / 3-Year University or CTEVT Proficiency Certificate or Diploma (in %)'
  const gpa = 'Nepal Higher Secondary Education Certificate / 3-Year University or CTEVT Proficiency Certificate or Diploma (in GPA out of 4)'
  // the value as printed; a bare number under a heading that prints "(in %)" keeps the reader's existing scale (no unit word is added to engine code: RULE 0 §5)
  expect([row('B Agriculture', pct).min_value, row('B Agriculture', gpa).min_value, row('B Agriculture', gpa).grade_scale]).toEqual([65, 2.61, 'gpa'])
  expect(row('B Agriculture', 'India – State Boards').conditions.beside_label).toEqual({ head: 'Campus', text: 'WW' })
  // headings neither the rules nor the governed list name leave their cells unread, by name; the read says it is incomplete (configuration names them)
  expect(rd.entryGridCompleteness(read).status).toBe('incomplete')
  expect(read.dropped.filter((d) => d.reason === 'grid_heading_unmapped').length).toBeGreaterThan(0)
})

test('CRICOS codes are kept by printed row: two rows with one label keep their own codes', async () => {
  const rd = await load('supabase/functions/coverage-sweep/entry-grid.ts', 'rd3')
  const t = { page: 1, labelHead: 'Course', heads: ['CRICOS', 'India AISSCE'], rows: 2, cells: [
    { label: 'B Arts', section: '', head: 'CRICOS', value: '000001A', page: 1, x: 0, y: 2, row: 1 }, { label: 'B Arts', section: '', head: 'India AISSCE', value: '70', page: 1, x: 0, y: 2, row: 1 },
    { label: 'B Arts', section: '', head: 'CRICOS', value: '000002B', page: 1, x: 0, y: 1, row: 2 }, { label: 'B Arts', section: '', head: 'India AISSCE', value: '75', page: 1, x: 0, y: 1, row: 2 }] }
  const read = rd.entryGridRead([t], refs, Q.qualifications, rd.entryGridHeadingList(LIST), {})
  expect(read.answer.rows.map((x) => [x.min_grade, x.conditions.cricos_code])).toEqual([['70', '000001A'], ['75', '000002B']])
})

test('heading_panels: a heading that is a country alone opens its panel only with panel_heading_alone; without it the read is as before', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 's2241-'))
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerTableMapRead, aerTableMappingProblem } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
const refs = [["AU","AUS","Australia"],["IN","IND","India"],["NP","NPL","Nepal"]].map(([a2,a3,name]) => ({ a2, a3, name, official: null }));
const html = '<h2>Undergraduate entry requirements</h2><h3>India</h3><p>Completion of the All India Senior School Certificate with an overall average of 60%</p>'
  + '<h3>Nepal Entry Requirements</h3><p>Higher Secondary Education Certificate with a grade average of 65%</p><h3>How to apply</h3><p>Apply with a minimum of 50%</p>';
const m = { shape: "heading_panels", sections: [{ heading_contains: "Undergraduate entry requirements", study_level: "Bachelor" }], panel_heading: "Entry Requirements" };
const off = aerTableMapRead(html, "https://x", m as any, refs as any, []), on = aerTableMapRead(html, "https://x", { ...m, panel_heading_alone: true } as any, refs as any, []);
const rows = (r: any) => r.answer.rows.map((x: any) => [x.country_code, x.min_value, x.quote]);
console.log(JSON.stringify({ off: rows(off), on: rows(on), onText: on.answer.rows.every((x: any) => on.text.includes(x.quote)), bad: typeof aerTableMappingProblem === "function" ? aerTableMappingProblem({ ...m, panel_heading_alone: "yes" }) : "n/a" }));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  const got = JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
  expect(got.off).toEqual([['NP', 65, 'Higher Secondary Education Certificate with a grade average of 65%']])
  expect(got.on).toEqual([['IN', 60, 'Completion of the All India Senior School Certificate with an overall average of 60%'], ['NP', 65, 'Higher Secondary Education Certificate with a grade average of 65%']])
  expect(got.onText).toBe(true)
  expect(got.bad).toBe('panel_heading_alone is true or false')
})

test('container: entry-tables-v1 tries the grid only when the job switches it on, with the same proof, heading list, parser and result shape; the image copies both readers', () => {
  expect(SERVER).toContain('import { pdfGrids2 } from "./reader/pdf-grid.ts";')
  expect(SERVER).toContain('import { ENTRY_GRID_READER, entryGridCompleteness, entryGridHeadingList, entryGridRead } from "./reader/entry-grid.ts";')
  expect(SERVER).toContain('const gridOn = j.grid?.on === true;')
  expect(SERVER).toContain('if (isPdf && j.mapping?.shape !== "pdf_rows" && !gridOn) return out(415, { ok: false, error: "NOT_HTML", request_id: rid });')
  expect(SERVER).toContain('const gr = entryGridRead(g.tables, refs, quals, entryGridHeadingList(j.grid?.headings), aliases0);')
  expect(SERVER).toContain('if (j.mapping?.shape !== "pdf_rows") return gridTry("no pdf_rows mapping")!;')
  expect(SERVER).toMatch(/return gridTry\(`pdf_rows: \$\{m\.reason\}`\) \?\? out\(200/)
  expect(DOCKER).toContain('COPY supabase/functions/coverage-sweep/pdf-grid.ts supabase/functions/coverage-sweep/entry-grid.ts ./reader/')
  expect(GATEWAY).toContain('...(m.settings?.grid ? { grid: m.settings.grid } : {}), capture: b64 })')
  // no catalogue value in the reader code (RULE 0 §5): no university, address or course in the changed readers
  for (const src of [SERVER, fs.readFileSync('supabase/functions/coverage-sweep/pdf-grid.ts', 'utf8')]) expect(src).not.toMatch(/Charles Sturt|csu\.edu\.au|Sunshine Coast/)
})

test('migration: one function by exact edits on its expected live body, the existing switch and heading list, housekeeping lines, nothing dropped', () => {
  expect(MIG).toContain("'eaf2117bc5080610fb51e647cb602daf'")
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(MIG).toContain("or security.pipeline_num_v1('reading.entry_grid_reader_on', 0) >= 1")
  expect(MIG).toContain("'headings', coalesce(security.toolset_setting('pipeline', 'reading.entry_grid_headings'), '[]'::jsonb)")
  const body = MIG.replace(/^\s*--.*$/gm, '')
  expect(body).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(body).not.toMatch(/create (temporary|temp) table/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1/)  // G3 untouched
  expect(DBT).toContain('CF-DBTEST-PASSED s2241')
})
