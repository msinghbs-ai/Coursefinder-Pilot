// Guards: v7.2 PR-A A3 (Platform Admin, approved by name 9 Dec 2026 17:45 AEDT): a pdf_rows mapping may name its table's columns by position (header_columns, a university's mapping row). pdf.ts then reads a ruled table that prints no header row with those names, reads a printed header that matches them (spacing set aside), and leaves out by name any other header-less table instead of holding the whole document; with no header_columns every read is exactly as before; the container passes the mapping's names to every pdfTables call of the entry-tables route; the mapping save refuses a malformed list
// v7.2 PR-A A3. supabase/functions/coverage-sweep/pdf.ts (pdfTables opts.columns), supabase/functions/coverage-sweep/aer-table-map.ts (header_columns, spacing-tolerant header match),
// cloudflare/reader-burst/container/server.ts (entry-tables-v1), supabase/migrations/20261214010200_cf247_pra_a3_pdf_header_columns.sql.
// The stored CQU country PDF (evidence fb856fec-1957-4291-869b-e6b977a0b8b8, pdf_tables read 7 Dec 2026) is held whole as "page 5: a table whose first row
// is not a header (1 cell)": its country tables print "C ountry | Qualification | Diploma | Undergraduate", and page 5 also carries a provincial score
// table of another width. The pages below are built as ruled grids with the cell text of that document's Nepal and India rows; the column names
// are the test's mapping fixture (what COORD sets), never reader code.
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values

const PDF = fs.readFileSync('supabase/functions/coverage-sweep/pdf.ts', 'utf8')
const SV = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const M = fs.readFileSync('supabase/migrations/20261214010200_cf247_pra_a3_pdf_header_columns.sql', 'utf8')

function run() {
  const dir = fs.mkdtempSync('/tmp/pra-a3-')
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { pdfTables } from "${process.cwd()}/supabase/functions/coverage-sweep/pdf.ts";
import { aerPdfRowsRead } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
// a ruled grid: column edges xs, the top rule at y0, rows of 30 points; one text item per cell
function grid(p: number, xs: number[], y0: number, rows: string[][]) {
  const items: any[] = [], rules: any[] = [];
  for (let r = 0; r <= rows.length; r++) for (let c = 0; c + 1 < xs.length; c++) rules.push({ o: "h", y: y0 - 30 * r, a: xs[c], b: xs[c + 1] });
  rows.forEach((row, r) => row.forEach((s, c) => { if (s) items.push({ x: xs[c] + 2, y: y0 - 30 * r - 12, w: Math.min(s.length * 3, xs[c + 1] - xs[c] - 6), h: 8, s }) }));
  return { items, rules };
}
const page = (p: number, ...gs: any[]) => ({ p, width: 1400, height: 900, items: gs.flatMap((g) => g.items), rules: gs.flatMap((g) => g.rules) });
const W4 = [40, 140, 440, 740, 1040], W6 = [40, 140, 240, 340, 440, 540, 640];
const IN = ["India", "Senior School Certificate", "Overall percentage of 55 per cent", "Overall percentage of 65 per cent"];
const NP = ["Nepal", "Higher Secondary Education Board Examination/National Examinations Board", "Satisfactory completion with an overall grade point 2.4 (on a 4-point scale)", "Satisfactory completion with a minimum overall grade of 2.8 (4-point scale)"];
const HEAD = ["C ountry", "Qualification", "Diploma", "Undergraduate"];
const GAOKAO = [["The minimum scores outlined below", "", "", "", "", ""], ["Province", "Arts", "Science", "Province", "Arts", "Science"], ["Beijing", "430", "430", "Henan", "471", "427"]];
const COLS = ["Country", "Qualification", "Diploma", "Undergraduate"];
// the CQU shape: a headed country table, its continuation, and a table of another width whose first row is not a header
const cqu = [page(1, grid(1, W4, 800, [HEAD, IN])), page(2, grid(2, W4, 800, [HEAD, NP]), grid(2, W6, 300, GAOKAO))];
// a country table that prints no header row at all
const bare = [page(1, grid(1, W4, 800, [NP, IN]))];
const refs = [["IN","IND","India"],["NP","NPL","Nepal"]].map(([a2,a3,name]) => ({ a2, a3, name, official: null }));
const map = { shape: "pdf_rows", country: { from: "column", header: "Country" }, header_columns: COLS,
  levels: [{ header_contains: "Diploma", study_level: "Diploma" }, { header_contains: "Undergraduate", study_level: "Undergraduate" }] };
const rows = (t: any) => t.status === "ok" ? aerPdfRowsRead(t.text, t.forms, map as any, refs as any, []).answer.rows.map((x: any) => [x.country_code, x.study_level, x.min_value]) : [];
const drops = (t: any) => aerPdfRowsRead(t.text, t.forms, map as any, refs as any, []).dropped.map((d: any) => d.reason + " " + d.country);
const before = pdfTables(cqu as any), after = pdfTables(cqu as any, { columns: COLS });
const bareBefore = pdfTables(bare as any), bareAfter = pdfTables(bare as any, { columns: COLS });
console.log(JSON.stringify({ before: [before.status, before.reason], after: [after.status, after.reason], afterRows: rows(after), afterDrops: drops(after), afterHead: after.text.split("\\n")[0],
  bareBefore: [bareBefore.status, bareBefore.text.split("\\n")[0], rows(bareBefore).length], bareAfter: [bareAfter.status, rows(bareAfter)],
  plainSame: JSON.stringify(pdfTables([cqu[0]] as any)) === JSON.stringify(pdfTables([cqu[0]] as any, {})) }));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}

test('the CQU shape: held whole today; with the mapped names the country rows read and the other table is left out by name', () => {
  const got = run()
  expect(got.before).toEqual(['unparsed', 'page 2: a table whose first row is not a header (1 cell)'])
  expect(got.after[0]).toBe('ok')
  expect(got.after[1]).toBe('page 2: a table of 6 columns whose first row is not a header was left out')
  expect(got.afterHead).toBe('| Country | Qualification | Diploma | Undergraduate |')
  expect(got.afterRows).toEqual([['IN', 'Diploma', 55], ['IN', 'Undergraduate', 65], ['NP', 'Undergraduate', 2.8]])
  // the cell reader (entry-cells.ts entryCellMinimum, unchanged here) prints no minimum for "an overall grade point 2.4 (on a 4-point scale)": a named drop, never a guess
  expect(got.afterDrops).toEqual(['no_minimum_published Nepal'])
})

test('a table with no header row reads with the mapped names; without them its first row was taken as the header', () => {
  const got = run()
  expect(got.bareBefore[0]).toBe('ok')
  expect(got.bareBefore[1]).toMatch(/^\| Nepal \| Higher Secondary/)
  expect(got.bareBefore[2]).toBe(0)
  expect(got.bareAfter).toEqual(['ok', [['NP', 'Undergraduate', 2.8], ['IN', 'Diploma', 55], ['IN', 'Undergraduate', 65]]])
  expect(got.plainSame).toBe(true)
})

test('the container passes the mapping names to every pdfTables call; /process is unchanged; the save checks the list; no names in code', () => {
  expect(SV).toContain('const hc = Array.isArray(j.mapping?.header_columns) ? j.mapping.header_columns.map(String) : [];')
  expect(SV).toContain('{ columns: hc });')
  // s2276 adds two calls (pdfTablesByScope); every call in the container takes the options
  expect((SV.match(/\bpdfTables\((pages|sp), opts\)/g) || []).length).toBe(5)
  expect((SV.match(/\bpdfTables\((?!pages, opts\)|sp, opts\))/g) || []).length).toBe(0)
  expect(SV).toContain('let { pages, t } = pdfTablesScoped(await pdfPages(doc, OPS, maxPages));')
  expect(PDF).toContain('export function pdfTables(pages: PdfPage[], opts: PdfTableOptions = {}): PdfResult {')
  const added = PDF.split('\n').filter((l) => l.includes('PR-A A3') || l.includes('cols') || l.includes('leftOut')).join('\n')
  for (const w of ['Country', 'Diploma', 'Undergraduate', 'Nepal']) expect(added.includes(w), w).toBe(false)
  expect(M).toContain("p_mapping ? 'header_columns'")
  expect(M.split('\n').some((l) => /^(drop|delete|truncate)\b/i.test(l) || /^alter table .* drop /i.test(l))).toBe(false)
})
